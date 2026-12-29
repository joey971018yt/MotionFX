#include <metal_stdlib>
#include "CommonTypes.metal"
using namespace metal;

struct ColorAdjustParams {
    float2 vignetteCenter;
    float exposureEV;
    float offset;
    float gamma;
    float brightness;
    float contrast;
    float saturation;
    float temperature;
    float tint;
    float highlights;
    float shadows;
    float vibrance;
    float vignetteAmount;
    float vignetteMidpoint;
    float vignetteFeather;
    float vignetteRoundness;
    float invertBlend;
    float grainAmount;
    float grainSize;
    float timeSeed;
    int grainMonochrome;
};

struct MicroContrastParams {
    float amount;
    float radiusPx;
    float edgeThreshold;
};

struct DirectionalZoomBlurParams {
    float2 centerUV;
    int mode;        // 0 = directional, 1 = zoom, 2 = spin
    float angleRad;
    float lengthPx;
    float amount;
    int samples;
    int edgeMode;
};

struct OpticsCompensationParams {
    float2 viewCenter;
    float fovRad;
    float scaleFactor;
    int reverseLens;
    int edgeMode;
};

/// 整合調色（含高光／陰影／自然飽和度／色調）、圓度暗角、反轉與單色／彩色膠片顆粒著色器
kernel void color_adjust_kernel(
    texture2d<half, access::read> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant ColorAdjustParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = outputTex.get_width();
    uint height = outputTex.get_height();
    if (gid.x >= width || gid.y >= height) {
        return;
    }

    half4 src = inputTex.read(gid);
    float a = float(src.a);
    float3 rgb = a > 1e-5f ? float3(src.rgb) / a : float3(0.0f);

    // Exposure / Offset / Gamma
    rgb = rgb * exp2(params.exposureEV) + params.offset;
    rgb = pow(max(rgb, 0.0f), 1.0f / max(params.gamma, 0.05f));

    // Brightness / Contrast
    rgb = (rgb - 0.18f) * params.contrast + 0.18f + params.brightness;

    // Highlights / Shadows
    float preLuma = luminance(max(rgb, 0.0f));
    if (abs(params.shadows) > 0.001f) {
        float shadowMask = 1.0f - smoothstep(0.0f, 0.55f, preLuma);
        rgb = max(rgb + params.shadows * shadowMask * 0.25f, 0.0f);
    }
    if (abs(params.highlights) > 0.001f) {
        float highlightMask = smoothstep(0.45f, 1.2f, preLuma);
        rgb = max(rgb * (1.0f + params.highlights * highlightMask * 0.55f), 0.0f);
    }

    // Temperature（冷暖白平衡）& Tint（綠↔洋紅偏移）
    rgb.r *= (1.0f + params.temperature * 0.18f + params.tint * 0.10f);
    rgb.g *= (1.0f - params.tint * 0.14f);
    rgb.b *= (1.0f - params.temperature * 0.18f + params.tint * 0.10f);

    // Saturation & Vibrance（自然飽和度優先增強低飽和色）
    float luma = luminance(rgb);
    rgb = mix(float3(luma), rgb, params.saturation);
    if (abs(params.vibrance) > 0.001f) {
        float maxC = max(rgb.r, max(rgb.g, rgb.b));
        float minC = min(rgb.r, min(rgb.g, rgb.b));
        float satEst = clamp((maxC - minC) / max(maxC, 1e-4f), 0.0f, 1.0f);
        float vibWeight = 1.0f - satEst;
        rgb = mix(float3(luminance(rgb)), rgb, max(0.0f, 1.0f + params.vibrance * vibWeight));
    }

    // Invert
    if (params.invertBlend > 0.001f) {
        float3 inv = max(1.0f - rgb, 0.0f);
        rgb = mix(rgb, inv, clamp(params.invertBlend, 0.0f, 1.0f));
    }

    // Vignette（支援中心點與圓度控制）
    if (abs(params.vignetteAmount) > 0.001f) {
        float2 uv = (float2(gid) + 0.5f) / float2(width, height);
        float2 vDelta = (uv - params.vignetteCenter) * 2.0f;
        float aspect = float(width) / max(float(height), 1.0f);
        float roundMix = clamp(params.vignetteRoundness, 0.0f, 1.0f);
        vDelta.x *= mix(1.0f, aspect, roundMix);
        float dist = length(vDelta);
        float vig = smoothstep(params.vignetteMidpoint, params.vignetteMidpoint + max(params.vignetteFeather, 0.01f), dist);
        rgb *= (1.0f - vig * params.vignetteAmount);
    }

    // Film Grain（支援單色／彩色顆粒）
    if (params.grainAmount > 0.001f) {
        float2 gCoord = floor(float2(gid) / max(params.grainSize, 0.5f));
        if (params.grainMonochrome != 0) {
            float n = hash31(float3(gCoord, params.timeSeed)) * 2.0f - 1.0f;
            rgb += n * params.grainAmount;
        } else {
            float nr = hash31(float3(gCoord, params.timeSeed)) * 2.0f - 1.0f;
            float ng = hash31(float3(gCoord + float2(17.1f, 3.7f), params.timeSeed + 5.3f)) * 2.0f - 1.0f;
            float nb = hash31(float3(gCoord + float2(-9.4f, 23.2f), params.timeSeed + 11.7f)) * 2.0f - 1.0f;
            rgb += float3(nr, ng, nb) * params.grainAmount;
        }
    }

    rgb = max(rgb, 0.0f) * a;
    outputTex.write(half4(half3(rgb), src.a), gid);
}

