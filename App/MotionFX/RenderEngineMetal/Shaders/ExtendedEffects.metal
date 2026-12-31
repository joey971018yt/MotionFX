#include <metal_stdlib>
#include "CommonTypes.metal"
using namespace metal;

struct GaussianBlurParams {
    float radiusPx;
    int repeatEdge; // 1 = clamp (repeat edge pixels), 0 = transparent
};

struct ColorHSLParams {
    float hueShiftRad;     // -pi ~ +pi
    float saturationDelta; // -1.0 ~ +1.0
    float lightnessDelta;  // -1.0 ~ +1.0
};

struct ColorWheelsParams {
    float4 lift;      // xyz = Lift RGB offset, w 保留
    float4 gamma;     // xyz = Gamma RGB offset, w 保留
    float4 gain;      // xyz = Gain RGB offset, w 保留
    float saturation; // 0.0 ~ 3.0
};

struct ExposureFlickerParams {
    float timeSeconds;
    float amplitude;
    float frequency;
    float seed;
    float bias;
    float phaseRad;
    int waveMode; // 0 = noise, 1 = sine, 2 = square
};

struct GenerateFillParams {
    float4 color;  // Linear RGB + Alpha
    float opacity; // 0.0 ~ 1.0
    int blendMode; // 0 = normal, 1 = multiply, 2 = screen, 3 = add, 4 = overlay
};

struct ChromaKeyParams {
    float4 screenColor; // Linear RGB key color
    float tolerance;    // 0.0 ~ 1.0
    float softness;     // 0.0 ~ 1.0
    float despill;      // 0.0 ~ 1.0
};

struct LUT3DParams {
    float4 domainMin;
    float4 domainMax;
    float intensity; // 0.0 ~ 1.0
    int dimension;
};

struct EffectTransformParams {
    float2 posStart;
    float2 posEnd;
    float2 scaleStart;
    float2 scaleEnd;
    float2 anchorOffset;
    float rotRadStart;
    float rotRadEnd;
    float opacityStart;
    float opacityEnd;
    float shutterScale; // shutterAngle / 360.0
    float skewTan;
    int samples;
    int edgeMode;
};

struct MaskApplyParams {
    float opacityMultiplier;
    int invertMask;
};

// MARK: - Helpers

static inline float3 rgbToHsl(float3 c) {
    float maxC = max(c.r, max(c.g, c.b));
    float minC = min(c.r, min(c.g, c.b));
    float delta = maxC - minC;

    float h = 0.0f;
    float s = 0.0f;
    float l = 0.5f * (maxC + minC);

    if (delta > 1e-5f) {
        s = (l < 0.5f) ? (delta / max(maxC + minC, 1e-5f)) : (delta / max(2.0f - maxC - minC, 1e-5f));
        if (maxC == c.r) {
            h = fmod((c.g - c.b) / delta + 6.0f, 6.0f);
        } else if (maxC == c.g) {
            h = (c.b - c.r) / delta + 2.0f;
        } else {
            h = (c.r - c.g) / delta + 4.0f;
        }
        h /= 6.0f;
    }
    return float3(h, s, l);
}

static inline float hueToChannel(float p, float q, float t) {
    float wrapped = t;
    if (wrapped < 0.0f) wrapped += 1.0f;
    if (wrapped > 1.0f) wrapped -= 1.0f;
    if (wrapped < (1.0f / 6.0f)) return p + (q - p) * 6.0f * wrapped;
    if (wrapped < 0.5f) return q;
    if (wrapped < (2.0f / 3.0f)) return p + (q - p) * ((2.0f / 3.0f) - wrapped) * 6.0f;
    return p;
}

