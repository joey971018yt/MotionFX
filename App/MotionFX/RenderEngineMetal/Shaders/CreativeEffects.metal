#include "CommonTypes.metal"

// All passes use same-size textures with an exact dispatchThreads grid.
// Work in straight linear RGB for grading, premultiplied RGBA for filtering.
constexpr sampler creativeSampler(coord::normalized, filter::linear, address::clamp_to_edge);

inline float3 straightRGB(float4 c) {
    return c.a > 0.00001f ? c.rgb / c.a : float3(0.0f);
}

inline half4 graded(float4 src, float3 rgb, float blend) {
    return half4(float4(mix(src.rgb, rgb * src.a, blend), src.a));
}

struct Wave {
    float height, wavelength, direction, cycles, pinning;
    int shape, edge;
};

kernel void wave_warp_kernel(
    texture2d<half, access::sample> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant Wave &p [[buffer(0)]], uint2 gid [[thread_position_in_grid]]
) {
    float2 size = float2(dst.get_width(), dst.get_height());
    float2 pos = float2(gid) + 0.5f;
    float2 axis = float2(cos(p.direction), sin(p.direction));
    float phase = dot(pos - size * 0.5f, axis) / p.wavelength + p.cycles;
    float wave = sin(phase * 6.2831853f);
    if (p.shape == 1) wave = fract(phase) < 0.5f ? 1.0f : -1.0f;
    if (p.shape == 2) wave = 1.0f - 4.0f * abs(fract(phase + 0.25f) - 0.5f);
    if (p.shape == 3) wave = valueNoise3D(float3(phase, 3.7f, 1.0f));
    float2 border = min(pos, size - pos) - 0.5f;
    float fade = smoothstep(0.0f, max(1.0f, abs(p.height) * 2.0f), min(border.x, border.y));
    pos -= float2(-axis.y, axis.x) * (wave * p.height * mix(1.0f, fade, p.pinning));
    dst.write(sampleWithWrap(src, creativeSampler, pos / size, p.edge), gid);
}

struct Sphere {
    float2 center;
    float radius, amount;
    int edge;
};

kernel void spherize_kernel(
    texture2d<half, access::sample> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant Sphere &p [[buffer(0)]], uint2 gid [[thread_position_in_grid]]
) {
    float2 size = float2(dst.get_width(), dst.get_height());
    float2 uv = (float2(gid) + 0.5f) / size;
    float2 delta = uv - p.center;
    float radius = max(p.radius * min(size.x, size.y), 0.0001f);
    float r = length(delta * size) / radius;
    float falloff = 1.0f - smoothstep(0.0f, 1.0f, r);
    uv -= delta * (0.9f * p.amount * falloff);
    dst.write(sampleWithWrap(src, creativeSampler, uv, p.edge), gid);
}

struct Levels {
    float inputBlack, inputWhite, gamma, outputBlack, outputWhite, blend;
    int channel;
};

kernel void levels_kernel(
    texture2d<half, access::read> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant Levels &p [[buffer(0)]], uint2 gid [[thread_position_in_grid]]
) {
    float4 c = float4(src.read(gid));
    float3 rgb = straightRGB(c);
    float span = p.inputWhite - p.inputBlack;
    // Allow reversed endpoints and a hard cutoff at coincident points.
    float3 normalized = abs(span) < 0.00001f ? step(float3(p.inputBlack), rgb)
                                            : saturate((rgb - p.inputBlack) / span);
    float3 adjusted = p.outputBlack + (p.outputWhite - p.outputBlack) * pow(normalized, 1.0f / p.gamma);
    if (p.channel < 0) rgb = adjusted;
    else rgb[p.channel] = adjusted[p.channel];
    dst.write(graded(c, rgb, p.blend), gid);
}

struct ToneMap {
    float4 shadows, midtones, highlights;
    float pivot, blend;
};

