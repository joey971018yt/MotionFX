#include <metal_stdlib>
using namespace metal;

struct FSR1EASUParams {
    uint2 inputSize;
    uint2 outputSize;
};

struct FSR1RCASParams {
    // 對應使用者 UI sharpness ∈ [0.0, 1.0]
    float sharpness;
};

static inline float fsrLuma(float3 rgb) {
    return rgb.b * 0.5f + (rgb.r * 0.5f + rgb.g);
}

static inline void fsrEasuTap(
    thread float3 &accColor,
    thread float &accWeight,
    float2 offset,
    float2 dir,
    float2 len,
    float lob,
    float clp,
    float3 color
) {
    float2 v = float2(
        dot(offset, dir),
        dot(offset, float2(-dir.y, dir.x))
    );
    v *= len;
    float d2 = min(dot(v, v), clp);
    float wB = 0.4f * d2 - 1.0f;
    float wA = lob * d2 - 1.0f;
    wB *= wB;
    wA *= wA;
    wB = (25.0f / 16.0f) * wB - (9.0f / 16.0f);
    float w = wB * wA;
    accColor += color * w;
    accWeight += w;
}

static inline void fsrEasuSet(
    thread float2 &dir,
    thread float &len,
    float2 pp,
    float w,
    float lA,
    float lB,
    float lC,
    float lD,
    float lE
) {
    float dc = lD - lC;
    float cb = lC - lB;
    float lenX = max(abs(dc), abs(cb));
    lenX = lenX > 1e-6f ? (1.0f / lenX) : 0.0f;
    float dirX = lD - lB;
    dir.x += dirX * w;
    lenX = clamp(abs(dirX) * lenX, 0.0f, 1.0f);
    lenX *= lenX;
    len += lenX * w;

    float ec = lE - lC;
    float ca = lC - lA;
    float lenY = max(abs(ec), abs(ca));
    lenY = lenY > 1e-6f ? (1.0f / lenY) : 0.0f;
    float dirY = lE - lA;
    dir.y += dirY * w;
    lenY = clamp(abs(dirY) * lenY, 0.0f, 1.0f);
    lenY *= lenY;
    len += lenY * w;
}

static inline float3 loadClamped(texture2d<half, access::read> tex, int2 coord, int2 maxCoord) {
    int2 c = clamp(coord, int2(0), maxCoord);
    return float3(tex.read(uint2(c)).rgb);
}

/// AMD FSR 1.0 Pass 1: EASU（12-tap 邊緣自適應空間放大）
kernel void fsr1_easu_kernel(
    texture2d<half, access::read> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant FSR1EASUParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= params.outputSize.x || gid.y >= params.outputSize.y) {
        return;
    }

    float2 inputSizeF = float2(params.inputSize);
    float2 outputSizeF = float2(params.outputSize);
    float2 pp = (float2(gid) + 0.5f) * (inputSizeF / outputSizeF) - 0.5f;
    float2 fp = floor(pp);
    pp -= fp;

    int2 base = int2(fp);
    int2 maxCoord = int2(params.inputSize) - int2(1);

    // 12-tap 十字鄰域讀取
    float3 b = loadClamped(inputTex, base + int2( 0, -1), maxCoord);
    float3 c = loadClamped(inputTex, base + int2( 1, -1), maxCoord);
    float3 e = loadClamped(inputTex, base + int2(-1,  0), maxCoord);
    float3 f = loadClamped(inputTex, base + int2( 0,  0), maxCoord);
    float3 g = loadClamped(inputTex, base + int2( 1,  0), maxCoord);
    float3 h = loadClamped(inputTex, base + int2( 2,  0), maxCoord);
    float3 i = loadClamped(inputTex, base + int2(-1,  1), maxCoord);
    float3 j = loadClamped(inputTex, base + int2( 0,  1), maxCoord);
    float3 k = loadClamped(inputTex, base + int2( 1,  1), maxCoord);
    float3 l = loadClamped(inputTex, base + int2( 2,  1), maxCoord);
    float3 n = loadClamped(inputTex, base + int2( 0,  2), maxCoord);
    float3 o = loadClamped(inputTex, base + int2( 1,  2), maxCoord);

    float bL = fsrLuma(b), cL = fsrLuma(c);
    float eL = fsrLuma(e), fL = fsrLuma(f), gL = fsrLuma(g), hL = fsrLuma(h);
    float iL = fsrLuma(i), jL = fsrLuma(j), kL = fsrLuma(k), lL = fsrLuma(l);
    float nL = fsrLuma(n), oL = fsrLuma(o);

    float2 dir = float2(0.0f);
    float len = 0.0f;
    float w0 = (1.0f - pp.x) * (1.0f - pp.y);
    float w1 = pp.x * (1.0f - pp.y);
    float w2 = (1.0f - pp.x) * pp.y;
    float w3 = pp.x * pp.y;

    fsrEasuSet(dir, len, pp, w0, bL, eL, fL, gL, jL);
    fsrEasuSet(dir, len, pp, w1, cL, fL, gL, hL, kL);
    fsrEasuSet(dir, len, pp, w2, fL, iL, jL, kL, nL);
    fsrEasuSet(dir, len, pp, w3, gL, jL, kL, lL, oL);

    float dirLenSq = dot(dir, dir);
    if (dirLenSq < 1e-6f) {
        dir = float2(1.0f, 0.0f);
    } else {
        dir *= rsqrt(dirLenSq);
    }

    len = len * 0.5f;
    len *= len;
    float stretch = (dir.x * dir.x + dir.y * dir.y) / max(max(abs(dir.x), abs(dir.y)), 1e-4f);
    float2 len2 = float2(
        1.0f + (stretch - 1.0f) * len,
        1.0f - 0.5f * len
    );
    float lob = 0.5f + ((0.25f - 0.04f) - 0.5f) * len;
    float clp = 1.0f / max(lob, 1e-5f);

    float3 accColor = float3(0.0f);
    float accWeight = 0.0f;
    fsrEasuTap(accColor, accWeight, float2( 0.0f, -1.0f) - pp, dir, len2, lob, clp, b);
    fsrEasuTap(accColor, accWeight, float2( 1.0f, -1.0f) - pp, dir, len2, lob, clp, c);
    fsrEasuTap(accColor, accWeight, float2(-1.0f,  0.0f) - pp, dir, len2, lob, clp, e);
    fsrEasuTap(accColor, accWeight, float2( 0.0f,  0.0f) - pp, dir, len2, lob, clp, f);
    fsrEasuTap(accColor, accWeight, float2( 1.0f,  0.0f) - pp, dir, len2, lob, clp, g);
    fsrEasuTap(accColor, accWeight, float2( 2.0f,  0.0f) - pp, dir, len2, lob, clp, h);
    fsrEasuTap(accColor, accWeight, float2(-1.0f,  1.0f) - pp, dir, len2, lob, clp, i);
    fsrEasuTap(accColor, accWeight, float2( 0.0f,  1.0f) - pp, dir, len2, lob, clp, j);
    fsrEasuTap(accColor, accWeight, float2( 1.0f,  1.0f) - pp, dir, len2, lob, clp, k);
    fsrEasuTap(accColor, accWeight, float2( 2.0f,  1.0f) - pp, dir, len2, lob, clp, l);
    fsrEasuTap(accColor, accWeight, float2( 0.0f,  2.0f) - pp, dir, len2, lob, clp, n);
    fsrEasuTap(accColor, accWeight, float2( 1.0f,  2.0f) - pp, dir, len2, lob, clp, o);

    // Deringing 夾限至中心 2x2 鄰域 min/max
    float3 min4 = min(min(f, g), min(j, k));
    float3 max4 = max(max(f, g), max(j, k));
    float3 result = clamp(accColor / max(accWeight, 1e-5f), min4, max4);

    half alpha = inputTex.read(uint2(clamp(base, int2(0), maxCoord))).a;
    outputTex.write(half4(half3(result), alpha), gid);
}

