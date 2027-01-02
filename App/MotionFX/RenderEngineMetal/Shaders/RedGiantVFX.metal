#include <metal_stdlib>
#include "CommonTypes.metal"
using namespace metal;

// Red Giant VFX Suite 原生等效 Metal Kernels（內部統一為 FP16 線性預乘 RGBA）
// 所有 struct 與 helper 使用 RGVFX / rgvfx_ 前綴，並於每個 kernel 內宣告 sampler 以相容多檔串接編譯。

struct RGVFXGlowPrefilter {
    float threshold;
    float softness;
    float vibrance;
    int alphaGlow;
};

struct RGVFXGlowComposite {
    float4 innerTint;
    float4 outerTint;
    float amount;
    float originalMix;
    float ditherSeed;
    int blendMode; // 0 = add, 1 = screen
};

struct RGVFXChromaticDisp {
    float2 center;
    float displacement;
    float spread;
    float softness;
    float angle;
    float blend;
    int mapSource; // 0 = luminance, 1 = radial, 2 = edges
    int samples;
    int edge;
};

struct RGVFXLensFlare {
    float4 tint;
    float4 streakTint;
    float2 source;
    float brightness;
    float scale;
    float streak;
    float ghosts;
    float halo;
    float angle;
    float blend;
    int blades; // 6, 8, or 0 (circle)
};

struct RGVFXReflection {
    float4 tint;
    float floorY;
    float gap;
    float opacity;
    float falloff;
    float blur;
    float ripple;
    float rippleFreq;
    float time;
    float blend;
    int _pad0;
    int _pad1;
    int _pad2;
};

struct RGVFXShadow {
    float4 color;
    float angle;
    float distance;
    float softness;
    float skew;
    float scaleY;
    float opacity;
    int shadowOnly;
    int _pad;
};

struct RGVFXHeat {
    float intensity;
    float scale;
    float speed;
    float angle;
    float heatBlur;
    float shimmer;
    float seed;
    float time;
    float blend;
    int edge;
};

inline float3 rgvfx_straightRGB(float4 c) {
    return c.a > 1e-5f ? c.rgb / c.a : float3(0.0f);
}

inline float3 rgvfx_applyVibrance(float3 rgb, float vibrance) {
    float luma = luminance(rgb);
    float peak = max(rgb.r, max(rgb.g, rgb.b));
    float low = min(rgb.r, min(rgb.g, rgb.b));
    float sat = peak > 1e-4f ? (peak - low) / peak : 0.0f;
    float gain = 1.0f + vibrance * (1.0f - sat) * 1.25f;
    return max(mix(float3(luma), rgb, gain), 0.0f);
}

inline float3 rgvfx_spectrumWeight(float t) {
    float r = smoothstep(0.65f, 0.15f, abs(t - 0.12f));
    float g = smoothstep(0.55f, 0.05f, abs(t - 0.50f));
    float b = smoothstep(0.65f, 0.15f, abs(t - 0.88f));
    return float3(r, g, b);
}

// 1. Optical Glow Prefilter: soft-knee 亮部萃取 + vibrance 增強（支援從透明度發光）
kernel void optical_glow_prefilter_kernel(
    texture2d<half, access::sample> inputTex [[texture(0)]],
    texture2d<half, access::write> outputTex [[texture(1)]],
    constant RGVFXGlowPrefilter &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = outputTex.get_width();
    uint height = outputTex.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    constexpr sampler samp(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5f) / float2(width, height);
    float4 c = float4(inputTex.sample(samp, uv));

    float3 rgb = max(c.rgb, 0.0f);
    float energy = p.alphaGlow ? max(c.a, max(rgb.r, max(rgb.g, rgb.b)))
                               : max(rgb.r, max(rgb.g, rgb.b));
    float knee = max(p.softness, 0.001f);
    float soft = clamp(energy - p.threshold + knee, 0.0f, 2.0f * knee);
    soft = (soft * soft) / (4.0f * knee);
    float contrib = max(soft, energy - p.threshold) / max(energy, 1e-4f);
    float3 glow = rgb * max(contrib, 0.0f);
    if (p.alphaGlow && max(glow.r, max(glow.g, glow.b)) < 1e-4f && c.a > 1e-4f) {
        glow = float3(c.a * max(contrib, 0.0f));
    }
    glow = rgvfx_applyVibrance(glow, p.vibrance);
    outputTex.write(half4(half3(glow), half(saturate(max(contrib, 0.0f) * c.a))), gid);
}