kernel void tone_map_kernel(
    texture2d<half, access::read> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant ToneMap &p [[buffer(0)]], uint2 gid [[thread_position_in_grid]]
) {
    float4 c = float4(src.read(gid));
    float y = saturate(luminance(straightRGB(c)));
    float4 tone;
    if (p.pivot == 0.0f) tone = mix(p.shadows, p.highlights, y);
    else if (y < p.pivot) tone = mix(p.shadows, p.midtones, y / p.pivot);
    else tone = mix(p.midtones, p.highlights, (y - p.pivot) / (1.0f - p.pivot));
    dst.write(graded(c, tone.rgb, p.blend * tone.a), gid);
}

struct Mosaic {
    float2 counts;
    float blend;
    int sharp;
};

kernel void mosaic_kernel(
    texture2d<half, access::sample> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant Mosaic &p [[buffer(0)]], uint2 gid [[thread_position_in_grid]]
) {
    float2 size = float2(dst.get_width(), dst.get_height());
    float2 uv = (float2(gid) + 0.5f) / size;
    float2 counts = min(size, p.counts);
    float2 center = (floor(uv * counts) + 0.5f) / counts;
    float4 block = 0.0f;
    if (p.sharp) {
        constexpr sampler nearest(coord::normalized, filter::nearest, address::clamp_to_edge);
        block = float4(src.sample(nearest, center));
    } else {
        for (int y = -1; y <= 1; ++y)
            for (int x = -1; x <= 1; ++x)
                block += float4(src.sample(creativeSampler, center + float2(x, y) / (3.0f * counts))) / 9.0f;
    }
    dst.write(half4(mix(float4(src.sample(creativeSampler, uv)), block, p.blend)), gid);
}

struct Edges {
    float width, gain, blend;
    int invert;
};

kernel void find_edges_kernel(
    texture2d<half, access::sample> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant Edges &p [[buffer(0)]], uint2 gid [[thread_position_in_grid]]
) {
    float2 size = float2(dst.get_width(), dst.get_height());
    float2 uv = (float2(gid) + 0.5f) / size;
    float4 c = float4(src.sample(creativeSampler, uv));
    float2 gradient = 0.0f;
    for (int y = -1; y <= 1; ++y) {
        for (int x = -1; x <= 1; ++x) {
            if (x == 0 && y == 0) continue;
            float2 d = float2(x, y);
            float4 tap = float4(src.sample(creativeSampler, uv + d * p.width / size));
            gradient += d * (2.0f - abs(d.yx)) * luminance(tap.rgb);
        }
    }
    float edge = saturate(length(gradient) * p.gain * 0.25f);
    dst.write(graded(c, float3(p.invert ? edge : 1.0f - edge), p.blend), gid);
}

struct Matte {
    float threshold, softness, blend;
    int mode; // 0 = black/white, 1 = key darks, 2 = key lights
};

kernel void luma_matte_kernel(
    texture2d<half, access::read> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant Matte &p [[buffer(0)]], uint2 gid [[thread_position_in_grid]]
) {
    float4 c = float4(src.read(gid));
    float y = luminance(straightRGB(c));
    float mask = p.softness == 0.0f ? step(p.threshold, y)
        : smoothstep(p.threshold - p.softness, p.threshold + p.softness, y);
    if (p.mode == 0) dst.write(graded(c, float3(mask), p.blend), gid);
    else dst.write(half4(c * mix(1.0f, p.mode == 1 ? mask : 1.0f - mask, p.blend)), gid);
}

// Extract only light above threshold. Preserve coverage at soft matte edges.
inline float3 brightPass(float4 c, float threshold) {
    float y = luminance(c.rgb);
    return c.rgb * saturate((y - threshold * c.a) / max(y, 0.00001f));
}

struct Glint {
    float threshold, brightness, size, angle, dispersion;
    int points;
};