/// AMD FSR 1.0 Pass 2: RCAS（5-tap 對比自適應銳化，可單獨當銳化器使用）
kernel void fsr1_rcas_kernel(
    texture2d<half, access::read> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant FSR1RCASParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = outputTex.get_width();
    uint height = outputTex.get_height();
    if (gid.x >= width || gid.y >= height) {
        return;
    }

    int2 pos = int2(gid);
    int2 maxCoord = int2(int(width) - 1, int(height) - 1);

    float3 b = loadClamped(inputTex, pos + int2( 0, -1), maxCoord);
    float3 d = loadClamped(inputTex, pos + int2(-1,  0), maxCoord);
    half4 eFull = inputTex.read(gid);
    float3 e = float3(eFull.rgb);
    float3 f = loadClamped(inputTex, pos + int2( 1,  0), maxCoord);
    float3 h = loadClamped(inputTex, pos + int2( 0,  1), maxCoord);

    float bL = fsrLuma(b), dL = fsrLuma(d), eL = fsrLuma(e), fL = fsrLuma(f), hL = fsrLuma(h);
    float nz = 0.25f * (bL + dL + fL + hL) - eL;
    float maxL = max(max(bL, dL), max(eL, max(fL, hL)));
    float minL = min(min(bL, dL), min(eL, min(fL, hL)));
    nz = clamp(abs(nz) / max(maxL - minL, 1e-5f), 0.0f, 1.0f);
    nz = -0.5f * nz + 1.0f;

    float3 mn4 = min(min(b, d), min(f, h));
    float3 mx4 = max(max(b, d), max(f, h));

    float3 hitMin = min(mn4, e) / max(4.0f * mx4, 1e-5f);
    float3 hitMax = (1.0f - max(mx4, e)) / max(4.0f * mn4 - 4.0f, -1e-5f);
    float3 lobeRGB = max(-hitMin, hitMax);
    float lobe = max(-0.1875f, min(max(lobeRGB.r, max(lobeRGB.g, lobeRGB.b)), 0.0f));

    // 將 UI sharpness (0~1) 轉為 AMD stops 衰減係數
    float stops = (1.0f - clamp(params.sharpness, 0.0f, 1.0f)) * 2.0f;
    float scale = exp2(-stops);
    lobe *= scale * nz;

    float3 result = (lobe * (b + d + f + h) + e) / max(4.0f * lobe + 1.0f, 1e-5f);
    outputTex.write(half4(half3(max(result, 0.0f)), eFull.a), gid);
}
