#include <metal_stdlib>
#include "CommonTypes.metal"
using namespace metal;

// Red Giant Magic Bullet 電影調色原生等效 Metal Kernels（內部統一為 FP16 線性預乘 RGBA）
// 所有 struct 與 helper 使用 RGMB / rgmb_ 前綴，並於每個 kernel 內宣告 sampler 以相容多檔串接編譯。

struct RGMBMojo {
    float mojo;
    float skinProtect;
    float warmth;
    float tint;
    float punch;
    float fade;
    float bleach;
    float blend;
};

struct RGMBFilm {
    float strength;
    float contrast;
    float fade;
    float warmth;
    float grain;
    float grainSize;
    float vignette;
    float seed;
    float time;
    float blend;
    int stock; // 0=kodak2383, 1=fuji3510, 2=portra, 3=bleach, 4=bw_tri_x
};

struct RGMBSkin {
    float smooth;
    float radius;
    float detailPreserve;
    float skinHue;
    float skinRange;
    float evenness;
    float warmth;
    float blend;
    int showMask;
};

struct RGMBRenoiser {
    float amount;
    float size;
    float shadowGrain;
    float midtoneGrain;
    float highlightGrain;
    float colorAmount;
    float sharpen;
    float seed;
    float time;
    float blend;
};

struct RGMBColorista {
    float4 shadowColor;
    float4 midtoneColor;
    float4 highlightColor;
    float zoneStrength;
    float temperature;
    float tint;
    float pop;
    float saturation;
    float highlightRoll;
    float blend;
    int _pad;
};

struct RGMBMisfire {
    float scratches;
    float dust;
    float flicker;
    float gateWeave;
    float fading;
    float vignette;
    float frame;
    float seed;
    float blend;
};

inline float3 rgmb_straightRGB(float4 c) {
    return c.a > 1e-5f ? c.rgb / c.a : float3(0.0f);
}

inline half4 rgmb_graded(float4 src, float3 rgb, float blend) {
    return half4(float4(mix(src.rgb, max(rgb, 0.0f) * src.a, clamp(blend, 0.0f, 1.0f)), src.a));
}

inline float3 rgmb_rgbToHSV(float3 c) {
    float4 K = float4(0.0f, -1.0f / 3.0f, 2.0f / 3.0f, -1.0f);
    float4 p = mix(float4(c.bg, K.wz), float4(c.gb, K.xy), step(c.b, c.g));
    float4 q = mix(float4(p.xyw, c.r), float4(c.r, p.yzx), step(p.x, c.r));
    float d = q.x - min(q.w, q.y);
    float e = 1.0e-6f;
    return float3(abs(q.z + (q.w - q.y) / (6.0f * d + e)), d / (q.x + e), q.x);
}

inline float rgmb_skinMask(float3 linearRGB, float hueShiftNorm, float rangeWidth) {
    float3 srgb = linearToSrgb(clamp(linearRGB, 0.0f, 1.0f));
    float3 hsv = rgmb_rgbToHSV(srgb);
    float targetHue = fract(0.068f + hueShiftNorm); // ~24.5° 紅橘膚色中心
    float dh = abs(hsv.x - targetHue);
    dh = min(dh, 1.0f - dh);
    float hMask = 1.0f - smoothstep(0.04f * rangeWidth, 0.14f * max(rangeWidth, 0.2f), dh);
    float sMask = smoothstep(0.10f, 0.24f, hsv.y) * (1.0f - smoothstep(0.68f, 0.90f, hsv.y));
    float vMask = smoothstep(0.12f, 0.28f, hsv.z) * (1.0f - smoothstep(0.95f, 1.0f, hsv.z));
    return clamp(hMask * sMask * vMask, 0.0f, 1.0f);
}

inline float3 rgmb_softSCurve(float3 c, float amount) {
    float3 lo = clamp(c, 0.0f, 1.0f);
    float3 hi = max(c - 1.0f, 0.0f);
    float3 s = lo * lo * (3.0f - 2.0f * lo);
    return mix(lo, s, amount) + hi;
}

inline float3 rgmb_tempTint(float3 rgb, float temperature, float tint) {
    float3 gain = float3(
        1.0f + temperature * 0.22f + tint * 0.10f,
        1.0f - tint * 0.14f,
        1.0f - temperature * 0.22f + tint * 0.10f
    );
    return max(rgb * max(gain, 0.2f), 0.0f);
}