/// 高畫質微對比銳化（等效 BCC Unsharp Mask，短影音 4K CC 核心）
kernel void micro_contrast_sharpen_kernel(
    texture2d<half, access::sample> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant MicroContrastParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = outputTex.get_width();
    uint height = outputTex.get_height();
    if (gid.x >= width || gid.y >= height) {
        return;
    }

    constexpr sampler linearSampler(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5f) / float2(width, height);
    float2 texel = float2(1.0f / float(width), 1.0f / float(height)) * max(params.radiusPx, 0.5f);

    half4 centerFull = inputTex.sample(linearSampler, uv);
    float3 center = float3(centerFull.rgb);

    // 9-tap 高斯近似基底
    float3 blur = center * 0.25f;
    blur += float3(inputTex.sample(linearSampler, uv + float2(-texel.x, 0.0f)).rgb) * 0.125f;
    blur += float3(inputTex.sample(linearSampler, uv + float2( texel.x, 0.0f)).rgb) * 0.125f;
    blur += float3(inputTex.sample(linearSampler, uv + float2(0.0f, -texel.y)).rgb) * 0.125f;
    blur += float3(inputTex.sample(linearSampler, uv + float2(0.0f,  texel.y)).rgb) * 0.125f;
    blur += float3(inputTex.sample(linearSampler, uv + float2(-texel.x, -texel.y)).rgb) * 0.0625f;
    blur += float3(inputTex.sample(linearSampler, uv + float2( texel.x, -texel.y)).rgb) * 0.0625f;
    blur += float3(inputTex.sample(linearSampler, uv + float2(-texel.x,  texel.y)).rgb) * 0.0625f;
    blur += float3(inputTex.sample(linearSampler, uv + float2( texel.x,  texel.y)).rgb) * 0.0625f;

    float3 detail = center - blur;
    float edgeMag = length(detail);
    float mask = smoothstep(params.edgeThreshold, params.edgeThreshold + 0.05f, edgeMag);
    // 輕量夾限高光/暗部避免刺眼白邊
    float3 sharpened = max(center + clamp(detail, -0.5f, 0.5f) * (params.amount * mask), 0.0f);
    outputTex.write(half4(half3(sharpened), centerFull.a), gid);
}

/// 方向模糊 / 放射縮放模糊 / 旋轉模糊
kernel void blur_directional_zoom_kernel(
    texture2d<half, access::sample> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant DirectionalZoomBlurParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = outputTex.get_width();
    uint height = outputTex.get_height();
    if (gid.x >= width || gid.y >= height) {
        return;
    }

    constexpr sampler linearSampler(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 res = float2(width, height);
    float2 uv = (float2(gid) + 0.5f) / res;
    int sampleCount = clamp(params.samples, 3, 32);

    float4 acc = float4(0.0f);
    if (params.mode == 0) {
        float2 dir = float2(cos(params.angleRad), sin(params.angleRad)) * (params.lengthPx / max(res, float2(1.0f)));
        for (int i = 0; i < sampleCount; ++i) {
            float t = float(i) / float(sampleCount - 1) - 0.5f;
            acc += float4(sampleWithWrap(inputTex, linearSampler, uv + dir * t, params.edgeMode));
        }
    } else if (params.mode == 1) {
        float2 delta = (uv - params.centerUV) * clamp(params.amount * 0.01f, 0.0f, 0.9f);
        for (int i = 0; i < sampleCount; ++i) {
            float t = float(i) / float(sampleCount - 1);
            acc += float4(sampleWithWrap(inputTex, linearSampler, uv - delta * t, params.edgeMode));
        }
    } else {
        float2 centered = uv - params.centerUV;
        float maxAngle = params.amount * 0.01f * 0.6f;
        for (int i = 0; i < sampleCount; ++i) {
            float t = float(i) / float(sampleCount - 1) - 0.5f;
            float ang = maxAngle * t;
            float c = cos(ang), s = sin(ang);
            float2 rotated = float2(c * centered.x - s * centered.y, s * centered.x + c * centered.y) + params.centerUV;
            acc += float4(sampleWithWrap(inputTex, linearSampler, rotated, params.edgeMode));
        }
    }

    outputTex.write(half4(acc / float(sampleCount)), gid);
}

/// 光學補償（Optics Compensation，支援縮放補償與邊緣模式）
kernel void optics_compensation_kernel(
    texture2d<half, access::sample> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant OpticsCompensationParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = outputTex.get_width();
    uint height = outputTex.get_height();
    if (gid.x >= width || gid.y >= height) {
        return;
    }

    constexpr sampler linearSampler(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5f) / float2(width, height);
    float2 centered = (uv - params.viewCenter) / max(params.scaleFactor, 0.2f);
    float r = length(centered);
    float k = tan(clamp(params.fovRad, 0.0f, 2.8f) * 0.5f) * 0.35f;

    float factor = (params.reverseLens != 0) ? (1.0f - k * r * r) : (1.0f + k * r * r);
    float2 warpedUV = params.viewCenter + centered * max(factor, 0.1f);
    outputTex.write(sampleWithWrap(inputTex, linearSampler, warpedUV, params.edgeMode), gid);
}
