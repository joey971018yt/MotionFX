#include <metal_stdlib>
#include "CommonTypes.metal"
using namespace metal;

// Red Giant Universe 熱門風格原生等效 Metal Kernels（內部統一為 FP16 線性預乘 RGBA）
// 所有 struct 與 helper 使用 RGU / rgu_ 前綴，並於每個 kernel 內宣告 sampler 以相容多檔串接編譯。

struct RGUEcto {
    float4 innerColor;
    float4 outerColor;
    float glow;
    float radius;
    float turbulence;
    float speed;
    float originalMix;
    float seed;
    float time;
    float blend;
    int sourceMode; // 0 = edges, 1 = alpha, 2 = luma
    int _pad0;
    int _pad1;
    int _pad2;
};

struct RGUHolomatrix {
    float4 tint;
    float colorize;
    float scanlines;
    float lineDensity;
    float glitch;
    float flicker;
    float ghosting;
    float speed;
    float seed;
    float time;
    float blend;
    int _pad0;
    int _pad1;
};

struct RGURetrograde {
    float colorAge;
    float grain;
    float edgeBlur;
    float frameBorder;
    float jitter;
    float lightLeak;
    float seed;
    float time;
    float blend;
    int format; // 0 = super8, 1 = 8mm, 2 = 16mm
};

struct RGUPrismDisp {
    float2 center;
    float facets;
    float refraction;
    float dispersion;
    float angle;
    float softness;
    float blend;
    int style; // 0 = linear, 1 = radial, 2 = diamond
    int edge;
};

struct RGUChromaAb {
    float2 center;
    float amount;
    float falloff;
    float twist;
    float edgeBlur;
    float redShift;
    float blueShift;
    float blend;
    int edge;
};

struct RGUFinisher {
    float denoise;
    float detail;
    float radius;
    float clarity;
    float vibrance;
    float shadowRecover;
    float blend;
};

inline float3 rgu_straightRGB(float4 c) {
    return c.a > 1e-5f ? c.rgb / c.a : float3(0.0f);
}

inline float rgu_ectoEnergy(texture2d<half, access::sample> src, sampler samp, float2 uv, float2 size, int mode) {
    float4 c = float4(src.sample(samp, clamp(uv, 0.0f, 1.0f)));
    if (mode == 1) {
        return saturate(c.a);
    } else if (mode == 2) {
        return saturate(luminance(max(c.rgb, 0.0f)));
    }
    float2 eps = 1.5f / size;
    float4 l = float4(src.sample(samp, clamp(uv - float2(eps.x, 0.0f), 0.0f, 1.0f)));
    float4 r = float4(src.sample(samp, clamp(uv + float2(eps.x, 0.0f), 0.0f, 1.0f)));
    float4 d = float4(src.sample(samp, clamp(uv - float2(0.0f, eps.y), 0.0f, 1.0f)));
    float4 u = float4(src.sample(samp, clamp(uv + float2(0.0f, eps.y), 0.0f, 1.0f)));
    float eRGB = length(r.rgb - l.rgb) + length(u.rgb - d.rgb);
    float eA = (abs(r.a - l.a) + abs(u.a - d.a)) * 1.4f;
    return saturate(eRGB * 0.85f + eA);
}