inline float rgmb_grainNoise(float2 gid, float scale, float seed, float time) {
    float2 cell = gid / max(scale, 0.5f);
    float t = floor(time * 24.0f) * 0.37f;
    float fine = valueNoise3D(float3(cell, seed + t)) * 0.65f;
    float coarse = valueNoise3D(float3(cell * 0.43f + 13.7f, seed * 1.31f + t * 0.7f)) * 0.35f;
    return fine + coarse;
}

// 1. Cinema Mojo: 好萊塢青橙色調 + 膚色保護
kernel void cinema_mojo_kernel(
    texture2d<half, access::read> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant RGMBMojo &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = dst.get_width();
    uint height = dst.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    float4 c = float4(src.read(gid));
    float3 rgb = max(rgmb_straightRGB(c), 0.0f);
    float y = luminance(rgb);
    float skin = rgmb_skinMask(rgb, 0.0f, 1.0f) * p.skinProtect;

    // 陰影與中間調推向電影青藍（受膚色保護抑制）
    float shadowWeight = 1.0f - smoothstep(0.05f, 0.65f, y);
    float hiWeight = smoothstep(0.32f, 0.92f, y);
    float3 tealShift = float3(-0.08f, 0.025f, 0.095f) * (1.0f + p.tint * 0.8f);
    float3 orangeShift = float3(0.09f, 0.025f, -0.065f) * (1.0f + p.warmth * 0.7f);

    float3 mojoColor = rgb;
    mojoColor += tealShift * (shadowWeight * p.mojo * (1.0f - skin * 0.85f));
    mojoColor += orangeShift * (hiWeight * p.mojo * 0.65f + skin * (0.35f * p.mojo + p.warmth * 0.08f));

    // 漂白銀殘留質感
    if (p.bleach > 0.001f) {
        float3 desat = mix(mojoColor, float3(luminance(mojoColor)), 0.55f);
        float3 contrastBleach = rgmb_softSCurve(desat, 0.65f);
        mojoColor = mix(mojoColor, contrastBleach, p.bleach);
    }

    // 電影反差與暗部柔霧
    mojoColor = rgmb_softSCurve(max(mojoColor, 0.0f), clamp(p.punch * 0.9f, 0.0f, 1.0f));
    mojoColor = mojoColor * (1.0f - p.fade * 0.14f) + p.fade * 0.032f;

    dst.write(rgmb_graded(c, mojoColor, p.blend), gid);
}