static inline float3 hslToRgb(float3 hsl) {
    float h = hsl.x;
    float s = clamp(hsl.y, 0.0f, 1.0f);
    float l = clamp(hsl.z, 0.0f, 1.0f);

    if (s <= 1e-5f) {
        return float3(l);
    }
    float q = (l < 0.5f) ? (l * (1.0f + s)) : (l + s - l * s);
    float p = 2.0f * l - q;
    return float3(
        hueToChannel(p, q, h + 1.0f / 3.0f),
        hueToChannel(p, q, h),
        hueToChannel(p, q, h - 1.0f / 3.0f)
    );
}

static inline half4 gaussianBlurPass(
    texture2d<half, access::sample> inputTex,
    texture2d<half, access::write> outputTex,
    constant GaussianBlurParams &params,
    float2 axis,
    uint2 gid
) {
    uint width = outputTex.get_width();
    uint height = outputTex.get_height();
    constexpr sampler linearSampler(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 res = float2(width, height);
    float2 uv = (float2(gid) + 0.5f) / res;

    if (params.radiusPx <= 0.05f) {
        return inputTex.sample(linearSampler, uv);
    }

    int wrapMode = (params.repeatEdge != 0) ? 0 : 3;
    float safeRadius = clamp(params.radiusPx, 0.05f, 200.0f);
    float stepPx = max(1.0f, safeRadius / 24.0f);
    int halfTaps = clamp(int(ceil(safeRadius / stepPx)), 1, 24);
    float sigma = max(safeRadius * 0.35f, 0.5f);
    float invTwoSigmaSq = 1.0f / (2.0f * sigma * sigma);
    float2 texelStep = (axis * stepPx) / max(res, float2(1.0f));

    float4 acc = float4(sampleWithWrap(inputTex, linearSampler, uv, wrapMode));
    float weightSum = 1.0f;

    for (int i = 1; i <= halfTaps; ++i) {
        float distPx = float(i) * stepPx;
        float w = exp(-(distPx * distPx) * invTwoSigmaSq);
        float2 offset = texelStep * float(i);
        acc += float4(sampleWithWrap(inputTex, linearSampler, uv + offset, wrapMode)) * w;
        acc += float4(sampleWithWrap(inputTex, linearSampler, uv - offset, wrapMode)) * w;
        weightSum += 2.0f * w;
    }

    return half4(acc / max(weightSum, 1e-5f));
}

// MARK: - Kernels

/// 分離式高斯模糊：水平 Pass
kernel void gaussian_blur_h_kernel(
    texture2d<half, access::sample> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant GaussianBlurParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= outputTex.get_width() || gid.y >= outputTex.get_height()) {
        return;
    }
    outputTex.write(gaussianBlurPass(inputTex, outputTex, params, float2(1.0f, 0.0f), gid), gid);
}

/// 分離式高斯模糊：垂直 Pass
kernel void gaussian_blur_v_kernel(
    texture2d<half, access::sample> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant GaussianBlurParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= outputTex.get_width() || gid.y >= outputTex.get_height()) {
        return;
    }
    outputTex.write(gaussianBlurPass(inputTex, outputTex, params, float2(0.0f, 1.0f), gid), gid);
}

/// 色相／飽和度／明度調整（保留 >1.0 HDR 能量避免過曝截斷）
kernel void color_hsl_kernel(
    texture2d<half, access::read> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant ColorHSLParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= outputTex.get_width() || gid.y >= outputTex.get_height()) {
        return;
    }

    half4 src = inputTex.read(gid);
    float a = float(src.a);
    if (a <= 1e-5f) {
        outputTex.write(src, gid);
        return;
    }

    float3 linearRGB = max(float3(src.rgb) / a, 0.0f);
    float3 hdrExcess = max(linearRGB - 1.0f, 0.0f);
    float3 srgbBase = linearToSrgb(clamp(linearRGB, 0.0f, 1.0f));

    float3 hsl = rgbToHsl(srgbBase);
    float hueTurns = params.hueShiftRad / (2.0f * M_PI_F);
    hsl.x = fract(hsl.x + hueTurns + 10.0f);
    if (params.saturationDelta >= 0.0f) {
        hsl.y = clamp(hsl.y + (1.0f - hsl.y) * hsl.y * params.saturationDelta * 2.0f + hsl.y * params.saturationDelta * 0.5f, 0.0f, 1.0f);
    } else {
        hsl.y = clamp(hsl.y * (1.0f + params.saturationDelta), 0.0f, 1.0f);
    }
    if (params.lightnessDelta >= 0.0f) {
        hsl.z = mix(hsl.z, 1.0f, clamp(params.lightnessDelta, 0.0f, 1.0f));
    } else {
        hsl.z = mix(hsl.z, 0.0f, clamp(-params.lightnessDelta, 0.0f, 1.0f));
    }

    float3 outLinear = max(srgbToLinear(hslToRgb(hsl)) + hdrExcess, 0.0f);
    outputTex.write(half4(half3(outLinear * a), src.a), gid);
}

