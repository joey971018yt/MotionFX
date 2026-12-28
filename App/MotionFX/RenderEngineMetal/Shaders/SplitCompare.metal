#include <metal_stdlib>
using namespace metal;

struct SplitCompareParams {
    float splitPosition; // 0.0 ~ 1.0
    float lineWidthPx;   // 預設 2.0
};

/// 畫布即時 Before / After 分割對比著色器（僅預覽模式啟用）
kernel void split_compare_kernel(
    texture2d<half, access::read> leftTex [[texture(0)]],
    texture2d<half, access::read> rightTex [[texture(1)]],
    texture2d<half, access::write> outputTex [[texture(2)]],
    constant SplitCompareParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = outputTex.get_width();
    uint height = outputTex.get_height();
    if (gid.x >= width || gid.y >= height) {
        return;
    }

    float splitX = clamp(params.splitPosition, 0.0f, 1.0f) * float(width);
    float dist = abs(float(gid.x) + 0.5f - splitX);
    if (dist <= max(params.lineWidthPx, 1.0f) * 0.5f) {
        outputTex.write(half4(1.0h, 1.0h, 1.0h, 1.0h), gid);
        return;
    }

    half4 color = (float(gid.x) < splitX) ? leftTex.read(gid) : rightTex.read(gid);
    outputTex.write(color, gid);
}
