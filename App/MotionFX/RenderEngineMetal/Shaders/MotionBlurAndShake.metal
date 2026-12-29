#include <metal_stdlib>
#include "CommonTypes.metal"
using namespace metal;

struct AccumulateParams {
    float weight; // 例如 1.0 / sampleCount
};

struct MultiOctaveShakeParams {
    float timeSeconds;
    float amplitude;
    float frequency;
    float xAmp;
    float yAmp;
    float tiltAmp;
    float zAmp;
    float octaves;
    float seed;
    int motionBlur;
    int samples;
    float shutterDuration;
    float aspect;
    float phase;
    int wrapMode;
};

struct ChromaticWarpParams {
    float2 centerUV;
    float amount;
    float angleRad;
    float redScale;
    float greenScale;
    float blueScale;
    int steps;
    int wrapMode;
};

struct PixelMotionBlurParams {
    float blurAmount;
    float sensitivity;
    int samples;
};

/// Transform 快門多採樣累加著色器
kernel void transform_motion_blur_accumulate_kernel(
    texture2d<half, access::read> sampleTex [[texture(0)]],
    texture2d<half, access::read_write> accumTex [[texture(1)]],
    constant AccumulateParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = accumTex.get_width();
    uint height = accumTex.get_height();
    if (gid.x >= width || gid.y >= height) {
        return;
    }

    half4 prev = accumTex.read(gid);
    half4 cur = sampleTex.read(gid);
    accumTex.write(prev + cur * half(params.weight), gid);
}

static inline float shakeNoise(float t, float octaves, float seed) {
    return fbm3D(float3(t, seed * 0.137f, seed * 0.293f), octaves);
}

/// 進階多頻震動（等效 S_Shake / 短影音卡點 X-Shake，支援相位、自訂快門、包覆模式與動態模糊）
kernel void multi_octave_shake_kernel(
    texture2d<half, access::sample> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant MultiOctaveShakeParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = outputTex.get_width();
    uint height = outputTex.get_height();
    if (gid.x >= width || gid.y >= height) {
        return;
    }

    constexpr sampler linearSampler(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5f) / float2(width, height);
    float2 centered = uv - 0.5f;
    float safeAspect = max(params.aspect, 1e-4f);
    int sampleCount = (params.motionBlur != 0) ? clamp(params.samples, 1, 24) : 1;

    float4 acc = float4(0.0f);
    for (int i = 0; i < sampleCount; ++i) {
        float offsetFrac = (sampleCount == 1) ? 0.0f : (float(i) / float(sampleCount - 1) - 0.5f);
        float t = (params.timeSeconds + offsetFrac * params.shutterDuration) * params.frequency + params.phase;

        float dx = shakeNoise(t, params.octaves, params.seed) * params.amplitude * params.xAmp * 0.08f;
        float dy = shakeNoise(t + 19.7f, params.octaves, params.seed + 3.0f) * params.amplitude * params.yAmp * 0.08f;
        float tilt = shakeNoise(t + 43.1f, params.octaves, params.seed + 7.0f) * params.amplitude * params.tiltAmp * 0.12f;
        float zoom = 1.0f - shakeNoise(t + 71.3f, params.octaves, params.seed + 11.0f) * params.amplitude * params.zAmp * 0.12f;
        zoom = max(zoom, 0.2f);

        float2 p = centered - float2(dx, dy);
        p.x *= safeAspect;
        float c = cos(-tilt), s = sin(-tilt);
        p = float2(c * p.x - s * p.y, s * p.x + c * p.y);
        p *= zoom;
        p.x /= safeAspect;

        acc += float4(sampleWithWrap(inputTex, linearSampler, p + 0.5f, params.wrapMode));
    }

    outputTex.write(half4(acc / float(sampleCount)), gid);
}