/// 三向色輪（Lift / Gamma / Gain + 飽和度）
kernel void color_wheels_kernel(
    texture2d<half, access::read> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant ColorWheelsParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= outputTex.get_width() || gid.y >= outputTex.get_height()) {
        return;
    }

    half4 src = inputTex.read(gid);
    float a = float(src.a);
    if (a <= 1e-5f) {
        outputTex.write(src, gid);
        return;
    }

    float3 rgb = max(float3(src.rgb) / a, 0.0f);
    float3 gainFactor = max(1.0f + params.gain.xyz, float3(0.0f));
    float3 liftOffset = params.lift.xyz * 0.5f;
    float3 gammaPower = 1.0f / max(1.0f + params.gamma.xyz * 0.8f, float3(0.1f));

    rgb = rgb * gainFactor;
    rgb = max(rgb + liftOffset * (1.0f - clamp(rgb, 0.0f, 1.0f)), 0.0f);
    rgb = pow(max(rgb, 0.0f), gammaPower);

    float luma = luminance(rgb);
    rgb = max(mix(float3(luma), rgb, params.saturation), 0.0f);
    outputTex.write(half4(half3(rgb * a), src.a), gid);
}

/// 曝光閃爍（支援 FBM 噪點／正弦／方波波形、亮度偏移與相位控制）
kernel void exposure_flicker_kernel(
    texture2d<half, access::read> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant ExposureFlickerParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= outputTex.get_width() || gid.y >= outputTex.get_height()) {
        return;
    }

    half4 src = inputTex.read(gid);
    float a = float(src.a);
    if (a <= 1e-5f || (abs(params.amplitude) <= 1e-5f && abs(params.bias) <= 1e-5f)) {
        outputTex.write(src, gid);
        return;
    }

    float t = params.timeSeconds * max(params.frequency, 0.1f);
    float flickerVal = 0.0f;
    if (params.waveMode == 1) {
        flickerVal = sin(t * 2.0f * M_PI_F + params.phaseRad);
    } else if (params.waveMode == 2) {
        flickerVal = sin(t * 2.0f * M_PI_F + params.phaseRad) >= 0.0f ? 1.0f : -1.0f;
    } else {
        flickerVal = fbm3D(float3(t + params.phaseRad / (2.0f * M_PI_F), params.seed * 0.173f, params.seed * 0.419f), 2.0f);
    }
    float gain = exp2(flickerVal * params.amplitude + params.bias);
    float3 rgb = max((float3(src.rgb) / a) * gain, 0.0f);
    outputTex.write(half4(half3(rgb * a), src.a), gid);
}