kernel void star_glint_kernel(
    texture2d<half, access::sample> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant Glint &p [[buffer(0)]], uint2 gid [[thread_position_in_grid]]
) {
    float2 size = float2(dst.get_width(), dst.get_height());
    float2 uv = (float2(gid) + 0.5f) / size;
    float4 c = float4(src.sample(creativeSampler, uv));
    if (p.size <= 0.0f || p.brightness <= 0.0f) { dst.write(half4(c), gid); return; }

    constexpr sampler border(coord::normalized, filter::linear, address::clamp_to_zero);
    float3 light = 0.0f;
    for (int k = 0; k < p.points; ++k) {
        float angle = p.angle + 6.2831853f * float(k) / float(p.points);
        float2 ray = float2(cos(angle), sin(angle)) * p.size / size;
        for (int i = 1; i <= 12; ++i) {
            float t = float(i) / 13.0f;
            float4 tap = float4(src.sample(border, uv + ray * t * t));
            float3 spectrum = 1.0f + p.dispersion * cos(6.2831853f * t + float3(0.0f, 2.0944f, 4.1888f));
            light += brightPass(tap, p.threshold) * spectrum * (1.0f - t);
        }
    }
    float gain = p.brightness * min(p.size, 1.0f) / (3.0f * float(p.points));
    dst.write(half4(float4(c.rgb + light * gain * c.a, c.a)), gid);
}

struct Rays {
    float4 tint;
    float2 center;
    float threshold, length, brightness, falloff;
    int taps;
};

kernel void volumetric_rays_kernel(
    texture2d<half, access::sample> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant Rays &p [[buffer(0)]], uint2 gid [[thread_position_in_grid]]
) {
    float2 uv = (float2(gid) + 0.5f) / float2(dst.get_width(), dst.get_height());
    float4 c = float4(src.sample(creativeSampler, uv));
    if (p.length == 0 || p.brightness == 0 || p.tint.a == 0 || c.a == 0) {
        dst.write(half4(c), gid);
        return;
    }
    float2 ray = (p.center - uv) * p.length;
    // Subpixel jitter breaks up radial bands and stays fixed while scrubbing.
    float jitter = hash31(float3(float2(gid), 3.0f));
    float step = 1.f / float(p.taps);
    float decay = exp(-p.falloff * step);
    // Pair adjacent full-quality weights so playback doesn't change total light energy.
    float gain = p.brightness * p.tint.a * p.length * 0.125f;
    if (p.taps == 16) gain *= 1.f + exp(-p.falloff / 32.f);
    float weight = 1.0f;
    float3 light = 0.0f;
    for (int i = 0; i < p.taps; ++i) {
        float t = (float(i) + jitter) * step;
        float4 tap = float4(src.sample(creativeSampler, uv + ray * t));
        light += brightPass(tap, p.threshold) * weight;
        weight *= decay;
    }
    dst.write(half4(float4(c.rgb + light * p.tint.rgb * gain * c.a, c.a)), gid);
}

struct Scanlines {
    float spacing, thickness, sharpness, phase, opacity;
};

kernel void crt_scanlines_kernel(
    texture2d<half, access::read> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant Scanlines &p [[buffer(0)]], uint2 gid [[thread_position_in_grid]]
) {
    float4 c = float4(src.read(gid));
    float d = 2.0f * abs(fract(float(gid.y) / p.spacing - p.phase) - 0.5f);
    float softness = mix(0.45f, 0.01f, p.sharpness);
    float line = 1.0f - smoothstep(p.thickness - softness, p.thickness + softness, d);
    if (p.thickness <= 0.0f || p.thickness >= 1.0f) line = p.thickness;
    dst.write(half4(float4(c.rgb * (1.0f - line * p.opacity), c.a)), gid);
}

struct Glitch {
    float intensity, blockSize, rgbOffset, frame, seed;
    int edge;
};

kernel void digital_glitch_kernel(
    texture2d<half, access::sample> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant Glitch &p [[buffer(0)]], uint2 gid [[thread_position_in_grid]]
) {
    float2 size = float2(dst.get_width(), dst.get_height());
    float2 uv = (float2(gid) + 0.5f) / size;
    float2 cell = floor(float2(gid) / (p.blockSize * float2(6.0f, 1.0f)));
    float row = hash31(float3(cell.y, p.frame, p.seed));
    float noise = hash31(float3(cell, p.frame + 1.37f * p.seed));
    float mask = smoothstep(0.55f, 0.9f, max(row, noise)) * p.intensity;
    uv.x += (row + noise - 1.0f) * 0.24f * mask;
    float2 shift = float2(mask * p.rgbOffset / size.x, 0.0f);
    float4 c = float4(sampleWithWrap(src, creativeSampler, uv, p.edge));
    float4 red = float4(sampleWithWrap(src, creativeSampler, uv + shift, p.edge));
    float4 blue = float4(sampleWithWrap(src, creativeSampler, uv - shift, p.edge));
    c.r = straightRGB(red).r * c.a;
    c.b = straightRGB(blue).b * c.a;
    dst.write(half4(c), gid);
}

