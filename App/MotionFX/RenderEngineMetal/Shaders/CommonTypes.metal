#ifndef MOTIONFX_COMMON_TYPES_METAL
#define MOTIONFX_COMMON_TYPES_METAL

#include <metal_stdlib>
using namespace metal;

// 內部工作空間統一為 FP16 Linear Extended sRGB (rgba16Float, Premultiplied Alpha)

inline float3 srgbToLinear(float3 c) {
    float3 lo = c / 12.92f;
    float3 hi = pow(max((c + 0.055f) / 1.055f, 0.0f), 2.4f);
    return select(hi, lo, c <= 0.04045f);
}

inline float3 linearToSrgb(float3 c) {
    float3 clamped = max(c, 0.0f);
    float3 lo = clamped * 12.92f;
    float3 hi = 1.055f * pow(clamped, 1.0f / 2.4f) - 0.055f;
    return select(hi, lo, clamped <= 0.0031308f);
}

inline float luminance(float3 c) {
    return dot(c, float3(0.2126f, 0.7152f, 0.0722f));
}

// 邊緣包覆模式：0 = clamp, 1 = reflect (mirror), 2 = tile (repeat), 3 = black (transparent)
inline float2 applyWrapMode(float2 uv, int wrapMode, thread bool &outOfBounds) {
    outOfBounds = false;
    if (wrapMode == 1) {
        float2 m = fmod(abs(uv), 2.0f);
        return select(2.0f - m, m, m <= 1.0f);
    } else if (wrapMode == 2) {
        return fract(uv);
    } else if (wrapMode == 3) {
        if (uv.x < 0.0f || uv.x > 1.0f || uv.y < 0.0f || uv.y > 1.0f) {
            outOfBounds = true;
        }
        return clamp(uv, 0.0f, 1.0f);
    }
    return clamp(uv, 0.0f, 1.0f);
}

inline half4 sampleWithWrap(
    texture2d<half, access::sample> tex,
    sampler samp,
    float2 uv,
    int wrapMode
) {
    bool oob = false;
    float2 wrapped = applyWrapMode(uv, wrapMode, oob);
    if (oob) {
        return half4(0.0h);
    }
    return tex.sample(samp, wrapped);
}

// 確定性 3D Hash 與 Smooth Value Noise / FBM（供湍流置換與震動雜訊使用）
inline float hash31(float3 p) {
    p = fract(p * 0.1031f);
    p += dot(p, p.yzx + 33.33f);
    return fract((p.x + p.y) * p.z);
}

inline float valueNoise3D(float3 x) {
    float3 i = floor(x);
    float3 f = fract(x);
    f = f * f * (3.0f - 2.0f * f);

    float n000 = hash31(i + float3(0.0f, 0.0f, 0.0f));
    float n100 = hash31(i + float3(1.0f, 0.0f, 0.0f));
    float n010 = hash31(i + float3(0.0f, 1.0f, 0.0f));
    float n110 = hash31(i + float3(1.0f, 1.0f, 0.0f));
    float n001 = hash31(i + float3(0.0f, 0.0f, 1.0f));
    float n101 = hash31(i + float3(1.0f, 0.0f, 1.0f));
    float n011 = hash31(i + float3(0.0f, 1.0f, 1.0f));
    float n111 = hash31(i + float3(1.0f, 1.0f, 1.0f));

    float nx00 = mix(n000, n100, f.x);
    float nx10 = mix(n010, n110, f.x);
    float nx01 = mix(n001, n101, f.x);
    float nx11 = mix(n011, n111, f.x);

    float nxy0 = mix(nx00, nx10, f.y);
    float nxy1 = mix(nx01, nx11, f.y);

    return mix(nxy0, nxy1, f.z) * 2.0f - 1.0f;
}

inline float fbm3D(float3 p, float complexity) {
    float value = 0.0f;
    float amp = 0.5f;
    float freq = 1.0f;
    int fullOctaves = clamp(int(floor(complexity)), 1, 8);
    float fracOctave = clamp(complexity - float(fullOctaves), 0.0f, 1.0f);

    for (int i = 0; i < fullOctaves; ++i) {
        value += amp * valueNoise3D(p * freq);
        freq *= 2.03f;
        amp *= 0.5f;
    }
    if (fracOctave > 0.001f && fullOctaves < 8) {
        value += (amp * fracOctave) * valueNoise3D(p * freq);
    }
    return value;
}

#endif
