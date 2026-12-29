#include <metal_stdlib>
#include "CommonTypes.metal"
using namespace metal;

struct DeepBloomPrefilterParams {
    float threshold;
    float thresholdSmooth;
};

struct DeepBloomFilterParams {
    float radius;
    float aspectRatio; // > 1 橫向拉絲感
    float levelWeight;
};

struct DeepBloomCompositeParams {
    float4 tintAndMix; // xyz = linear tint, w = originalMix (0..1)
    float exposure;
    float chromaticSpread;
};

/// Pass 1: Soft-knee 高光萃取
kernel void deep_bloom_prefilter_kernel(
    texture2d<half, access::sample> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant DeepBloomPrefilterParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = outputTex.get_width();
    uint height = outputTex.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    constexpr sampler samp(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5f) / float2(width, height);
    float4 c = float4(inputTex.sample(samp, uv));
    float luma = max(c.r, max(c.g, c.b));
    float knee = max(params.thresholdSmooth, 0.001f);
    float soft = clamp(luma - params.threshold + knee, 0.0f, 2.0f * knee);
    soft = (soft * soft) / (4.0f * knee);
    float contribution = max(soft, luma - params.threshold) / max(luma, 1e-4f);
    outputTex.write(half4(half3(c.rgb * max(contribution, 0.0f)), 1.0h), gid);
}

/// Pass 2: Dual-Kawase Downsample（支援寬高比拉絲）
kernel void deep_bloom_downsample_kernel(
    texture2d<half, access::sample> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant DeepBloomFilterParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = outputTex.get_width();
    uint height = outputTex.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    constexpr sampler samp(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5f) / float2(width, height);
    float2 texel = float2(1.0f / float(inputTex.get_width()), 1.0f / float(inputTex.get_height()));
    float2 offset = texel * params.radius * float2(params.aspectRatio, 1.0f);

    float3 sum = float3(inputTex.sample(samp, uv).rgb) * 4.0f;
    sum += float3(inputTex.sample(samp, uv + float2(-offset.x, -offset.y)).rgb);
    sum += float3(inputTex.sample(samp, uv + float2( offset.x, -offset.y)).rgb);
    sum += float3(inputTex.sample(samp, uv + float2(-offset.x,  offset.y)).rgb);
    sum += float3(inputTex.sample(samp, uv + float2( offset.x,  offset.y)).rgb);

    outputTex.write(half4(half3(sum * 0.125f), 1.0h), gid);
}

/// Pass 3: 反平方律加權 Dual-Kawase Upsample
kernel void deep_bloom_upsample_kernel(
    texture2d<half, access::sample> lowerTex [[texture(0)]],
    texture2d<half, access::read> currentTex [[texture(1)]],
    texture2d<half, access::write> outputTex [[texture(2)]],
    constant DeepBloomFilterParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = outputTex.get_width();
    uint height = outputTex.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    constexpr sampler samp(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5f) / float2(width, height);
    float2 texel = float2(1.0f / float(lowerTex.get_width()), 1.0f / float(lowerTex.get_height()));
    float2 offset = texel * params.radius * float2(params.aspectRatio, 1.0f);

    float3 sum = float3(lowerTex.sample(samp, uv + float2(-offset.x * 2.0f, 0.0f)).rgb);
    sum += float3(lowerTex.sample(samp, uv + float2( offset.x * 2.0f, 0.0f)).rgb);
    sum += float3(lowerTex.sample(samp, uv + float2(0.0f, -offset.y * 2.0f)).rgb);
    sum += float3(lowerTex.sample(samp, uv + float2(0.0f,  offset.y * 2.0f)).rgb);
    sum += float3(lowerTex.sample(samp, uv + float2(-offset.x, -offset.y)).rgb) * 2.0f;
    sum += float3(lowerTex.sample(samp, uv + float2( offset.x, -offset.y)).rgb) * 2.0f;
    sum += float3(lowerTex.sample(samp, uv + float2(-offset.x,  offset.y)).rgb) * 2.0f;
    sum += float3(lowerTex.sample(samp, uv + float2( offset.x,  offset.y)).rgb) * 2.0f;

    float3 upsampled = sum / 12.0f;
    float3 base = float3(currentTex.read(gid).rgb);
    outputTex.write(half4(half3(base + upsampled * params.levelWeight), 1.0h), gid);
}

/// Pass 4: 與原圖合成（含 RGB 色散擴散、原圖混合與微量 Dither 防暗部色帶）
kernel void deep_bloom_composite_kernel(
    texture2d<half, access::read> originalTex [[texture(0)]],
    texture2d<half, access::sample> bloomTex [[texture(1)]],
    texture2d<half, access::write> outputTex [[texture(2)]],
    constant DeepBloomCompositeParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = outputTex.get_width();
    uint height = outputTex.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    constexpr sampler samp(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5f) / float2(width, height);
    float2 dir = (uv - 0.5f) * (params.chromaticSpread * 0.015f);

    float r = float(bloomTex.sample(samp, uv + dir).r);
    float g = float(bloomTex.sample(samp, uv).g);
    float b = float(bloomTex.sample(samp, uv - dir).b);
    float3 bloom = float3(r, g, b) * params.tintAndMix.xyz * params.exposure;

    // 輕量抖動抑制 8-bit 輸出色帶
    float dither = (hash31(float3(float2(gid), 1.0f)) - 0.5f) * (1.0f / 512.0f);
    half4 orig = originalTex.read(gid);
    float3 combined = max(float3(orig.rgb) * clamp(params.tintAndMix.w, 0.0f, 1.0f) + bloom + dither, 0.0f);
    outputTex.write(half4(half3(combined), orig.a), gid);
}