/// 純色填充（保留圖層原始 Alpha 輪廓並支援 Normal / Multiply / Screen / Add / Overlay 混合模式）
kernel void generate_fill_kernel(
    texture2d<half, access::read> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant GenerateFillParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= outputTex.get_width() || gid.y >= outputTex.get_height()) {
        return;
    }

    half4 src = inputTex.read(gid);
    float srcA = clamp(float(src.a), 0.0f, 1.0f);
    if (srcA <= 1e-5f) {
        outputTex.write(src, gid);
        return;
    }

    float fillWeight = clamp(params.color.a * params.opacity, 0.0f, 1.0f);
    float3 srcRGB = max(float3(src.rgb) / srcA, 0.0f);
    float3 fillRGB = max(params.color.rgb, 0.0f);
    float3 blended = fillRGB;
    if (params.blendMode == 1) {
        blended = srcRGB * fillRGB;
    } else if (params.blendMode == 2) {
        blended = 1.0f - (1.0f - clamp(srcRGB, 0.0f, 1.0f)) * (1.0f - clamp(fillRGB, 0.0f, 1.0f));
    } else if (params.blendMode == 3) {
        blended = srcRGB + fillRGB;
    } else if (params.blendMode == 4) {
        float3 sClamped = clamp(srcRGB, 0.0f, 1.0f);
        float3 fClamped = clamp(fillRGB, 0.0f, 1.0f);
        float3 low = 2.0f * sClamped * fClamped;
        float3 high = 1.0f - 2.0f * (1.0f - sClamped) * (1.0f - fClamped);
        blended = select(high, low, sClamped < 0.5f);
    }
    float3 outRGB = mix(srcRGB, blended, fillWeight);
    outputTex.write(half4(half3(outRGB * srcA), src.a), gid);
}

/// 色度去背（感知 YCbCr 色差距離 + 自動去溢色）
kernel void chroma_key_kernel(
    texture2d<half, access::read> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant ChromaKeyParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= outputTex.get_width() || gid.y >= outputTex.get_height()) {
        return;
    }

    half4 src = inputTex.read(gid);
    float srcA = clamp(float(src.a), 0.0f, 1.0f);
    if (srcA <= 1e-5f) {
        outputTex.write(half4(0.0h), gid);
        return;
    }

    float3 rgb = max(float3(src.rgb) / srcA, 0.0f);
    float3 pRGB = sqrt(clamp(rgb, 0.0f, 1.0f));
    float3 kRGB = sqrt(clamp(params.screenColor.rgb, 0.0f, 1.0f));

    float2 pChroma = float2(
        -0.168736f * pRGB.r - 0.331264f * pRGB.g + 0.500000f * pRGB.b,
         0.500000f * pRGB.r - 0.418688f * pRGB.g - 0.081312f * pRGB.b
    );
    float2 kChroma = float2(
        -0.168736f * kRGB.r - 0.331264f * kRGB.g + 0.500000f * kRGB.b,
         0.500000f * kRGB.r - 0.418688f * kRGB.g - 0.081312f * kRGB.b
    );

    float dist = length(pChroma - kChroma);
    float tol = clamp(params.tolerance, 0.0f, 1.0f) * 0.65f;
    float soft = max(clamp(params.softness, 0.0f, 1.0f) * 0.45f, 0.004f);
    float matte = smoothstep(tol, tol + soft, dist);

    // 依鍵色主通道進行自適應去溢色
    float despillStrength = clamp(params.despill, 0.0f, 1.0f) * (1.0f - matte * 0.5f);
    if (despillStrength > 1e-4f) {
        float3 key = params.screenColor.rgb;
        if (key.g >= key.r && key.g >= key.b) {
            float limit = 0.5f * (rgb.r + rgb.b);
            rgb.g = mix(rgb.g, min(rgb.g, limit), despillStrength);
        } else if (key.b >= key.r && key.b >= key.g) {
            float limit = 0.5f * (rgb.r + rgb.g);
            rgb.b = mix(rgb.b, min(rgb.b, limit), despillStrength);
        } else {
            float limit = 0.5f * (rgb.g + rgb.b);
            rgb.r = mix(rgb.r, min(rgb.r, limit), despillStrength);
        }
    }

    float outA = srcA * matte;
    outputTex.write(half4(half3(max(rgb, 0.0f) * outA), half(outA)), gid);
}

