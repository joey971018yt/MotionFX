#include <metal_stdlib>
#include "CommonTypes.metal"
using namespace metal;

struct MotionCurveBlurParams {
    // 當前幀與前一幀反向取樣狀態
    float2 shiftStart;
    float2 shiftEnd;
    float2 centerUV;
    float rotateRadStart;
    float rotateRadEnd;
    float zDistStart;
    float zDistEnd;
    float blurLength;
    int samples;
    int wrapMode; // 0 = clamp, 1 = reflect, 2 = tile, 3 = black
    float aspect; // width / height
};

/// 動態曲線模糊變形（等效 S_BlurMoCurves）：單 Pass 整合 Z-Dist / Shift / Rotate / Center 與快門多採樣模糊
kernel void motion_curve_blur_kernel(
    texture2d<half, access::sample> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant MotionCurveBlurParams &params [[buffer(0)]],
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
    float safeAspect = max(params.aspect, 1e-4f);

    int sampleCount = clamp(params.samples, 1, 32);
    float2 dShift = (params.shiftEnd - params.shiftStart) * params.blurLength;
    float dRot = (params.rotateRadEnd - params.rotateRadStart) * params.blurLength;
    float dZ = (params.zDistEnd - params.zDistStart) * params.blurLength;

    float4 acc = float4(0.0f);
    for (int i = 0; i < sampleCount; ++i) {
        float t = (sampleCount == 1) ? 0.5f : (float(i) / float(sampleCount - 1));
        float centeredT = t - 0.5f;

        float z = max(params.zDistEnd + dZ * centeredT, 0.05f);
        float rot = params.rotateRadEnd + dRot * centeredT;
        float2 shift = params.shiftEnd + dShift * centeredT;

        float2 p = centered - shift;
        p.x *= safeAspect;
        float c = cos(-rot), s = sin(-rot);
        p = float2(c * p.x - s * p.y, s * p.x + c * p.y);
        p *= z;
        p.x /= safeAspect;

        float2 sampleUV = p + params.centerUV;
        acc += float4(sampleWithWrap(inputTex, linearSampler, sampleUV, params.wrapMode));
    }

    outputTex.write(half4(acc / float(sampleCount)), gid);
}