// 2. Film Emulation: 五款經典底片色彩與顆粒模擬
kernel void film_emulation_kernel(
    texture2d<half, access::read> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant RGMBFilm &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = dst.get_width();
    uint height = dst.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    float2 size = float2(width, height);
    float2 uv = (float2(gid) + 0.5f) / size;
    float4 c = float4(src.read(gid));
    float3 orig = max(rgmb_straightRGB(c), 0.0f);
    float y = luminance(orig);

    float3 film = orig;
    if (p.stock == 0) {
        // Kodak 2383: 電影青綠暗部、金暖高光、飽滿層次
        float3 matrix = float3(
            dot(orig, float3(1.06f, -0.04f, -0.02f)),
            dot(orig, float3(-0.02f, 1.02f, 0.00f)),
            dot(orig, float3(-0.04f, -0.03f, 1.07f))
        );
        float sh = 1.0f - smoothstep(0.05f, 0.48f, y);
        float hi = smoothstep(0.45f, 0.95f, y);
        film = matrix + float3(-0.035f, 0.015f, 0.04f) * sh + float3(0.045f, 0.02f, -0.028f) * hi;
        film = rgmb_softSCurve(max(film, 0.0f), 0.42f);
    } else if (p.stock == 1) {
        // Fuji 3510: 翡翠綠青陰影、清透高光
        float sh = 1.0f - smoothstep(0.05f, 0.52f, y);
        float hi = smoothstep(0.50f, 0.95f, y);
        film = orig + float3(-0.04f, 0.032f, 0.022f) * sh + float3(0.02f, 0.018f, -0.018f) * hi;
        film = mix(float3(y), max(film, 0.0f), 1.08f);
        film = rgmb_softSCurve(film, 0.30f);
    } else if (p.stock == 2) {
        // Portra: 柔和低反差、溫暖膚色
        float mid = smoothstep(0.10f, 0.55f, y) * (1.0f - smoothstep(0.55f, 0.95f, y));
        film = orig + float3(0.042f, 0.018f, -0.022f) * mid + float3(0.012f, 0.008f, 0.002f);
        film = mix(float3(0.18f), film, 0.92f);
        film = mix(float3(luminance(film)), film, 0.94f);
    } else if (p.stock == 3) {
        // Bleach Bypass: 低飽和銀鹽高反差
        float3 desat = mix(orig, float3(y), 0.58f);
        film = rgmb_softSCurve(desat, 0.85f);
        film *= float3(0.96f, 0.98f, 1.03f);
    } else {
        // B&W Tri-X: 經典黑白銀鹽曲線
        float bw = dot(orig, float3(0.299f, 0.587f, 0.114f));
        float3 bwc = rgmb_softSCurve(float3(bw), 0.65f);
        film = bwc;
    }

    film = rgmb_tempTint(film, p.warmth, 0.0f);
    float3 pivot = float3(0.18f);
    film = max((film - pivot) * p.contrast + pivot, 0.0f);
    film = film * (1.0f - p.fade * 0.16f) + p.fade * 0.04f;
    film = mix(orig, film, p.strength);

    // 暗角
    if (p.vignette > 0.001f) {
        float2 d = (uv - 0.5f) * 1.414f;
        float v = 1.0f - smoothstep(0.55f, 1.25f, length(d)) * p.vignette * 0.55f;
        film *= max(v, 0.15f);
    }

    // 亮度響應式有機底片顆粒
    if (p.grain > 0.001f) {
        float n = rgmb_grainNoise(float2(gid), p.grainSize, p.seed, p.time);
        float response = mix(1.0f, 0.35f, smoothstep(0.6f, 1.0f, luminance(film)));
        film += n * (p.grain * 0.12f * response);
    }

    dst.write(rgmb_graded(c, film, p.blend), gid);
}

