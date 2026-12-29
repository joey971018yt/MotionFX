#include <metal_stdlib>
#include "CommonTypes.metal"
using namespace metal;

struct TurbulentDisplaceParams {
    float2 offsetPx;
    float2 resolution;
    int mode;            // 0 = turbulent, 1 = bulge, 2 = twist
    int edgeMode;        // 0 = clamp, 1 = reflect, 3 = transparent
    int cycleEvolution;  // 0 = off, 1 = circular loop
    float amountPx;
    float sizePx;
    float complexity;
    float evolutionRad;
    float aspectRatio;
    float randomSeed;
};

/// 湍流置換 Compute Shader（支援 Turbulent / Bulge / Twist、縱橫拉扯比、隨機種子與循環演化）
kernel void turbulent_displace_kernel(
    texture2d<half, access::sample> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant TurbulentDisplaceParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = outputTex.get_width();
    uint height = outputTex.get_height();
    if (gid.x >= width || gid.y >= height) {
        return;
    }

    constexpr sampler linearSampler(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5f) / float2(width, height);
    float safeSize = max(params.sizePx, 2.0f);
    float safeAspect = max(params.aspectRatio, 0.2f);
    float2 seedShift = float2(params.randomSeed * 13.37f, params.randomSeed * -7.91f);
    float2 p = (float2(gid) + params.offsetPx) / safeSize + seedShift;

    float evoX = params.evolutionRad;
    float evoY = 0.0f;
    if (params.cycleEvolution != 0) {
        evoX = cos(params.evolutionRad) * 2.0f;
        evoY = sin(params.evolutionRad) * 2.0f;
    }

    float nX = fbm3D(float3(p.x + evoY, p.y, evoX), params.complexity);
    float nY = fbm3D(float3(p.x + 17.3f, p.y - 9.1f + evoY, evoX + 31.7f), params.complexity);

    float2 displacement = float2(0.0f);
    if (params.mode == 0) {
        displacement = float2(nX, nY) * params.amountPx;
    } else if (params.mode == 1) {
        float2 centered = uv - 0.5f;
        float len = max(length(centered), 1e-4f);
        displacement = (centered / len) * (nX * params.amountPx);
    } else {
        float angle = nX * (params.amountPx * 0.02f);
        float s = sin(angle), c = cos(angle);
        float2 centered = uv - 0.5f;
        float2 rotated = float2(c * centered.x - s * centered.y, s * centered.x + c * centered.y);
        displacement = (rotated - centered) * params.resolution;
    }

    displacement.x *= safeAspect;
    displacement.y /= safeAspect;

    float2 displacedUV = uv + displacement / max(params.resolution, float2(1.0f));
    half4 color = sampleWithWrap(inputTex, linearSampler, displacedUV, params.edgeMode);
    outputTex.write(color, gid);
}
