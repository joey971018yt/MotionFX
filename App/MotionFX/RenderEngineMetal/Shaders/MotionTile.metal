#include <metal_stdlib>
#include "CommonTypes.metal"
using namespace metal;

struct MotionTileParams {
    float2 tileCenter;   // 正規化中心 (預設 0.5, 0.5)
    float2 tileScale;    // tileWidth/100, tileHeight/100
    float2 outputScale;  // outputWidth/100, outputHeight/100
    float phaseOffset;   // 水平相位偏移（由角度正規化）
    int mirrorEdges;     // 0 = repeat, 1 = mirror
};

/// 動態拼貼 Compute Shader（短影音推拉／甩鏡防黑邊必備）
kernel void motion_tile_kernel(
    texture2d<half, access::sample> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant MotionTileParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = outputTex.get_width();
    uint height = outputTex.get_height();
    if (gid.x >= width || gid.y >= height) {
        return;
    }

    constexpr sampler linearSampler(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5f) / float2(width, height);
    float2 centered = (uv - 0.5f) * max(params.outputScale, float2(0.1f));
    float2 tiled = (centered / max(params.tileScale, float2(0.1f))) + params.tileCenter;

    // 對奇數列施加相位平移
    float row = floor(tiled.y);
    if (abs(fmod(row, 2.0f)) > 0.5f) {
        tiled.x += params.phaseOffset;
    }

    int wrapMode = (params.mirrorEdges != 0) ? 1 : 2;
    half4 color = sampleWithWrap(inputTex, linearSampler, tiled, wrapMode);
    outputTex.write(color, gid);
}