// 3. Skin Retouch (Cosmo): 膚色隔離邊緣保留雙邊濾波柔膚
kernel void skin_retouch_kernel(
    texture2d<half, access::sample> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant RGMBSkin &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = dst.get_width();
    uint height = dst.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    constexpr sampler samp(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 size = float2(width, height);
    float2 uv = (float2(gid) + 0.5f) / size;
    float4 c = float4(src.sample(samp, uv));
    float3 rgb = max(rgmb_straightRGB(c), 0.0f);

    float mask = rgmb_skinMask(rgb, p.skinHue / 6.2831853f, max(p.skinRange, 0.1f));
    if (p.showMask != 0) {
        float3 preview = mix(rgb * 0.25f, float3(0.20f, 0.92f, 0.58f), mask * 0.85f);
        dst.write(rgmb_graded(c, preview, 1.0f), gid);
        return;
    }

    if (mask <= 0.002f || (p.smooth <= 0.001f && p.evenness <= 0.001f && abs(p.warmth) <= 0.001f)) {
        dst.write(half4(c), gid);
        return;
    }

    const float2 taps[12] = {
        float2( 1.0f,  0.0f), float2(-1.0f,  0.0f), float2( 0.0f,  1.0f), float2( 0.0f, -1.0f),
        float2( 0.707f,  0.707f), float2(-0.707f,  0.707f), float2( 0.707f, -0.707f), float2(-0.707f, -0.707f),
        float2( 0.5f,  0.0f), float2(-0.5f,  0.0f), float2( 0.0f,  0.5f), float2( 0.0f, -0.5f)
    };
    float2 stepUV = p.radius / size;
    float rangeSigma = mix(0.22f, 0.045f, clamp(p.detailPreserve, 0.0f, 1.0f));
    float invTwoSigma2 = 1.0f / max(2.0f * rangeSigma * rangeSigma, 1e-4f);

    float3 sumRGB = rgb;
    float sumW = 1.0f;
    for (int i = 0; i < 12; ++i) {
        float3 sampleRGB = max(rgmb_straightRGB(float4(src.sample(samp, clamp(uv + taps[i] * stepUV, 0.0f, 1.0f)))), 0.0f);
        float3 diff = sampleRGB - rgb;
        float w = exp(-dot(diff, diff) * invTwoSigma2);
        sumRGB += sampleRGB * w;
        sumW += w;
    }
    float3 smoothed = sumRGB / max(sumW, 1e-4f);
    float3 retouched = mix(rgb, smoothed, p.smooth);

    // 膚色均勻化（柔化過度紅斑或色差）與紅潤暖調微調
    float targetY = luminance(retouched);
    float3 healthyTone = float3(1.0f, 0.76f, 0.62f) * max(targetY * 1.18f, 0.0f);
    retouched = mix(retouched, healthyTone, p.evenness * 0.25f);
    retouched = rgmb_tempTint(retouched, p.warmth * 0.55f, 0.0f);

    float3 finalRGB = mix(rgb, retouched, mask);
    dst.write(rgmb_graded(c, finalRGB, p.blend), gid);
}

// 4. Film Renoiser: 分亮度有機噪點重塑 + 微銳化質感
kernel void film_renoiser_kernel(
    texture2d<half, access::sample> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant RGMBRenoiser &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = dst.get_width();
    uint height = dst.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    constexpr sampler samp(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 size = float2(width, height);
    float2 uv = (float2(gid) + 0.5f) / size;
    float2 texel = 1.0f / size;

    float4 c = float4(src.sample(samp, uv));
    float3 rgb = max(rgmb_straightRGB(c), 0.0f);

    // 5-tap 質感微銳化
    if (p.sharpen > 0.001f) {
        float3 n = rgmb_straightRGB(float4(src.sample(samp, uv + float2(0.0f, -texel.y))));
        float3 s = rgmb_straightRGB(float4(src.sample(samp, uv + float2(0.0f,  texel.y))));
        float3 w = rgmb_straightRGB(float4(src.sample(samp, uv + float2(-texel.x, 0.0f))));
        float3 e = rgmb_straightRGB(float4(src.sample(samp, uv + float2( texel.x, 0.0f))));
        float3 detail = rgb - (n + s + w + e) * 0.25f;
        rgb = max(rgb + detail * (p.sharpen * 1.1f), 0.0f);
    }

    float y = clamp(luminance(rgb), 0.0f, 1.0f);
    float shW = 1.0f - smoothstep(0.05f, 0.45f, y);
    float hiW = smoothstep(0.55f, 0.95f, y);
    float midW = clamp(1.0f - shW - hiW, 0.0f, 1.0f);
    float zoneGain = shW * p.shadowGrain + midW * p.midtoneGrain + hiW * p.highlightGrain;

    float gR = rgmb_grainNoise(float2(gid), p.size, p.seed + 1.1f, p.time);
    float gG = rgmb_grainNoise(float2(gid), p.size, p.seed + 17.3f, p.time);
    float gB = rgmb_grainNoise(float2(gid), p.size, p.seed + 31.7f, p.time);
    float mono = gG;
    float3 grainVec = mix(float3(mono), float3(gR, gG, gB), clamp(p.colorAmount, 0.0f, 1.0f));
    rgb = max(rgb + grainVec * (p.amount * 0.14f * zoneGain), 0.0f);

    dst.write(rgmb_graded(c, rgb, p.blend), gid);
}

// 5. Colorista Grade: 三區獨立染色 + 色溫/色調 + 局部反差 + 高光柔降
kernel void colorista_grade_kernel(
    texture2d<half, access::read> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant RGMBColorista &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = dst.get_width();
    uint height = dst.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    float4 c = float4(src.read(gid));
    float3 rgb = max(rgmb_straightRGB(c), 0.0f);
    float y = clamp(luminance(rgb), 0.0f, 1.0f);

    float shW = 1.0f - smoothstep(0.05f, 0.50f, y);
    float hiW = smoothstep(0.48f, 0.95f, y);
    float midW = clamp(1.0f - shW - hiW, 0.0f, 1.0f);

    float3 zoneTint = mix(float3(1.0f), p.shadowColor.rgb, shW * p.zoneStrength)
                    * mix(float3(1.0f), p.midtoneColor.rgb, midW * p.zoneStrength)
                    * mix(float3(1.0f), p.highlightColor.rgb, hiW * p.zoneStrength);
    rgb *= max(zoneTint, 0.0f);
    rgb = rgmb_tempTint(rgb, p.temperature, p.tint);

    // Pop 局部反差（中間調微 S 曲線）
    if (abs(p.pop) > 0.001f) {
        if (p.pop > 0.0f) {
            rgb = rgmb_softSCurve(rgb, p.pop * 0.75f);
        } else {
            rgb = mix(rgb, float3(luminance(rgb)) * 0.35f + rgb * 0.65f, -p.pop * 0.55f);
        }
    }

    // 飽和度
    float outLuma = luminance(rgb);
    rgb = max(mix(float3(outLuma), rgb, p.saturation), 0.0f);

    // 高光柔降（維持 [0, 0.65] 原樣，壓縮高亮尖峰防止過曝死白）
    if (p.highlightRoll > 0.001f) {
        float knee = 0.65f;
        float3 excess = max(rgb - knee, 0.0f);
        float3 rolled = knee + excess / (1.0f + excess * (p.highlightRoll * 2.2f));
        rgb = select(rgb, rolled, rgb > knee);
    }

    dst.write(rgmb_graded(c, rgb, p.blend), gid);
}

// 6. Vintage Misfire: 老電影刮痕、灰塵、閃爍、片門抖動、褪色與暗角
kernel void vintage_misfire_kernel(
    texture2d<half, access::sample> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant RGMBMisfire &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = dst.get_width();
    uint height = dst.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    constexpr sampler samp(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 size = float2(width, height);
    float2 uv = (float2(gid) + 0.5f) / size;

    // 離散片門抖動（使用 reflect 包覆避免黑邊）
    float jx = (hash31(float3(p.frame, 1.3f, p.seed)) - 0.5f) * 2.0f * (p.gateWeave / size.x);
    float jy = (hash31(float3(p.frame, 7.1f, p.seed)) - 0.5f) * 2.0f * (p.gateWeave / size.y);
    float4 c = float4(sampleWithWrap(src, samp, uv + float2(jx, jy), 1));
    float3 rgb = max(rgmb_straightRGB(c), 0.0f);

    // 放映機亮度閃爍
    float flick = 1.0f + (hash31(float3(p.frame, 3.7f, p.seed + 5.0f)) - 0.5f) * p.flicker * 0.35f;
    rgb *= max(flick, 0.4f);

    // 老片暖黃褪色
    if (p.fading > 0.001f) {
        float y = luminance(rgb);
        float3 sepia = float3(y * 1.10f + 0.03f, y * 0.96f + 0.018f, y * 0.72f);
        rgb = mix(rgb, sepia, p.fading * 0.72f);
        rgb = rgb * (1.0f - p.fading * 0.14f) + p.fading * 0.045f;
    }

    // 垂直乳劑刮痕（最多 3 條隨片門漂移）
    if (p.scratches > 0.001f) {
        float scratchHit = 0.0f;
        for (int i = 0; i < 3; ++i) {
            float sx = hash31(float3(floor(p.frame * 0.35f), float(i) * 11.7f, p.seed));
            float active = step(1.0f - p.scratches * 0.85f, hash31(float3(p.frame, float(i) * 5.3f, p.seed + 2.0f)));
            float dist = abs(uv.x - sx) * size.x;
            float line = (1.0f - smoothstep(0.4f, 1.8f, dist)) * active;
            scratchHit = max(scratchHit, line);
        }
        float bright = hash31(float3(p.frame, 9.2f, p.seed)) > 0.45f ? 0.92f : 0.06f;
        rgb = mix(rgb, float3(bright), scratchHit * clamp(p.scratches, 0.0f, 1.0f));
    }

    // 灰塵斑點
    if (p.dust > 0.001f) {
        float2 cell = floor(uv * float2(36.0f, 22.0f));
        float h = hash31(float3(cell, p.frame + p.seed * 0.31f));
        float showDust = step(1.0f - p.dust * 0.045f, h);
        float2 local = fract(uv * float2(36.0f, 22.0f)) - 0.5f;
        float dotMask = (1.0f - smoothstep(0.08f, 0.24f, length(local))) * showDust;
        rgb = mix(rgb, float3(0.04f), dotMask * p.dust);
    }

    // 放映片門暗角
    if (p.vignette > 0.001f) {
        float2 d = (uv - 0.5f) * 1.414f;
        float vig = 1.0f - smoothstep(0.45f, 1.18f, length(d)) * p.vignette * 0.72f;
        rgb *= max(vig, 0.08f);
    }

    dst.write(rgmb_graded(c, rgb, p.blend), gid);
}
