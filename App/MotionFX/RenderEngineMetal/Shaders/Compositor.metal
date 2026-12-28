#include <metal_stdlib>
#include "CommonTypes.metal"
using namespace metal;

struct LayerCompositeParams {
    // 輸出畫布座標 -> 圖層 UV 座標的 3x3 反變換矩陣 (row-major 3x3 存為三個 float4)
    float4 invRow0;
    float4 invRow1;
    float4 invRow2;
    float opacity;    // 0.0 ~ 1.0
    int blendMode;    // 0..12 對應 EditorCore.BlendMode
    int layerWidth;
    int layerHeight;
};

struct OutputTransformParams {
    int colorSpace;      // 0 = Rec.709, 1 = Display P3
    int enableToneMap;   // 0 = off, 1 = soft ACES-like
    float ditherAmount;  // 預設 1.0 / 512.0
};

static inline float3 blendChannel(float3 base, float3 src, int mode) {
    switch (mode) {
        case 1: // add
            return base + src;
        case 2: // screen
            return 1.0f - (1.0f - base) * (1.0f - src);
        case 3: // multiply
            return base * src;
        case 4: // overlay
            return select(
                1.0f - 2.0f * (1.0f - base) * (1.0f - src),
                2.0f * base * src,
                base < 0.5f
            );
        case 5: { // softLight
            float3 lo = 2.0f * base * src + base * base * (1.0f - 2.0f * src);
            float3 hi = 2.0f * base * (1.0f - src) + sqrt(max(base, 0.0f)) * (2.0f * src - 1.0f);
            return select(hi, lo, src < 0.5f);
        }
        case 6: // hardLight
            return select(
                1.0f - 2.0f * (1.0f - src) * (1.0f - base),
                2.0f * src * base,
                src < 0.5f
            );
        case 7: // lighten
            return max(base, src);
        case 8: // darken
            return min(base, src);
        case 9: // difference
            return abs(base - src);
        case 10: // exclusion
            return base + src - 2.0f * base * src;
        case 11: // colorDodge
            return min(base / max(1.0f - src, 1e-4f), 8.0f);
        case 12: // colorBurn
            return max(1.0f - (1.0f - base) / max(src, 1e-4f), 0.0f);
        default: // normal
            return src;
    }
}

/// 2D 仿射矩陣反變換 + Premultiplied Alpha 13 種混合模式合成著色器
kernel void layer_composite_kernel(
    texture2d<half, access::read> baseTex [[texture(0)]],
    texture2d<half, access::sample> layerTex [[texture(1)]],
    texture2d<half, access::write> outputTex [[texture(2)]],
    constant LayerCompositeParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = outputTex.get_width();
    uint height = outputTex.get_height();
    if (gid.x >= width || gid.y >= height) {
        return;
    }

    half4 basePremul = baseTex.read(gid);
    float2 outPos = float2(gid) + 0.5f;

    float localX = dot(params.invRow0.xyz, float3(outPos, 1.0f));
    float localY = dot(params.invRow1.xyz, float3(outPos, 1.0f));
    float localW = max(dot(params.invRow2.xyz, float3(outPos, 1.0f)), 1e-6f);
    float2 uv = float2(localX / localW, localY / localW) / float2(max(params.layerWidth, 1), max(params.layerHeight, 1));

    if (uv.x < 0.0f || uv.x > 1.0f || uv.y < 0.0f || uv.y > 1.0f) {
        outputTex.write(basePremul, gid);
        return;
    }

    constexpr sampler linearSampler(coord::normalized, filter::linear, address::clamp_to_edge);
    half4 srcPremul = layerTex.sample(linearSampler, uv);
    float srcA = clamp(float(srcPremul.a) * params.opacity, 0.0f, 1.0f);
    if (srcA <= 1e-5f) {
        outputTex.write(basePremul, gid);
        return;
    }

    float baseA = clamp(float(basePremul.a), 0.0f, 1.0f);
    float3 baseRGB = baseA > 1e-5f ? float3(basePremul.rgb) / baseA : float3(0.0f);
    float3 srcRGB = float3(srcPremul.rgb) / max(float(srcPremul.a), 1e-5f);

    float3 blended = blendChannel(baseRGB, srcRGB, params.blendMode);
    float outA = srcA + baseA * (1.0f - srcA);
    float3 outPremulRGB =
        srcA * (1.0f - baseA) * srcRGB +
        srcA * baseA * blended +
        (1.0f - srcA) * baseA * baseRGB;

    outputTex.write(half4(half3(max(outPremulRGB, 0.0f)), half(outA)), gid);
}

static inline float3 acesToneMap(float3 x) {
    const float a = 2.51f;
    const float b = 0.03f;
    const float c = 2.43f;
    const float d = 0.59f;
    const float e = 0.14f;
    return clamp((x * (a * x + b)) / (x * (c * x + d) + e), 0.0f, 1.0f);
}

/// 最終輸出色彩空間轉換（Linear FP16 -> Tone Mapping -> Rec.709 / Display P3）
kernel void output_transform_kernel(
    texture2d<half, access::read> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant OutputTransformParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = outputTex.get_width();
    uint height = outputTex.get_height();
    if (gid.x >= width || gid.y >= height) {
        return;
    }

    half4 src = inputTex.read(gid);
    float3 rgb = max(float3(src.rgb), 0.0f);
    if (params.enableToneMap != 0) {
        rgb = acesToneMap(rgb);
    }

    // 線性 sRGB -> Display P3 矩陣轉換（當輸出色彩空間設為 P3）
    if (params.colorSpace == 1) {
        float3 p3;
        p3.r = 0.822462f * rgb.r + 0.177538f * rgb.g;
        p3.g = 0.033194f * rgb.r + 0.966806f * rgb.g;
        p3.b = 0.017083f * rgb.r + 0.072397f * rgb.g + 0.910520f * rgb.b;
        rgb = max(p3, 0.0f);
    }

    float3 encoded = linearToSrgb(rgb);
    float dither = (hash31(float3(float2(gid), 7.0f)) - 0.5f) * params.ditherAmount;
    encoded = clamp(encoded + dither, 0.0f, 1.0f);
    outputTex.write(half4(half3(encoded), src.a), gid);
}