/// 3D LUT 套用著色器（sRGB 編碼查詢 rgba16Float 3D 紋理並保留 HDR 能量）
kernel void lut3d_apply_kernel(
    texture2d<half, access::read> inputTex [[texture(0)]],
    texture3d<half, access::sample> lutTex [[texture(1)]],
    texture2d<half, access::write> outputTex [[texture(2)]],
    constant LUT3DParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= outputTex.get_width() || gid.y >= outputTex.get_height()) {
        return;
    }

    half4 src = inputTex.read(gid);
    float a = float(src.a);
    float intensity = clamp(params.intensity, 0.0f, 1.0f);
    if (a <= 1e-5f || intensity <= 1e-5f) {
        outputTex.write(src, gid);
        return;
    }

    constexpr sampler lutSampler(coord::normalized, filter::linear, address::clamp_to_edge);
    float3 linearRGB = max(float3(src.rgb) / a, 0.0f);
    float3 hdrExcess = max(linearRGB - 1.0f, 0.0f);
    float3 srgb = linearToSrgb(clamp(linearRGB, 0.0f, 1.0f));

    float3 domMin = params.domainMin.xyz;
    float3 domSpan = max(params.domainMax.xyz - domMin, float3(1e-5f));
    float3 uvw = clamp((srgb - domMin) / domSpan, 0.0f, 1.0f);

    float dim = max(float(params.dimension), 2.0f);
    float3 halfTexel = float3(0.5f / dim);
    uvw = uvw * ((dim - 1.0f) / dim) + halfTexel;

    float3 mappedSRGB = float3(lutTex.sample(lutSampler, uvw).rgb);
    float3 mappedLinear = max(srgbToLinear(max(mappedSRGB, 0.0f)) + hdrExcess, 0.0f);
    float3 outRGB = mix(linearRGB, mappedLinear, intensity);
    outputTex.write(half4(half3(outRGB * a), src.a), gid);
}