// 2. Optical Glow Composite: 反平方核心 + 大氣寬層光暈雙染色混合
kernel void optical_glow_composite_kernel(
    texture2d<half, access::read> originalTex [[texture(0)]],
    texture2d<half, access::sample> coreTex [[texture(1)]],
    texture2d<half, access::sample> wideTex [[texture(2)]],
    texture2d<half, access::write> outputTex [[texture(3)]],
    constant RGVFXGlowComposite &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = outputTex.get_width();
    uint height = outputTex.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    constexpr sampler samp(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5f) / float2(width, height);
    float4 orig = float4(originalTex.read(gid));
    float3 core = max(float3(coreTex.sample(samp, uv).rgb), 0.0f);
    float3 wide = max(float3(wideTex.sample(samp, uv).rgb), 0.0f);

    float3 glow = (core * p.innerTint.rgb * 0.72f + wide * p.outerTint.rgb * 0.58f) * p.amount;
    float dither = (hash31(float3(float2(gid), p.ditherSeed)) - 0.5f) * (1.0f / 512.0f);
    float3 base = max(orig.rgb * clamp(p.originalMix, 0.0f, 1.0f), 0.0f);

    float3 combined;
    if (p.blendMode == 1) {
        // HDR 安全 Screen：僅對 [0, 1] 範圍做 screen 柔合，超出 1.0 的亮部保留能量
        float3 baseLo = clamp(base, 0.0f, 1.0f);
        float3 glowLo = clamp(glow, 0.0f, 1.0f);
        float3 screened = 1.0f - (1.0f - baseLo) * (1.0f - glowLo);
        combined = screened + max(base - 1.0f, 0.0f) + max(glow - 1.0f, 0.0f);
    } else {
        combined = base + glow;
    }
    combined = max(combined + dither, 0.0f);

    float glowAlpha = saturate(max(glow.r, max(glow.g, glow.b)));
    float outAlpha = saturate(max(orig.a, glowAlpha * 0.85f));
    outputTex.write(half4(half3(combined), half(outAlpha)), gid);
}