// 1. Universe Ecto: 動態霓虹靈氣雙色光環
kernel void uni_ecto_kernel(
    texture2d<half, access::sample> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant RGUEcto &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = dst.get_width();
    uint height = dst.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    constexpr sampler samp(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 size = float2(width, height);
    float2 uv = (float2(gid) + 0.5f) / size;
    float4 orig = float4(src.sample(samp, uv));

    float t = p.time * p.speed;
    float2 flowUV = uv * 6.5f;
    float nx = fbm3D(float3(flowUV, t * 0.55f + p.seed * 0.13f), 3.0f);
    float ny = fbm3D(float3(flowUV + float2(11.3f, -7.7f), t * 0.55f + p.seed * 0.13f + 4.1f), 3.0f);
    float2 warp = float2(nx, ny) * (p.turbulence * p.radius * 1.2f) / size;

    float innerAccum = rgu_ectoEnergy(src, samp, uv + warp * 0.35f, size, p.sourceMode) * 1.4f;
    float outerAccum = 0.0f;
    float2 innerRad = (p.radius * 0.45f) / size;
    float2 outerRad = (p.radius * 1.25f) / size;

    for (int i = 0; i < 8; ++i) {
        float a = float(i) * 0.78539816f + t * 0.12f;
        float2 dir = float2(cos(a), sin(a));
        innerAccum += rgu_ectoEnergy(src, samp, uv + warp * 0.5f + dir * innerRad, size, p.sourceMode);
        outerAccum += rgu_ectoEnergy(src, samp, uv + warp + dir * outerRad, size, p.sourceMode);
    }
    innerAccum /= 9.4f;
    outerAccum /= 8.0f;

    float3 ecto = (innerAccum * p.innerColor.rgb * 1.15f + outerAccum * p.outerColor.rgb * 0.95f) * p.glow;
    float3 base = orig.rgb * clamp(p.originalMix, 0.0f, 1.0f);
    float3 combined = max(base + ecto, 0.0f);
    float ectoAlpha = saturate(max(ecto.r, max(ecto.g, ecto.b)));
    float4 result = float4(combined, saturate(max(orig.a, ectoAlpha * 0.85f)));
    dst.write(half4(mix(orig, result, clamp(p.blend, 0.0f, 1.0f))), gid);
}

// 2. Universe Holomatrix: 科幻全息投影掃描線、重影與訊號干擾
kernel void uni_holomatrix_kernel(
    texture2d<half, access::sample> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant RGUHolomatrix &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = dst.get_width();
    uint height = dst.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    constexpr sampler samp(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 size = float2(width, height);
    float2 uv = (float2(gid) + 0.5f) / size;
    float4 orig = float4(src.sample(samp, uv));

    // 掃描條水平訊號抖動
    float qTime = floor(p.time * 16.0f);
    float band = floor(uv.y * 28.0f);
    float trigger = step(1.0f - p.glitch * 0.35f, hash31(float3(band, qTime, p.seed)));
    float shift = (hash31(float3(band + 3.1f, qTime, p.seed)) - 0.5f) * 0.08f * p.glitch * trigger;
    float2 gUV = float2(clamp(uv.x + shift, 0.0f, 1.0f), uv.y);

    float4 mainSample = float4(src.sample(samp, gUV));
    float2 ghostOff = float2(p.ghosting / max(size.x, 1.0f), 0.0f);
    float4 ghostL = float4(src.sample(samp, clamp(gUV - ghostOff, 0.0f, 1.0f)));
    float4 ghostR = float4(src.sample(samp, clamp(gUV + ghostOff, 0.0f, 1.0f)));
    float3 rgb = rgu_straightRGB(mainSample) * 0.72f + (rgu_straightRGB(ghostL) + rgu_straightRGB(ghostR)) * 0.22f;

    float y = luminance(max(rgb, 0.0f));
    float3 holo = mix(rgb, p.tint.rgb * (0.25f + y * 1.45f), p.colorize);

    // 捲動細掃描線 + 寬全息光帶
    float fineLine = 0.5f + 0.5f * sin((uv.y * p.lineDensity - p.time * p.speed * 4.0f) * 6.2831853f);
    float fineMod = mix(1.0f, 0.35f + 0.65f * fineLine, p.scanlines);
    float barPos = fract(p.time * p.speed * 0.22f);
    float barDist = abs(uv.y - barPos);
    barDist = min(barDist, 1.0f - barDist);
    float wideBar = exp(-barDist * 18.0f) * p.scanlines * 0.45f;

    // 投影亮度閃爍
    float flick = 1.0f + (hash31(float3(qTime, 5.7f, p.seed)) - 0.5f) * p.flicker * 0.35f;
    holo = max((holo * fineMod + p.tint.rgb * wideBar * mainSample.a) * max(flick, 0.5f), 0.0f);

    float outA = saturate(max(mainSample.a, (ghostL.a + ghostR.a) * 0.25f));
    float4 result = float4(holo * outA, outA);
    dst.write(half4(mix(orig, result, clamp(p.blend, 0.0f, 1.0f))), gid);
}

// 3. Universe Retrograde: 復古 Super 8 / 8mm / 16mm 底片質感與圓角片框
kernel void uni_retrograde_kernel(
    texture2d<half, access::sample> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant RGURetrograde &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = dst.get_width();
    uint height = dst.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    constexpr sampler samp(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 size = float2(width, height);
    float2 uv = (float2(gid) + 0.5f) / size;
    float4 orig = float4(src.sample(samp, uv));

    // 片門微抖動
    float frame = floor(p.time * 18.0f);
    float jx = (hash31(float3(frame, 2.3f, p.seed)) - 0.5f) * 2.0f * (p.jitter / max(size.x, 1.0f));
    float jy = (hash31(float3(frame, 8.7f, p.seed)) - 0.5f) * 2.0f * (p.jitter / max(size.y, 1.0f));
    float2 jUV = uv + float2(jx, jy);

    // 鏡頭邊緣柔焦
    float radial = length((uv - 0.5f) * 2.0f);
    float blurPx = p.edgeBlur * 8.0f * smoothstep(0.35f, 1.15f, radial);
    float2 bOff = blurPx / size;
    float4 s = float4(sampleWithWrap(src, samp, jUV, 1)) * 0.4f;
    s += float4(sampleWithWrap(src, samp, jUV + float2(bOff.x, 0.0f), 1)) * 0.15f;
    s += float4(sampleWithWrap(src, samp, jUV - float2(bOff.x, 0.0f), 1)) * 0.15f;
    s += float4(sampleWithWrap(src, samp, jUV + float2(0.0f, bOff.y), 1)) * 0.15f;
    s += float4(sampleWithWrap(src, samp, jUV - float2(0.0f, bOff.y), 1)) * 0.15f;
    float3 rgb = max(rgu_straightRGB(s), 0.0f);

    // 年代泛黃與褪色
    float y = luminance(rgb);
    float3 aged = float3(
        rgb.r * 1.12f + 0.025f,
        rgb.g * 0.98f + 0.015f,
        rgb.b * 0.72f + 0.01f
    );
    aged = mix(float3(y), aged, 0.85f);
    rgb = mix(rgb, aged, p.colorAge);

    // 邊緣暖色漏光
    if (p.lightLeak > 0.001f) {
        float leakX = exp(-pow((uv.x - (0.05f + 0.12f * sin(p.time * 0.9f + p.seed))) * 3.8f, 2.0f));
        float leakPulse = 0.65f + 0.35f * sin(p.time * 1.7f + p.seed * 0.4f);
        float3 leakColor = float3(1.0f, 0.42f, 0.12f) * leakX * leakPulse * p.lightLeak * 0.6f;
        rgb += leakColor;
    }

    // 粗細膠片顆粒
    if (p.grain > 0.001f) {
        float gScale = (p.format == 2) ? 1.1f : ((p.format == 1) ? 2.1f : 1.6f);
        float n = valueNoise3D(float3(float2(gid) / gScale, frame * 0.41f + p.seed));
        rgb = max(rgb + n * (p.grain * 0.14f), 0.0f);
    }

    // 圓角片框遮罩（依格式調整邊框厚度與圓角）
    if (p.frameBorder > 0.001f) {
        float inset = (p.format == 2 ? 0.03f : (p.format == 1 ? 0.075f : 0.055f)) * p.frameBorder;
        float corner = (p.format == 2 ? 0.04f : (p.format == 1 ? 0.12f : 0.09f)) * p.frameBorder;
        float2 halfBox = max(float2(0.5f - inset), float2(0.05f));
        float2 q = abs(uv - 0.5f) - (halfBox - corner);
        float sd = length(max(q, 0.0f)) + min(max(q.x, q.y), 0.0f) - corner;
        float gate = 1.0f - smoothstep(-0.008f, 0.012f, sd);
        rgb *= gate;
    }

    float4 result = float4(rgb * s.a, s.a);
    dst.write(half4(mix(orig, result, clamp(p.blend, 0.0f, 1.0f))), gid);
}

// 4. Universe Prism Displacement: 平行／放射／菱形切面玻璃折射與色散
kernel void uni_prism_displacement_kernel(
    texture2d<half, access::sample> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant RGUPrismDisp &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = dst.get_width();
    uint height = dst.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    constexpr sampler samp(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 size = float2(width, height);
    float2 uv = (float2(gid) + 0.5f) / size;
    float4 orig = float4(src.sample(samp, uv));

    float ca = cos(p.angle);
    float sa = sin(p.angle);
    float2 rel = uv - p.center;
    float2 rot = float2(rel.x * ca - rel.y * sa, rel.x * sa + rel.y * ca);
    float facetCount = max(p.facets, 2.0f);
    float2 dispDir = float2(ca, sa);
    float facetWave = 0.0f;

    if (p.style == 1) {
        // Radial 放射扇形稜鏡
        float theta = atan2(rel.y, rel.x) + p.angle;
        float f = fract((theta / 6.2831853f + 0.5f) * facetCount);
        float saw = f * 2.0f - 1.0f;
        float soft = smoothstep(1.0f, max(0.05f, 1.0f - p.softness), abs(saw));
        facetWave = saw * soft;
        float radialAngle = theta + 1.5707963f;
        dispDir = float2(cos(radialAngle), sin(radialAngle));
    } else if (p.style == 2) {
        // Diamond 菱形切面稜鏡
        float2 cell = fract(rot * facetCount) - 0.5f;
        float soft = 1.0f - smoothstep(0.5f - p.softness * 0.45f, 0.5f, max(abs(cell.x), abs(cell.y)));
        facetWave = (cell.x + cell.y) * 2.0f * soft;
        dispDir = normalize(float2(cell.x + 1e-4f, cell.y));
    } else {
        // Linear 平行條狀玻璃稜鏡
        float f = fract(rot.x * facetCount + 100.0f);
        float saw = f * 2.0f - 1.0f;
        float soft = smoothstep(1.0f, max(0.05f, 1.0f - p.softness), abs(saw));
        facetWave = saw * soft;
    }

    float2 baseOffset = dispDir * (facetWave * p.refraction) / size;
    float spread = p.dispersion * 0.65f;
    float4 sR = float4(sampleWithWrap(src, samp, uv + baseOffset * (1.0f + spread), p.edge));
    float4 sG = float4(sampleWithWrap(src, samp, uv + baseOffset, p.edge));
    float4 sB = float4(sampleWithWrap(src, samp, uv + baseOffset * (1.0f - spread), p.edge));
    float4 result = float4(sR.r, sG.g, sB.b, (sR.a + sG.a + sB.a) / 3.0f);
    dst.write(half4(mix(orig, result, clamp(p.blend, 0.0f, 1.0f))), gid);
}

// 5. Universe Chromatic Aberration: 中心保護之徑向＋切向鏡頭色差畸變
kernel void uni_chromatic_aberration_kernel(
    texture2d<half, access::sample> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant RGUChromaAb &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = dst.get_width();
    uint height = dst.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    constexpr sampler samp(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 size = float2(width, height);
    float2 uv = (float2(gid) + 0.5f) / size;
    float4 orig = float4(src.sample(samp, uv));

    float2 delta = uv - p.center;
    float dist = length(delta);
    float mask = smoothstep(p.falloff * 0.7f, max(p.falloff * 0.7f + 0.25f, 0.72f), dist);
    float2 tangent = float2(-delta.y, delta.x);
    float2 shiftVec = (delta + tangent * p.twist * 0.65f) * (p.amount * 0.045f * mask);

    float2 uvR = uv + shiftVec * p.redShift;
    float2 uvG = uv;
    float2 uvB = uv + shiftVec * p.blueShift;

    float4 cR, cG, cB;
    if (p.edgeBlur > 0.1f && mask > 0.02f) {
        float2 bOff = normalize(delta + float2(1e-5f, 0.0f)) * ((p.edgeBlur * mask) / size);
        cR = (float4(sampleWithWrap(src, samp, uvR, p.edge)) * 2.0f +
              float4(sampleWithWrap(src, samp, uvR + bOff, p.edge)) +
              float4(sampleWithWrap(src, samp, uvR - bOff, p.edge))) * 0.25f;
        cG = (float4(sampleWithWrap(src, samp, uvG, p.edge)) * 2.0f +
              float4(sampleWithWrap(src, samp, uvG + bOff * 0.5f, p.edge)) +
              float4(sampleWithWrap(src, samp, uvG - bOff * 0.5f, p.edge))) * 0.25f;
        cB = (float4(sampleWithWrap(src, samp, uvB, p.edge)) * 2.0f +
              float4(sampleWithWrap(src, samp, uvB + bOff, p.edge)) +
              float4(sampleWithWrap(src, samp, uvB - bOff, p.edge))) * 0.25f;
    } else {
        cR = float4(sampleWithWrap(src, samp, uvR, p.edge));
        cG = float4(sampleWithWrap(src, samp, uvG, p.edge));
        cB = float4(sampleWithWrap(src, samp, uvB, p.edge));
    }

    float4 result = float4(cR.r, cG.g, cB.b, (cR.a + cG.a + cB.a) / 3.0f);
    dst.write(half4(mix(orig, result, clamp(p.blend, 0.0f, 1.0f))), gid);
}

// 6. Universe Finisher: 智慧雙邊降噪、微雕銳化、通透微對比與暗部提亮
kernel void uni_finisher_kernel(
    texture2d<half, access::sample> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant RGUFinisher &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint width = dst.get_width();
    uint height = dst.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    constexpr sampler samp(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 size = float2(width, height);
    float2 uv = (float2(gid) + 0.5f) / size;
    float4 c = float4(src.sample(samp, uv));
    float3 origRGB = max(rgu_straightRGB(c), 0.0f);

    float2 stepUV = max(p.radius, 1.0f) / size;
    const float2 taps[8] = {
        float2( 1.0f,  0.0f), float2(-1.0f,  0.0f), float2( 0.0f,  1.0f), float2( 0.0f, -1.0f),
        float2( 0.707f,  0.707f), float2(-0.707f,  0.707f), float2( 0.707f, -0.707f), float2(-0.707f, -0.707f)
    };

    float3 avgSum = origRGB;
    float3 bilatSum = origRGB;
    float bilatW = 1.0f;
    float sigma2 = 2.0f * 0.10f * 0.10f;

    for (int i = 0; i < 8; ++i) {
        float3 sRGB = max(rgu_straightRGB(float4(src.sample(samp, clamp(uv + taps[i] * stepUV, 0.0f, 1.0f)))), 0.0f);
        avgSum += sRGB;
        float3 d = sRGB - origRGB;
        float w = exp(-dot(d, d) / sigma2);
        bilatSum += sRGB * w;
        bilatW += w;
    }

    float3 localAvg = avgSum / 9.0f;
    float3 denoised = mix(origRGB, bilatSum / max(bilatW, 1e-4f), p.denoise);

    // 微雕細節銳化 + 通透微對比
    float3 highFreq = origRGB - localAvg;
    float3 rgb = max(denoised + highFreq * (p.detail * 0.95f + p.clarity * 0.65f), 0.0f);

    // 暗部細節拉回
    if (p.shadowRecover > 0.001f) {
        float y = luminance(rgb);
        float shMask = 1.0f - smoothstep(0.02f, 0.42f, y);
        rgb = rgb + (1.0f - rgb) * (shMask * p.shadowRecover * 0.18f);
    }

    // 自然鮮豔度 Vibrance
    if (abs(p.vibrance) > 0.001f) {
        float y = luminance(rgb);
        float peak = max(rgb.r, max(rgb.g, rgb.b));
        float low = min(rgb.r, min(rgb.g, rgb.b));
        float sat = peak > 1e-4f ? (peak - low) / peak : 0.0f;
        float gain = 1.0f + p.vibrance * (1.0f - sat) * 0.85f;
        rgb = max(mix(float3(y), rgb, gain), 0.0f);
    }

    float4 result = float4(rgb * c.a, c.a);
    dst.write(half4(mix(c, result, clamp(p.blend, 0.0f, 1.0f))), gid);
}