/// 獨立幾何變換特效（支援前後幀速度差之快門多採樣動態模糊）
kernel void effect_transform_kernel(
    texture2d<half, access::sample> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant EffectTransformParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = outputTex.get_width();
    uint height = outputTex.get_height();
    if (gid.x >= width || gid.y >= height) {
        return;
    }

    constexpr sampler linearSampler(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 res = float2(width, height);
    float2 halfRes = res * 0.5f;
    float2 outPos = (float2(gid) + 0.5f) - halfRes;

    int sampleCount = clamp(params.samples, 1, 24);
    float2 dPos = (params.posEnd - params.posStart) * params.shutterScale;
    float2 dScale = (params.scaleEnd - params.scaleStart) * params.shutterScale;
    float dRot = (params.rotRadEnd - params.rotRadStart) * params.shutterScale;
    float dOp = (params.opacityEnd - params.opacityStart) * params.shutterScale;

    float4 acc = float4(0.0f);
    for (int i = 0; i < sampleCount; ++i) {
        float centeredT = (sampleCount == 1) ? 0.0f : (float(i) / float(sampleCount - 1) - 0.5f);
        float2 pos = params.posEnd + dPos * centeredT;
        float2 scl = params.scaleEnd + dScale * centeredT;
        float rot = params.rotRadEnd + dRot * centeredT;
        float op = clamp(params.opacityEnd + dOp * centeredT, 0.0f, 1.0f);

        float sx = (abs(scl.x) < 1e-4f) ? (scl.x >= 0.0f ? 1e-4f : -1e-4f) : scl.x;
        float sy = (abs(scl.y) < 1e-4f) ? (scl.y >= 0.0f ? 1e-4f : -1e-4f) : scl.y;

        float2 p = outPos - pos - params.anchorOffset;
        float c = cos(-rot);
        float s = sin(-rot);
        float2 rotated = float2(c * p.x - s * p.y, s * p.x + c * p.y);
        float2 unskewed = float2(rotated.x - rotated.y * params.skewTan, rotated.y);
        float2 local = unskewed / float2(sx, sy) + params.anchorOffset;
        float2 sampleUV = (local + halfRes) / max(res, float2(1.0f));

        half4 texel = sampleWithWrap(inputTex, linearSampler, sampleUV, params.edgeMode);
        acc += float4(texel) * op;
    }

    outputTex.write(half4(acc / float(sampleCount)), gid);
}

/// 遮罩套用著色器（Premultiplied Alpha 覆蓋率乘算）
kernel void mask_apply_kernel(
    texture2d<half, access::read> layerTex [[texture(0)]],
    texture2d<half, access::sample> maskTex [[texture(1)]],
    texture2d<half, access::write> outputTex [[texture(2)]],
    constant MaskApplyParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = outputTex.get_width();
    uint height = outputTex.get_height();
    if (gid.x >= width || gid.y >= height) {
        return;
    }

    constexpr sampler linearSampler(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5f) / float2(width, height);
    half4 src = layerTex.read(gid);
    float m = clamp(float(maskTex.sample(linearSampler, uv).r), 0.0f, 1.0f);
    if (params.invertMask != 0) {
        m = 1.0f - m;
    }
    m *= clamp(params.opacityMultiplier, 0.0f, 1.0f);
    outputTex.write(src * half(m), gid);
}

struct EffectMaskBlendParams { float opacity; int hasMask; };

kernel void effect_mask_blend_kernel(
    texture2d<half, access::read> before [[texture(0)]],
    texture2d<half, access::read> after [[texture(1)]],
    texture2d<half, access::sample> mask [[texture(2)]],
    texture2d<half, access::write> result [[texture(3)]],
    constant EffectMaskBlendParams &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint2 size = uint2(result.get_width(), result.get_height());
    if (any(gid >= size)) return;
    constexpr sampler s(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5f) / float2(size);
    float coverage = p.hasMask ? float(mask.sample(s, uv).r) : 1.0f;
    result.write(mix(before.read(gid), after.read(gid), half(saturate(coverage * p.opacity))), gid);
}

struct ColorMaskParams {
    float4 target, replacement;
    float hue, saturation, brightness, softness, choke, despill, blend;
    int space, mode, invert;
};

static inline float3 maskHSV(float3 c) {
    float hi = max(c.r, max(c.g, c.b)), lo = min(c.r, min(c.g, c.b));
    return float3(rgbToHsl(c).x, (hi-lo) / max(hi, 1e-5f), hi);
}

static inline float maskWeight(float delta, float tolerance, constant ColorMaskParams &p) {
    float edge = saturate(tolerance - 0.25f * p.choke);
    return 1.0f - smoothstep(edge, edge + max(1e-5f, p.softness), delta);
}

kernel void color_mask_kernel(
    texture2d<half, access::read> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant ColorMaskParams &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= outputTex.get_width() || gid.y >= outputTex.get_height()) return;
    float4 src = float4(inputTex.read(gid));
    float3 rgb = src.rgb / max(src.a, 1e-5f);
    float3 pixel = linearToSrgb(saturate(rgb));
    float3 target = linearToSrgb(saturate(p.target.rgb));
    float m;
    if (p.space == 0) {
        float3 a = maskHSV(pixel), b = maskHSV(target);
        float dh = abs(a.x - b.x);
        float hue = b.y < 1e-4f ? 1.0f : maskWeight(2.0f * min(dh, 1.0f-dh), p.hue, p);
        m = hue * maskWeight(abs(a.y-b.y), p.saturation, p) * maskWeight(abs(a.z-b.z), p.brightness, p);
    } else {
        float3 d = pixel - target;
        float2 chroma = float2(dot(d, float3(-0.168736f, -0.331264f, 0.5f)),
                               dot(d, float3(0.5f, -0.418688f, -0.081312f)));
        m = maskWeight(p.space == 1 ? length(d) / sqrt(3.0f) : length(chroma), p.hue, p);
    }
    if (p.invert) m = 1.0f - m;
    float lum = luminance(rgb);
    float3 tint = p.target.rgb - luminance(p.target.rgb);
    float spill = max(0.0f, dot(rgb - lum, tint) / max(dot(tint, tint), 1e-5f));
    float3 clean = max(rgb - tint * spill * p.despill * 4.0f * m * (1.0f-m), 0.0f);
    float4 result;
    if (p.mode == 1) {
        result = float4(mix(float3(lum), clean, m), 1.0f);
    } else if (p.mode == 2) {
        result = float4(float3(m), 1.0f);
    } else if (p.mode == 3) {
        float3 replacement = p.replacement.rgb * (lum / max(0.01f, luminance(p.replacement.rgb)));
        result = float4(mix(clean, replacement, m * p.replacement.a), 1.0f);
    } else {
        result = float4(clean * m, m);
    }
    outputTex.write(half4(mix(src, result * src.a, p.blend)), gid);
}