/// 色散畸變（等效 S_DistortChroma / RGB Split，支援角度、中心、獨立 R/G/B 縮放與包覆模式）
kernel void chromatic_warp_kernel(
    texture2d<half, access::sample> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant ChromaticWarpParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = outputTex.get_width();
    uint height = outputTex.get_height();
    if (gid.x >= width || gid.y >= height) {
        return;
    }

    constexpr sampler linearSampler(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5f) / float2(width, height);
    float2 centered = uv - params.centerUV;
    float2 dir = float2(cos(params.angleRad), sin(params.angleRad));
    int steps = clamp(params.steps, 1, 16);

    float3 acc = float3(0.0f);
    float alphaAcc = 0.0f;
    float weightSum = 0.0f;

    for (int i = 0; i < steps; ++i) {
        float t = (steps == 1) ? 0.5f : (float(i) / float(steps - 1));
        float scale = (t < 0.5f)
            ? mix(params.redScale, params.greenScale, t * 2.0f)
            : mix(params.greenScale, params.blueScale, (t - 0.5f) * 2.0f);
        float shift = mix(-params.amount, params.amount, t);
        float2 sampleUV = centered / max(scale, 0.2f) + params.centerUV + dir * shift;
        half4 sampleColor = sampleWithWrap(inputTex, linearSampler, sampleUV, params.wrapMode);

        // 光譜權重：R -> G -> B 平滑分配
        float3 specWeight = float3(
            clamp(1.0f - 2.0f * t, 0.0f, 1.0f),
            clamp(1.0f - abs(2.0f * t - 1.0f), 0.0f, 1.0f),
            clamp(2.0f * t - 1.0f, 0.0f, 1.0f)
        );
        acc += float3(sampleColor.rgb) * specWeight;
        alphaAcc += float(sampleColor.a);
        weightSum += 1.0f;
    }

    // 正規化各通道總權重
    float3 norm = float3(
        max(steps > 1 ? 0.25f * float(steps) : 1.0f, 1e-4f),
        max(steps > 1 ? 0.50f * float(steps) : 1.0f, 1e-4f),
        max(steps > 1 ? 0.25f * float(steps) : 1.0f, 1e-4f)
    );
    half3 result = half3(clamp(acc / norm, 0.0f, 16.0f));
    half alpha = half(alphaAcc / max(weightSum, 1.0f));
    outputTex.write(half4(result, alpha), gid);
}

/// 光流像素動態模糊（等效 RSMB）：沿 motionVectors (rg16Float) 方向進行防溢色模糊
kernel void pixel_motion_blur_kernel(
    texture2d<half, access::sample> inputTex [[texture(0)]],
    texture2d<half, access::sample> motionTex [[texture(1)]],
    texture2d<half, access::write> outputTex [[texture(2)]],
    constant PixelMotionBlurParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = outputTex.get_width();
    uint height = outputTex.get_height();
    if (gid.x >= width || gid.y >= height) {
        return;
    }

    constexpr sampler linearSampler(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5f) / float2(width, height);
    float2 resolution = float2(width, height);
    float2 flowPx = float2(motionTex.sample(linearSampler, uv).rg);

    float sensScale = clamp(params.sensitivity / 100.0f, 0.0f, 1.0f);
    float2 velUV = (flowPx / max(resolution, float2(1.0f))) * (params.blurAmount * sensScale);
    float speedLen = length(flowPx);
    if (speedLen < 0.25f || params.blurAmount <= 1e-4f) {
        outputTex.write(inputTex.sample(linearSampler, uv), gid);
        return;
    }

    int sampleCount = clamp(params.samples, 3, 24);
    float4 centerColor = float4(inputTex.sample(linearSampler, uv));
    float4 acc = centerColor;
    float weightSum = 1.0f;

    for (int i = 0; i < sampleCount; ++i) {
        float t = (float(i) / float(sampleCount - 1)) - 0.5f;
        float2 sampleUV = clamp(uv + velUV * t, 0.0f, 1.0f);
        float2 sampleFlow = float2(motionTex.sample(linearSampler, sampleUV).rg);
        // 邊緣速度相似度權重，避免移動背景拖曳靜止前景產生滲漏鬼影
        float diff = length(sampleFlow - flowPx);
        float weight = exp(-diff * 0.15f);
        acc += float4(inputTex.sample(linearSampler, sampleUV)) * weight;
        weightSum += weight;
    }

    outputTex.write(half4(acc / max(weightSum, 1e-4f)), gid);
}