struct Tape {
    float chromaShift, tracking, noise, blur, wobble, seed, time, blend;
};

kernel void vhs_tape_kernel(
    texture2d<half, access::sample> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant Tape &p [[buffer(0)]], uint2 gid [[thread_position_in_grid]]
) {
    float2 size = float2(dst.get_width(), dst.get_height());
    float2 uv = (float2(gid) + 0.5f) / size;
    float4 orig = float4(src.sample(creativeSampler, uv));
    float frame = floor(p.time * 30.0f);
    float roll = abs(fract(uv.y - p.time * 0.23f + 0.37f) - 0.5f);
    float band = p.tracking * (1.0f - smoothstep(0.0f, 0.055f, roll));
    float jitter = hash31(float3(float(gid.y), frame, p.seed)) - 0.5f;
    uv.x += (valueNoise3D(float3(uv.y * 24.0f, p.time * 6.0f, p.seed)) * p.wobble
             + band * (18.0f + 24.0f * jitter)) / size.x;

    float2 dx = float2(p.blur / size.x, 0.0f);
    float4 c = float4(src.sample(creativeSampler, uv));
    float4 low = 0.5f * c + 0.25f * (float4(src.sample(creativeSampler, uv + dx))
                                     + float4(src.sample(creativeSampler, uv - dx)));
    float3 chroma = straightRGB(float4(src.sample(creativeSampler, uv + float2(p.chromaShift / size.x, 0.0f))));
    float noise = (hash31(float3(float2(gid), frame + p.seed)) - 0.5f) * (p.noise + band) * 0.5f;
    float3 rgb = max(chroma - luminance(chroma) + luminance(straightRGB(low)) + noise, 0.0f);
    dst.write(half4(mix(orig, float4(rgb * c.a, c.a), p.blend)), gid);
}

struct Scatter {
    float4 tint;
    float radius, strength, threshold, shadowLift, warmth;
};

kernel void film_scatter_kernel(
    texture2d<half, access::sample> src [[texture(0)]],
    texture2d<half, access::write> dst [[texture(1)]],
    constant Scatter &p [[buffer(0)]], uint2 gid [[thread_position_in_grid]]
) {
    float2 size = float2(dst.get_width(), dst.get_height());
    float2 uv = (float2(gid) + 0.5f) / size;
    float4 c = float4(src.sample(creativeSampler, uv));
    bool film = p.threshold >= 0.0f;
    float4 sum = 0.0f;
    // Golden-angle disk. Accumulate alpha separately to avoid dark fringes.
    float2 dir = float2(1.0f, 0.0f);
    for (int i = 0; i < 24; ++i) {
        float t = (float(i) + 0.5f) / 24.0f;
        float4 tap = float4(src.sample(creativeSampler, uv + dir * p.radius * sqrt(t) / size));
        if (film) tap.rgb = brightPass(tap, p.threshold);
        sum += tap * (1.0f - t);
        dir = -0.7373689f * dir + 0.6754903f * float2(-dir.y, dir.x);
    }
    if (film) {
        float3 halo = max(sum.rgb / 12.0f - brightPass(c, p.threshold), 0.0f);
        dst.write(half4(float4(c.rgb + halo * p.tint.rgb * (p.tint.a * p.strength * c.a), c.a)), gid);
    } else {
        float3 diffuse = straightRGB(sum) * (1.0f + p.warmth * float3(0.25f, 0.0f, -0.25f));
        diffuse += p.shadowLift * (1.0f - saturate(luminance(diffuse)));
        dst.write(graded(c, diffuse, p.strength), gid);
    }
}

struct PolarFold {
    float2 center;
    float angle, scale, sectors, blend;
    int mode, edge;
};