// Read only the pre-effect neighborhood. The center nine samples drive the picker.
kernel void picker_patch_kernel(
    texture2d<half, access::read> source [[texture(0)]],
    texture2d<half, access::write> patch [[texture(1)]],
    constant float2 &uv [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= patch.get_width() || gid.y >= patch.get_height()) return;
    int2 size = int2(source.get_width(), source.get_height());
    int2 pos = clamp(int2(uv * float2(size)) + int2(gid) - 4, int2(0), size-1);
    float4 src = float4(source.read(uint2(pos)));
    float3 c = linearToSrgb(saturate(src.rgb / max(src.a, 1e-5f)));
    patch.write(half4(half3(c), half(src.a)), gid);
}

// Both inputs are premultiplied, linear-light images in the same coordinate space.
inline float4 transitionSample(texture2d<half, access::sample> tex, float2 uv,
                               float2 size, float4 motion, float4 layout, float phase) {
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 d = (uv - layout.xy) * size;
    float shutter = motion.w * motion.x * (1.f - motion.x);
    int taps = shutter > 0.001f && (motion.y != 0.f || motion.z != 0.f) ? 12 : 1;
    float4 sum = 0;
    for (int i = 0; i < taps; ++i) {
        float t = phase + shutter * ((float(i) + 0.5f) / float(taps) - 0.5f);
        float a = -motion.z * t;
        float2 q = float2(cos(a)*d.x - sin(a)*d.y, sin(a)*d.x + cos(a)*d.y);
        sum += float4(sampleWithWrap(tex, s, layout.xy + q * exp(-motion.y*t) / size, int(layout.z)));
    }
    return sum / float(taps);
}

kernel void layer_transition_kernel(texture2d<half, access::sample> from [[texture(0)]],
                                    texture2d<half, access::sample> to [[texture(1)]],
                                    texture2d<half, access::write> dst [[texture(2)]],
                                    constant float4 *args [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float2 size = float2(dst.get_width(), dst.get_height());
    float2 uv = (float2(gid) + 0.5f) / size;
    float p = args[0].x;
    int mode = int(args[1].w);
    float4 a = 0, b = 0;
    if (mode != 0 && p < 1.f) a = transitionSample(from, uv, size, args[0], args[1], p);
    if (mode != 1 && p > 0.f) b = transitionSample(to, uv, size, args[0], args[1], p - 1.f);
    float soft = args[2].x;
    if (soft > 0 && p > 0 && p < 1) {
        float4 ref = mode == 0 ? b : a;
        float luma = saturate(dot(ref.rgb, float3(0.2126f,0.7152f,0.0722f)) / max(ref.a, 1e-5f));
        p = smoothstep(0.f, soft, p * (1.f + soft) - (1.f - luma));
    }
    dst.write(half4(mix(a, b, p)), gid);
}
