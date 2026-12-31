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

// The same progress and seed always produce the same image, including on reverse scrubs.
inline float4 transitionFetch(texture2d<half, access::sample> tex, float2 uv) {
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
    return float4(tex.sample(s, uv));
}

inline float4 transitionDefocus(texture2d<half, access::sample> tex, float2 uv, float2 radius, float gain) {
    // Golden-angle disk with luminance-weighted highlights and premultiplied alpha.
    float4 sum = 0;
    float weights = 0;
    float2 unit = float2(1, 0);
    for (int i = 0; i < 32; ++i) {
        float2 offset = unit * sqrt((float(i) + 0.5f) / 32.f);
        float4 c = transitionFetch(tex, uv + radius * offset);
        float weight = 1.f + gain * 6.f * smoothstep(0.4f, 1.f, max(c.r, max(c.g, c.b)));
        sum += c * weight;
        weights += weight;
        unit = float2(-0.7373689f*unit.x - 0.6754903f*unit.y, 0.6754903f*unit.x - 0.7373689f*unit.y);
    }
    return sum / weights;
}

inline float transitionFront(float t, float position, float softness) {
    float width = max(0.0001f, softness);
    return smoothstep(0.f, width, t * (1.f + width) - position);
}

kernel void echo_kernel(texture2d<half,access::sample> src [[texture(0)]],
                        array<texture2d<half,access::sample>,4> past [[texture(1)]],
                        texture2d<half,access::write> dst [[texture(5)]],
                        constant float2 &args [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float2 uv = (float2(gid)+.5f)/float2(dst.get_width(),dst.get_height());
    float4 sum = transitionFetch(src,uv);
    float w = 1.f, total = 1.f;
    for (int i=0; i<int(args.x); ++i) {
        w *= args.y;
        sum += transitionFetch(past[i],uv)*w;
        total += w;
    }
    dst.write(half4(sum/total),gid);
}

kernel void light_sweep_kernel(texture2d<half,access::sample> src [[texture(0)]],
                               texture2d<half,access::write> dst [[texture(1)]],
                               constant float4 *args [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float2 size = float2(dst.get_width(),dst.get_height());
    float2 uv = (float2(gid)+.5f)/size;
    float4 c = transitionFetch(src,uv);
    float2 dir = float2(cos(args[0].y),sin(args[0].y));
    float width = max(.001f,args[0].w);
    float pos = dot((uv-.5f)*size,dir)/dot(abs(dir),size);
    float d = abs(pos-(args[0].x-.5f)*(1.f+2.f*width))/width;
    float shine = 1.f-smoothstep(0.f,1.f,d);
    c.rgb += c.a*args[0].z*shine*shine*mix(float3(.65f,.85f,1.f),float3(1.f,.72f,.31f),args[1].x);
    dst.write(half4(c),gid);
}

// Integrate the same parametric motion for previews, seeks and export.
inline float4 impactSample(texture2d<half, access::sample> a, texture2d<half, access::sample> b,
                           float2 uv, float2 aspect, float2 dir, float t, constant float4 *args) {
    int style = int(args[1].x);
    float3 k = args[1].yzw;
    bool hasA = args[0].y != 0, hasB = args[0].y != 1;
    // Damped zoom crosses the resting scale and settles exactly at the endpoint.
    float tail = saturate((t-.62f)/.38f);
    float rebound = args[3].z*sin(2.f*M_PI_F*tail)*tail*(1.f-tail);
    uv = .5f + (uv-.5f)/(1.f+rebound);
    if (any(uv < 0.f) || any(uv > 1.f)) return 0;
    float2 p = (uv - .5f) * aspect;
    float span = dot(abs(dir), aspect);
    float pulse = 4.f*t*(1.f-t);
    float swing = args[3].z * sin(2.f*M_PI_F*t) * pulse * .14f;
    float phase = t - swing;
    float2 q = uv;
    bool back = t >= .5f;
    float shade = 1.f;
    if (style == 11 || style == 12) {
        float offset = phase - smoothstep(.32f, .68f, t);
        if (style == 11) {
            float angle = k.y * (pulse + swing);
            float2 r = float2(cos(angle), sin(angle));
            p = float2(dot(p, float2(r.x,-r.y)), dot(p,r.yx)) / (1.f+k.x*pulse);
            p += dir * span * offset;
        } else {
            p -= dir * dot(p, dir) * k.x * pulse * .96f;
            p += dir * offset * span * k.x;
        }
        q = 1.f - abs(fmod(4.5f + p/aspect, 2.f) - 1.f);
        float4 ca = hasA ? transitionFetch(a,q) : float4(0);
        float4 cb = hasB ? transitionFetch(b,q) : float4(0);
        return mix(ca, cb, smoothstep(.32f,.68f,t));
    } else if (style == 13) {
        float d = dot(p,dir)/span + .5f;
        bool left = d < k.x;
        float shift = (left ? -k.x : 1.f-k.x) * phase;
        back = abs(d-k.x) < abs(shift);
        q = back ? uv : uv-dir*shift*span/aspect;
    } else if (style <= 17) {
        int axis = int(args[2].z);
        float2 v = axis >= 2 ? uv.yx : uv;
        if (axis % 2) v.x = 1.f-v.x;
        if (style == 14) {
            float x = v.x + k.x*phase;
            v.x = fract(x);
            back = floor(x) >= ceil(k.x*.5f);
            shade = smoothstep(0.f, max(.00001f,k.y*.5f), min(v.x,1.f-v.x));
        } else if (style == 16) {
            float angle = phase*M_PI_F;
            float x = v.x-.5f;
            float denom = abs(cos(angle)) + (back ? -1.f : 1.f)*x*sin(angle)*k.x;
            if (denom <= .00001f) return 0;
            v = .5f + float2(x,(v.y-.5f)*abs(cos(angle))) / denom;
            shade = .35f + .65f*abs(cos(angle));
        } else {
            // Inverse perspective on two faces sharing a vertical hinge.
            float seam = style == 15 ? 1.f-sin(phase*M_PI_2_F)/(sin(phase*M_PI_2_F)+cos(phase*M_PI_2_F)) : 1.f-phase;
            back = v.x >= seam;
            float distance = abs(v.x-seam) / max(.00001f, back ? 1.f-seam : seam);
            float z = k.x*pulse*(style == 15 ? .6f : .95f);
            float f = distance / (1.f+z*(1.f-distance));
            v.x = back ? f : 1.f-f;
            v.y = .5f+(v.y-.5f)*(1.f+z*f);
            if (style == 17) v.y += .22f*pulse*sin(v.x*M_PI_F)*(back ? 1.f : -1.f);
            shade = 1.f - .52f*z*f;
        }
        if (any(v < 0.f) || any(v > 1.f)) return 0;
        if (axis % 2) v.x = 1.f-v.x;
        q = axis >= 2 ? v.yx : v;
    } else {
        float2 ray = uv-args[2].xy;
        float band = style == 18 ? dot(p, float2(-dir.y,dir.x))*240.f :
                     (dot(ray,ray) > 0.f ? atan2(ray.y,ray.x)*60.f : 0.f);
        float noise = hash31(float3(floor(band),args[0].w,1.f));
        float2 trail = (style == 18 ? dir/aspect : ray) * (pulse+swing) * k.x * (.1f+.55f*noise);
        float4 ca = hasA ? transitionFetch(a,uv) : float4(0);
        float4 cb = hasB ? transitionFetch(b,uv) : float4(0);
        float4 base = mix(ca,cb,t);
        float3 glow = 0;
        for (int j=1; j<=8; ++j) {
            q = uv - trail * (float(j)/8.f);
            float3 col = hasA ? transitionFetch(a,q).rgb : float3(0);
            float3 next = hasB ? transitionFetch(b,q).rgb : float3(0);
            glow += mix(col,next,t) * (1.f-float(j)/9.f);
        }
        float3 tint = style == 18 ? float3(.35f,1.4f,1.1f) : float3(1.25f,1.f,.7f);
        base.rgb += glow*tint*base.a*k.x*pulse*(.15f+.48f*noise);
        return base;
    }
    float4 result = 0;
    if (back && hasB) result = transitionFetch(b,q);
    if (!back && hasA) result = transitionFetch(a,q);
    result.rgb *= shade;
    return result;
}

kernel void creative_transition_kernel(texture2d<half, access::sample> from [[texture(0)]],
                                       texture2d<half, access::sample> to [[texture(1)]],
                                       texture2d<half, access::write> dst [[texture(2)]],
                                       constant float4 *args [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float2 size = float2(dst.get_width(), dst.get_height());
    float2 uv = (float2(gid) + 0.5f) / size;
    float t = args[0].x, seed = args[0].w;
    bool hasA = args[0].y != 0, hasB = args[0].y != 1;
    if (t <= 0 || t >= 1) {
        float4 edge = 0;
        if (t <= 0 && hasA) edge = transitionFetch(from, uv);
        if (t >= 1 && hasB) edge = transitionFetch(to, uv);
        dst.write(half4(edge), gid);
        return;
    }
    float2 dir = float2(cos(args[0].z), sin(args[0].z));
    float span = dot(abs(dir), size);
    float along = saturate(0.5f + dot((uv - 0.5f) * size, dir) / span);
    float shortSide = min(size.x, size.y);
    float2 aspect = size / shortSide;
    float pulse = 4.f * t * (1.f - t);
    float3 k = args[1].yzw;
    int style = int(args[1].x);
    float4 a = 0, b = 0;
    float2 ua = uv, ub = uv;
    float progress = t;
    float3 light = 0;
    if (style >= 11) {
        float shutter = args[3].w * args[2].w;
        int taps = shutter > .00001f ? (style >= 18 ? 3 : 8) : 1;
        float4 sum = 0;
        for (int i=0; i<taps; ++i) {
            float u = saturate(t + shutter*((float(i)+.5f)/float(taps)-.5f));
            u += u*(1.f-u)*(args[3].y*u-args[3].x*(1.f-u));
            sum += impactSample(from,to,uv,aspect,dir,u,args);
        }
        dst.write(half4(sum/float(taps)),gid);
        return;
    }
    if (style == 1) { // Whip pan: integrate the moving seam over the shutter.
        float4 sum = 0;
        int taps = k.x > 0.f ? 16 : 1;
        for (int i = 0; i < taps; ++i) {
            float phase = t + ((float(i)+0.5f) / float(taps) - 0.5f) * pulse * k.x * 0.36f;
            float2 delta = dir * span / size;
            if (along >= phase) {
                if (hasA) sum += transitionFetch(from, uv - phase * delta);
            } else if (hasB) sum += transitionFetch(to, uv + (1.f - phase) * delta);
        }
        dst.write(half4(sum / float(taps)), gid);
        return;
    }
    if (style == 2) {
        float2 radius = pulse * k.x / aspect;
        if (hasA) a = transitionDefocus(from, uv, radius, k.y);
        if (hasB) b = transitionDefocus(to, uv, radius, k.y);
        dst.write(half4(mix(a, b, t)), gid);
        return;
    }
    switch (style) {
        case 3: { // Moving ribbons of coloured light.
            float noise = valueNoise3D(float3(uv * aspect * 3.f, seed + t));
            float d = along - mix(-0.2f, 1.2f, t) + 0.12f * noise;
            float ribbon = exp(-24.f*d*d) + 0.45f * exp(-170.f*(d+0.25f)*(d+0.25f));
            light = mix(float3(0.09f,0.52f,1.f), float3(1.f,0.25f,0.025f), k.y)
                    * ribbon * k.x * pulse * 1.8f;
            break;
        }
        case 4: {
            float n = valueNoise3D(float3(uv * aspect * 5.f, seed)) +
                      0.35f * valueNoise3D(float3(uv * aspect * 22.f, seed + 13.f));
            float d = (along + 0.3f + 0.2f*n) / 1.6f;
            progress = transitionFront(t, d, k.y);
            float dist = abs(t * (1.f+k.y) - 0.5f*k.y - d);
            light = pulse * k.x * (float3(1.2f,0.16f,0.01f)*exp(-15.f*dist)
                                  + float3(1.f,0.86f,0.42f)*exp(-85.f*dist));
            break;
        }
        case 5: {
            float h = hash31(float3(floor(uv.y*k.y), floor(t*20.f), seed));
            float shift = (h-0.5f) * k.x * pulse * 0.55f;
            ua.x += shift;
            ub.x -= shift;
            progress = saturate(t + shift * 2.f);
            break;
        }
        case 6: light = float3(k.x * (1.f - smoothstep(0.f, k.y, abs(t*2.f-1.f)))); break;
        case 7: {
            float3 q = float3(uv * aspect * k.y, seed+t*2.f);
            float2 flow = float2(valueNoise3D(q), valueNoise3D(q+19.3f));
            float2 offset = flow * pulse * k.x * 0.18f / aspect;
            ua += offset;
            ub -= offset;
            progress = saturate(t + flow.y * pulse * 0.24f * k.x);
            break;
        }
        case 8: {
            float block = max(1.f, round(k.x * pulse * shortSide));
            float2 cell = floor((uv-0.5f)*size / block);
            ua = ub = 0.5f + (cell+0.5f)*block / size;
            progress = mix(t, transitionFront(t, hash31(float3(cell,seed)), 0.1f), k.y * pulse);
            break;
        }
        case 9: progress = transitionFront(t, along, k.x); break;
        case 10: {
            float2 center = args[2].xy;
            float2 d = abs(uv-center)*aspect;
            float2 reach = max(center, 1.f-center)*aspect;
            float r = k.y == 2.f ? max(d.x/reach.x,d.y/reach.y) :
                      k.y == 1.f ? (d.x+d.y)/(reach.x+reach.y) : length(d)/length(reach);
            progress = transitionFront(t, r, k.x);
            break;
        }
    }
    if (hasA) a = transitionFetch(from, ua);
    if (hasB) b = transitionFetch(to, ub);
    float4 color = mix(a, b, progress);
    if (style == 5 && k.z > 0) {
        float2 offset = float2(0.035f * pulse * k.z, 0);
        float4 r = 0, blue = 0;
        if (hasA) { r += (1.f-progress)*transitionFetch(from,ua+offset); blue += (1.f-progress)*transitionFetch(from,ua-offset); }
        if (hasB) { r += progress*transitionFetch(to,ub+offset); blue += progress*transitionFetch(to,ub-offset); }
        color.r = r.r;
        color.b = blue.b;
        color.a = max(color.a, max(r.a,blue.a));
    }
    color.rgb = mix(color.rgb, float3(color.a), saturate(light));
    dst.write(half4(color), gid);
}