kernel void polar_fold_kernel(texture2d<half, access::sample> src [[texture(0)]],
                              texture2d<half, access::write> dst [[texture(1)]],
                              constant PolarFold &p [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    float2 size = float2(dst.get_width(), dst.get_height());
    float2 uv = (float2(gid)+0.5f) / size;
    float2 v = (uv-p.center)*size;
    float radius = length(v);
    if (p.mode == 0 && radius > 0.f) {
        float sector = 2.f*M_PI_F/p.sectors;
        float angle = atan2(v.y,v.x)-p.angle;
        angle = abs(angle-sector*round(angle/sector))+p.angle;
        v = float2(cos(angle),sin(angle))*radius/p.scale;
    } else if (p.mode == 1) {
        float2 normal = float2(cos(p.angle),sin(p.angle));
        v -= 2.f*max(dot(v,normal),0.f)*normal;
    } else if (p.mode == 2) {
        float falloff = 1.f-smoothstep(0.f,min(size.x,size.y)*p.scale,radius);
        float angle = -p.angle*falloff;
        float2 cs = float2(cos(angle),sin(angle));
        v = float2(cs.x*v.x-cs.y*v.y, dot(cs.yx,v));
    }
    half4 result = sampleWithWrap(src, creativeSampler, p.center+v/size, p.edge);
    if (p.blend < 1.f) result = mix(src.sample(creativeSampler, uv), result, half(p.blend));
    dst.write(result,gid);
}

struct GraphicInk {
    float4 tint;
    float angle, width, strength, levels, original, blend;
    int mode;
};

kernel void graphic_ink_kernel(texture2d<half, access::sample> src [[texture(0)]],
                               texture2d<half, access::write> dst [[texture(1)]],
                               constant GraphicInk &p [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    float2 size = float2(dst.get_width(),dst.get_height());
    float2 uv = (float2(gid)+0.5f)/size;
    float4 c = float4(src.sample(creativeSampler,uv));
    float3 rgb = straightRGB(c);
    if (p.mode == 0) {
        float2 offset = float2(cos(p.angle), sin(p.angle))*p.width/size;
        float3 diff = float3(src.sample(creativeSampler,uv+offset).rgb)-float3(src.sample(creativeSampler,uv-offset).rgb);
        rgb = float3(saturate(0.214f + luminance(diff)*p.strength));
    } else if (p.mode == 1) {
        float steps = p.levels-1.f;
        rgb = srgbToLinear(round(linearToSrgb(saturate(rgb))*steps)/steps) + max(rgb-1.f,0.f);
    } else {
        float edge = 0.f;
        for (int i=0; i<2; ++i) {
            float2 d = p.width*float(1+i*2)/size;
            float4 dx = float4(src.sample(creativeSampler,uv+float2(d.x,0))) - float4(src.sample(creativeSampler,uv-float2(d.x,0)));
            float4 dy = float4(src.sample(creativeSampler,uv+float2(0,d.y))) - float4(src.sample(creativeSampler,uv-float2(0,d.y)));
            edge += sqrt(dot(dx,dx)+dot(dy,dy))*(i==0 ? 0.8f : 0.2f);
        }
        rgb = rgb*p.original + p.tint.rgb*(p.tint.a*p.strength*edge);
    }
    dst.write(graded(c,rgb,p.blend),gid);
}

// Decode and rescale both NV12 planes in one pass. Match the BGRA sRGB input contract.
kernel void nv12_linear_kernel(texture2d<float,access::sample> yPlane [[texture(0)]],
                               texture2d<float,access::sample> cbcr [[texture(1)]],
                               texture2d<half,access::write> out [[texture(2)]],
                               constant float4 &p [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    float2 uv = (float2(gid)+0.5f)/float2(out.get_width(),out.get_height());
    float y = yPlane.sample(creativeSampler,uv).r*255.f;
    float2 c = cbcr.sample(creativeSampler,uv).rg*255.f-128.f;
    y = p.z > 0.f ? y/255.f : (y-16.f)/219.f;
    c /= p.z > 0.f ? 255.f : 224.f;
    float r = y+2.f*(1.f-p.x)*c.y;
    float b = y+2.f*(1.f-p.y)*c.x;
    float g = (y-p.x*r-p.y*b)/(1.f-p.x-p.y);
    out.write(half4(half3(srgbToLinear(saturate(float3(r,g,b)))),1.h),gid);
}