// 3. Chromatic Displacement: 依亮度梯度／放射／邊緣進行連續光譜位移取樣
kernel void chromatic_displacement_kernel(
    texture2d<half, access::sample> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant RGVFXChromaticDisp &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = dst.get_width();
    uint height = dst.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    constexpr sampler samp(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 size = float2(width, height);
    float2 uv = (float2(gid) + 0.5f) / size;
    float2 deltaUV = 0.0f;

    if (p.mapSource == 1) {
        float2 d = uv - p.center;
        float dist = length(d);
        float2 dir = dist > 1e-4f ? d / dist : float2(1.0f, 0.0f);
        deltaUV = dir * dist * (p.displacement / size);
    } else {
        float stepPx = max(p.softness, 1.0f);
        float2 eps = stepPx / size;
        float lL = luminance(rgvfx_straightRGB(float4(src.sample(samp, uv - float2(eps.x, 0.0f)))));
        float lR = luminance(rgvfx_straightRGB(float4(src.sample(samp, uv + float2(eps.x, 0.0f)))));
        float lD = luminance(rgvfx_straightRGB(float4(src.sample(samp, uv - float2(0.0f, eps.y)))));
        float lU = luminance(rgvfx_straightRGB(float4(src.sample(samp, uv + float2(0.0f, eps.y)))));
        float2 grad = float2(lR - lL, lU - lD);
        if (p.mapSource == 2) {
            float mag = length(grad);
            deltaUV = (mag > 1e-4f ? grad : float2(0.0f)) * 2.4f * (p.displacement / size);
        } else {
            float lC = luminance(rgvfx_straightRGB(float4(src.sample(samp, uv))));
            float2 dir = float2(cos(p.angle), sin(p.angle));
            deltaUV = (grad * 1.35f + dir * (lC - 0.5f)) * (p.displacement / size);
        }
    }

    float ca = cos(p.angle);
    float sa = sin(p.angle);
    if (p.mapSource == 1) {
        deltaUV = float2(deltaUV.x * ca - deltaUV.y * sa, deltaUV.x * sa + deltaUV.y * ca);
    }

    float4 orig = float4(src.sample(samp, uv));
    int count = clamp(p.samples, 4, 20);
    if (p.spread <= 0.001f || length(deltaUV * size) <= 0.01f) {
        float4 single = float4(sampleWithWrap(src, samp, uv + deltaUV, p.edge));
        dst.write(half4(mix(orig, single, p.blend)), gid);
        return;
    }

    float3 accumRGB = float3(0.0f);
    float3 weightSum = float3(0.0f);
    float accumA = 0.0f;
    for (int i = 0; i < count; ++i) {
        float t = float(i) / float(max(count - 1, 1));
        float offsetScale = mix(1.0f - p.spread, 1.0f + p.spread, t);
        float4 tap = float4(sampleWithWrap(src, samp, uv + deltaUV * offsetScale, p.edge));
        float3 w = rgvfx_spectrumWeight(t);
        accumRGB += tap.rgb * w;
        weightSum += w;
        accumA += tap.a;
    }
    float3 dispersed = accumRGB / max(weightSum, float3(1e-4f));
    float outA = accumA / float(count);
    float4 result = float4(dispersed, outA);
    dst.write(half4(mix(orig, result, p.blend)), gid);
}

// 4. Real Lens Flares: 核心、光圈葉片星芒、變形水平拉絲、光斑群與彩虹光環
kernel void real_lens_flare_kernel(
    texture2d<half, access::read> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant RGVFXLensFlare &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = dst.get_width();
    uint height = dst.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    float2 size = float2(width, height);
    float aspect = size.x / max(size.y, 1.0f);
    float2 uv = (float2(gid) + 0.5f) / size;
    float2 pos = (uv - 0.5f) * float2(aspect, 1.0f);
    float2 light = (p.source - 0.5f) * float2(aspect, 1.0f);
    float s = max(p.scale, 0.05f);
    float2 d = (pos - light) / s;
    float dist = length(d);

    float3 flare = float3(0.0f);

    // 亮核心與柔光暈
    float core = exp(-dist * 26.0f) * 1.9f + exp(-dist * 6.5f) * 0.45f;
    flare += core * p.tint.rgb;

    // 光圈葉片星芒
    if (p.blades > 0) {
        float theta = atan2(d.y, d.x) + p.angle;
        float spike = pow(max(abs(cos(theta * float(p.blades) * 0.5f)), 0.0f), 14.0f);
        float star = spike * exp(-dist * 4.5f) * 0.85f;
        flare += star * p.tint.rgb;
    }

    // 變形鏡頭水平拉絲
    float ca = cos(p.angle);
    float sa = sin(p.angle);
    float2 rd = float2(d.x * ca - d.y * sa, d.x * sa + d.y * ca);
    float streakLine = exp(-abs(rd.y) * 58.0f) * exp(-abs(rd.x) * 2.1f);
    float streakSoft = exp(-abs(rd.y) * 14.0f) * exp(-abs(rd.x) * 3.4f) * 0.28f;
    flare += (streakLine + streakSoft) * p.streak * p.streakTint.rgb;

    // 沿光軸的 6 組光圈光斑
    float2 axis = -light;
    const float ghostPos[6] = { -0.45f, 0.35f, 0.72f, 1.15f, 1.55f, 1.92f };
    const float ghostRad[6] = { 0.07f, 0.05f, 0.13f, 0.06f, 0.18f, 0.09f };
    const float ghostAmp[6] = { 0.18f, 0.24f, 0.16f, 0.22f, 0.14f, 0.20f };
    float3 ghostSum = float3(0.0f);
    for (int i = 0; i < 6; ++i) {
        float2 gc = light + axis * ghostPos[i];
        float r = ghostRad[i] * s;
        float2 gd = pos - gc;
        float gdist = length(gd) / max(r, 1e-4f);
        float disc = smoothstep(1.0f, 0.65f, gdist) * 0.7f + smoothstep(0.95f, 0.85f, abs(gdist - 0.82f)) * 0.3f;
        float edge = 1.0f;
        if (p.blades > 0) {
            float gt = atan2(gd.y, gd.x) + p.angle;
            float poly = cos(3.14159265f / float(p.blades)) / max(cos(fmod(abs(gt), 6.2831853f / float(p.blades)) - 3.14159265f / float(p.blades)), 0.2f);
            edge = smoothstep(poly * 1.02f, poly * 0.72f, gdist);
        }
        float3 gTint = rgvfx_spectrumWeight(float(i) / 5.0f) * 0.65f + float3(0.35f);
        ghostSum += disc * edge * ghostAmp[i] * gTint;
    }
    flare += ghostSum * p.ghosts * mix(float3(1.0f), p.tint.rgb, 0.45f);

    // 彩虹色散光環
    float haloRadius = 0.42f * s;
    float haloR = exp(-pow((length(pos - light) - haloRadius * 0.96f) / max(0.045f * s, 0.005f), 2.0f));
    float haloG = exp(-pow((length(pos - light) - haloRadius * 1.00f) / max(0.045f * s, 0.005f), 2.0f));
    float haloB = exp(-pow((length(pos - light) - haloRadius * 1.04f) / max(0.045f * s, 0.005f), 2.0f));
    flare += float3(haloR, haloG, haloB) * p.halo * 0.28f;

    float4 orig = float4(src.read(gid));
    float3 added = max(flare * p.brightness * p.blend, 0.0f);
    float flareAlpha = saturate(max(added.r, max(added.g, added.b)));
    dst.write(half4(half3(orig.rgb + added), half(saturate(max(orig.a, flareAlpha * 0.8f)))), gid);
}

// 5. Planar Reflection: 地板／鏡面／水面波紋倒影
kernel void planar_reflection_kernel(
    texture2d<half, access::sample> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant RGVFXReflection &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = dst.get_width();
    uint height = dst.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    constexpr sampler samp(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 size = float2(width, height);
    float2 uv = (float2(gid) + 0.5f) / size;
    float4 orig = float4(src.sample(samp, uv));

    float distBelow = uv.y - p.floorY;
    if (distBelow <= 0.0f) {
        dst.write(half4(orig), gid);
        return;
    }

    float fade = 1.0f - smoothstep(0.0f, max(p.falloff, 0.01f), distBelow);
    float gapUV = p.gap / max(size.y, 1.0f);
    float refY = p.floorY - (distBelow + gapUV);

    float wave = 0.0f;
    if (p.ripple > 0.001f) {
        wave = sin(uv.y * p.rippleFreq * 6.2831853f + p.time * 3.2f) * (p.ripple / max(size.x, 1.0f)) * (0.35f + distBelow * 1.8f);
        wave += valueNoise3D(float3(uv.x * p.rippleFreq, distBelow * p.rippleFreq * 1.5f - p.time * 1.2f, 2.3f))
                * (p.ripple * 0.45f / max(size.x, 1.0f));
    }

    float2 refUV = float2(uv.x + wave, refY);
    if (refUV.y < 0.0f || refUV.y > 1.0f || refUV.x < 0.0f || refUV.x > 1.0f) {
        dst.write(half4(orig), gid);
        return;
    }

    float blurPx = p.blur * clamp(distBelow / max(p.falloff, 0.05f), 0.15f, 1.5f);
    float2 bStep = blurPx / size;
    float4 refCol = float4(0.0f);
    if (blurPx > 0.1f) {
        for (int iy = -1; iy <= 1; ++iy) {
            for (int ix = -1; ix <= 1; ++ix) {
                float2 sUV = clamp(refUV + float2(float(ix), float(iy)) * bStep, 0.0f, 1.0f);
                refCol += float4(src.sample(samp, sUV));
            }
        }
        refCol /= 9.0f;
    } else {
        refCol = float4(src.sample(samp, refUV));
    }

    float refStrength = clamp(p.opacity * fade * p.blend, 0.0f, 1.0f);
    float4 tintedRef = float4(refCol.rgb * p.tint.rgb * refStrength, refCol.a * refStrength);

    // 透明圖層（文字／去背物件）：倒影位於前景下方；不透明影片：鏡面反射混合地板區域
    float3 outRGB;
    float outA;
    if (orig.a < 0.999f) {
        outRGB = orig.rgb + tintedRef.rgb * (1.0f - orig.a);
        outA = orig.a + tintedRef.a * (1.0f - orig.a);
    } else {
        outRGB = mix(orig.rgb, refCol.rgb * p.tint.rgb, refStrength);
        outA = 1.0f;
    }
    dst.write(half4(half3(max(outRGB, 0.0f)), half(saturate(outA))), gid);
}

// 6. Perspective Shadow: 透視傾斜／柔邊長投影
kernel void perspective_shadow_kernel(
    texture2d<half, access::sample> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant RGVFXShadow &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = dst.get_width();
    uint height = dst.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    constexpr sampler samp(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 size = float2(width, height);
    float2 uv = (float2(gid) + 0.5f) / size;
    float4 orig = float4(src.sample(samp, uv));

    float2 dir = float2(cos(p.angle), sin(p.angle));
    float2 offset = dir * (p.distance / size);
    float2 baseUV = uv - offset;

    // 以畫面中心為基準做縱向拉伸與傾斜
    float2 rel = baseUV - 0.5f;
    float sy = max(p.scaleY, 0.05f);
    rel.x -= rel.y * tan(p.skew);
    rel.y /= sy;
    float2 shadowUV = rel + 0.5f;

    float2 rad = p.softness / size;
    float alphaSum = 0.0f;
    const float2 offsets[12] = {
        float2( 1.0f,  0.0f), float2(-1.0f,  0.0f), float2( 0.0f,  1.0f), float2( 0.0f, -1.0f),
        float2( 0.707f,  0.707f), float2(-0.707f,  0.707f), float2( 0.707f, -0.707f), float2(-0.707f, -0.707f),
        float2( 0.5f,  0.0f), float2(-0.5f,  0.0f), float2( 0.0f,  0.5f), float2( 0.0f, -0.5f)
    };
    bool centerIn = shadowUV.x >= 0.0f && shadowUV.x <= 1.0f && shadowUV.y >= 0.0f && shadowUV.y <= 1.0f;
    alphaSum += centerIn ? float(src.sample(samp, shadowUV).a) * 2.0f : 0.0f;
    float totalW = 2.0f;
    if (p.softness > 0.1f) {
        for (int i = 0; i < 12; ++i) {
            float2 suv = shadowUV + offsets[i] * rad;
            bool inside = suv.x >= 0.0f && suv.x <= 1.0f && suv.y >= 0.0f && suv.y <= 1.0f;
            alphaSum += inside ? float(src.sample(samp, suv).a) : 0.0f;
            totalW += 1.0f;
        }
    }
    float shadowA = saturate((alphaSum / totalW) * p.opacity * p.color.a);
    float3 shadowPremul = p.color.rgb * shadowA;

    if (p.shadowOnly != 0) {
        dst.write(half4(half3(shadowPremul), half(shadowA)), gid);
        return;
    }

    float3 outRGB = orig.rgb + shadowPremul * (1.0f - orig.a);
    float outA = orig.a + shadowA * (1.0f - orig.a);
    dst.write(half4(half3(max(outRGB, 0.0f)), half(saturate(outA))), gid);
}

// 7. Heat Distortion: 升騰熱浪氣流扭曲與熱霧柔化
kernel void heat_distortion_kernel(
    texture2d<half, access::sample> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant RGVFXHeat &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = dst.get_width();
    uint height = dst.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    constexpr sampler samp(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 size = float2(width, height);
    float2 pos = float2(gid) + 0.5f;
    float2 uv = pos / size;
    float4 orig = float4(src.sample(samp, uv));

    float ca = cos(p.angle);
    float sa = sin(p.angle);
    float2 flow = float2(-sa, -ca); // 預設向上升騰
    float sc = max(p.scale, 1.0f);
    float2 noisePos = pos / sc - flow * (p.time * p.speed);

    float nx = fbm3D(float3(noisePos, p.seed * 0.17f + p.time * 0.35f), 3.0f);
    float ny = fbm3D(float3(noisePos + float2(17.3f, -9.1f), p.seed * 0.17f + p.time * 0.35f + 5.7f), 3.0f);
    float2 disp = float2(nx, ny) * (p.intensity / size);

    float2 sampleUV = uv + disp;
    float4 warped;
    if (p.heatBlur > 0.1f) {
        float2 bStep = (p.heatBlur * 0.5f) / size;
        float4 s0 = float4(sampleWithWrap(src, samp, sampleUV, p.edge));
        float4 s1 = float4(sampleWithWrap(src, samp, sampleUV + flow * bStep, p.edge));
        float4 s2 = float4(sampleWithWrap(src, samp, sampleUV - flow * bStep, p.edge));
        float4 s3 = float4(sampleWithWrap(src, samp, sampleUV + float2(-flow.y, flow.x) * bStep * 0.7f, p.edge));
        float4 s4 = float4(sampleWithWrap(src, samp, sampleUV - float2(-flow.y, flow.x) * bStep * 0.7f, p.edge));
        warped = (s0 * 2.0f + s1 + s2 + s3 + s4) / 6.0f;
    } else {
        warped = float4(sampleWithWrap(src, samp, sampleUV, p.edge));
    }

    float shimmerGain = 1.0f + (nx * 0.5f + ny * 0.5f) * p.shimmer * 0.18f;
    warped.rgb = max(warped.rgb * shimmerGain, 0.0f);
    dst.write(half4(mix(orig, warped, p.blend)), gid);
}
