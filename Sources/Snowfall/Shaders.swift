/// Metal shader source, compiled at runtime so the package needs no metallib build step.
let snowShaderSource = """
#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float2 viewSize;   // points
    float  time;
    float  scale;      // backing scale factor (Retina = 2)
    float  colWidth;
    float  columnCount;
    float  snowTop;    // height of the pile quad, points
    float  originX;    // pile's left edge, points
    float  baseY;      // surface the pile rests on, points
    float  pileWidth;
    float  pad0, pad1;
};

struct FlakeInstance {
    float x, y, size, rot, alpha, shape, soft, seed;
};

// ---------------------------------------------------------------- helpers

float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

float valueNoise(float2 p) {
    float2 i = floor(p), f = fract(p);
    float a = hash21(i), b = hash21(i + float2(1, 0));
    float c = hash21(i + float2(0, 1)), d = hash21(i + float2(1, 1));
    float2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float sdSegment(float2 p, float2 a, float2 b) {
    float2 pa = p - a, ba = b - a;
    float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
    return length(pa - ba * h);
}

float sdHexagon(float2 p, float r) {
    const float3 k = float3(-0.866025404, 0.5, 0.577350269);
    p = abs(p);
    p -= 2.0 * min(dot(k.xy, p), 0.0) * k.xy;
    p -= float2(clamp(p.x, -k.z * r, k.z * r), r);
    return length(p) * sign(p.y);
}

// ---------------------------------------------------------------- flakes

struct FlakeOut {
    float4 position [[position]];
    float2 uv;
    float  alpha;
    float  shape;
    float  soft;
    float  seed;
    float  pxRadius;
};

vertex FlakeOut flakeVertex(uint vid [[vertex_id]],
                            uint iid [[instance_id]],
                            const device FlakeInstance* inst [[buffer(0)]],
                            constant Uniforms& u [[buffer(1)]]) {
    FlakeInstance f = inst[iid];
    float2 corner = float2((vid & 1) ? 1.0 : -1.0, (vid & 2) ? 1.0 : -1.0);
    float pad = (f.shape > 2.5 && f.shape < 3.5) ? 1.15 : (f.shape > 4.5 ? 1.1 : 1.7);
    float2 local = corner * f.size * pad;
    float c = cos(f.rot), s = sin(f.rot);
    float2 p = float2(f.x, f.y) + float2(local.x * c - local.y * s, local.x * s + local.y * c);
    FlakeOut o;
    o.position = float4(p / u.viewSize * 2.0 - 1.0, 0.0, 1.0);
    o.uv = corner * pad;
    o.alpha = f.alpha;
    o.shape = f.shape;
    o.soft = f.soft;
    o.seed = f.seed;
    o.pxRadius = max(f.size * u.scale, 0.5);
    return o;
}

float dendrite(float2 uv, float seed, float aa) {
    float r = length(uv);
    float th = atan2(uv.y, uv.x);
    const float sector = M_PI_F / 3.0;
    float a = fmod(th + 4.0 * M_PI_F, sector) - sector * 0.5;
    float2 q = r * float2(cos(a), abs(sin(a)));
    float2 dir = float2(0.5, 0.8660254);
    float j = seed * 0.12;
    float d = sdSegment(q, float2(0.0), float2(0.95, 0.0));
    d = min(d, sdSegment(q, float2(0.30 + j, 0.0), float2(0.30 + j, 0.0) + (0.16 + j) * dir));
    d = min(d, sdSegment(q, float2(0.52 + j, 0.0), float2(0.52 + j, 0.0) + (0.26 - j) * dir));
    d = min(d, sdSegment(q, float2(0.74, 0.0), float2(0.74, 0.0) + 0.15 * dir));
    float w = mix(0.10, 0.045, clamp(r, 0.0, 1.0));
    float arms = smoothstep(w + aa, w - aa, d);
    float core = smoothstep(0.2 + aa, 0.2 - aa, sdHexagon(uv, 0.17) + 0.2);
    return max(arms, core);
}

float plate(float2 uv, float seed, float aa) {
    float r = length(uv);
    float hex = sdHexagon(float2(uv.y, uv.x), 0.72);
    float fill = smoothstep(aa, -aa, hex);
    float rim = smoothstep(0.07 + aa, 0.0, abs(hex + 0.04));
    float th = atan2(uv.y, uv.x);
    const float sector = M_PI_F / 3.0;
    float a = fmod(th + 4.0 * M_PI_F, sector) - sector * 0.5;
    float2 q = r * float2(cos(a), abs(sin(a)));
    float ridge = smoothstep(0.04 + aa, 0.0, abs(q.y)) * step(r, 0.72);
    float inner = smoothstep(aa, -aa, sdHexagon(float2(uv.y, uv.x), 0.34 + seed * 0.08));
    return fill * (0.42 + 0.25 * inner) + max(rim, ridge) * 0.6 * fill;
}

// A red snow shovel: blade at the bottom (uv.y < -0.25), wooden shaft, black D-grip.
// `load` (0…1) is how much snow sits on the blade. Returns premultiplied colour.
float4 shovel(float2 uv, float load, float px, float time) {
    float aa = 1.5 * px;
    float4 col = float4(0.0);

    // Soft drop shadow.
    float2 su = uv - float2(0.06, -0.06);
    float sBlade = sdSegment(su, float2(0.0, -0.95), float2(0.0, -0.3)) - 0.28;
    float sShaft = sdSegment(su, float2(0.0, -0.3), float2(0.0, 0.78)) - 0.05;
    float sd = min(sBlade, sShaft);
    float shadowA = (1.0 - smoothstep(-0.02, 0.18, sd)) * 0.28;
    col = float4(0.0, 0.0, 0.0, shadowA);

    // Shaft (wood with grain).
    float dShaft = sdSegment(uv, float2(0.0, -0.32), float2(0.0, 0.76)) - 0.045;
    float shaftA = smoothstep(aa, -aa, dShaft);
    float grain = 0.5 + 0.5 * sin(uv.y * 60.0 + sin(uv.x * 80.0) * 2.0);
    float3 wood = mix(float3(0.50, 0.31, 0.16), float3(0.68, 0.45, 0.25), grain);
    wood *= 0.8 + 0.35 * smoothstep(0.045, -0.02, uv.x);   // rounded highlight
    col = mix(col, float4(wood, 1.0), shaftA);

    // D-grip.
    float2 g = uv - float2(0.0, 0.86);
    float ring = abs(length(g * float2(1.0, 1.25)) - 0.13) - 0.035;
    float bar = sdSegment(uv, float2(-0.13, 0.93), float2(0.13, 0.93)) - 0.04;
    float collar = sdSegment(uv, float2(0.0, 0.72), float2(0.0, 0.78)) - 0.06;
    float dGrip = min(min(ring, bar), collar);
    float gripA = smoothstep(aa, -aa, dGrip);
    float3 grip = float3(0.10, 0.10, 0.11) + 0.18 * smoothstep(0.03, -0.03, uv.x + 0.04);
    col = mix(col, float4(grip, 1.0), gripA);

    // Blade: trapezoid scoop, wider at the bottom, rounded corners.
    float y = uv.y;
    float t = clamp((y + 1.0) / 0.72, 0.0, 1.0);        // 0 at the bottom edge, 1 at the top
    float halfW = mix(0.42, 0.24, t);
    float dBlade = max(abs(uv.x) - halfW, max(-(y + 0.98), y + 0.26));
    dBlade = max(dBlade, -1e3) ;
    float bladeA = smoothstep(aa, -aa, dBlade - 0.0);
    float3 red = float3(0.80, 0.10, 0.09);
    float3 blade = red * (0.75 + 0.45 * smoothstep(0.42, -0.1, uv.x));  // lit from the left
    // Ribs and the metal wear strip on the bottom edge.
    float rib = smoothstep(0.02, 0.0, abs(abs(uv.x) - halfW * 0.45)) * step(y, -0.35) * step(-0.9, y);
    blade *= 1.0 - 0.25 * rib;
    float strip = smoothstep(-0.88, -0.91, y);
    blade = mix(blade, float3(0.78, 0.80, 0.83) * (0.8 + 0.3 * smoothstep(0.4, -0.4, uv.x)), strip);
    // Socket where the shaft meets the blade.
    float socket = smoothstep(aa, -aa, sdSegment(uv, float2(0.0, -0.36), float2(0.0, -0.2)) - 0.07);
    blade = mix(blade, float3(0.15, 0.15, 0.16), socket * 0.9);
    // Outline.
    float edge = smoothstep(2.5 * px, 0.0, abs(dBlade));
    blade = mix(blade, float3(0.35, 0.03, 0.03), edge * 0.6);

    // Snow load on the blade.
    float loadTop = mix(-0.98, -0.45, load) + 0.05 * sin(uv.x * 14.0 + 1.3) + 0.03 * sin(uv.x * 37.0);
    float snowA = smoothstep(aa, -aa, y - loadTop) * step(0.02, load);
    float3 snow = float3(0.96, 0.975, 1.0) * (0.85 + 0.15 * smoothstep(loadTop - 0.25, loadTop, y));
    float sparkle = step(0.985, fract(sin(dot(floor(uv * 40.0), float2(12.9898, 78.233))) * 43758.5453));
    snow += sparkle * 0.3 * (0.5 + 0.5 * sin(time * 4.0 + uv.x * 30.0));
    blade = mix(blade, snow, snowA);

    col = mix(col, float4(blade, 1.0), bladeA);
    // Premultiply.
    return float4(col.rgb * col.a, col.a);
}

fragment float4 flakeFragment(FlakeOut in [[stage_in]], constant Uniforms& u [[buffer(1)]]) {
    float2 uv = in.uv;
    float r = length(uv);
    float aa = 1.4 / in.pxRadius + in.soft * 0.35;
    float a = 0.0;
    int shape = int(in.shape + 0.5);

    if (shape == 6) {
        // Golden four-point sparkle from the sleigh's trail.
        float2 q = abs(uv);
        float star = max(smoothstep(0.16, 0.0, q.y) * smoothstep(1.0, 0.0, q.x),
                         smoothstep(0.16, 0.0, q.x) * smoothstep(1.0, 0.0, q.y));
        float core = exp(-r * r * 9.0);
        float glow = exp(-r * r * 2.2) * 0.35;
        float a6 = clamp(star + core + glow, 0.0, 1.0);
        float3 gold = mix(float3(1.0, 0.80, 0.38), float3(1.0, 0.97, 0.88), clamp(core + in.seed * 0.5, 0.0, 1.0));
        return float4(gold * a6, a6) * in.alpha;
    }

    if (shape == 5) {
        return shovel(uv, in.soft, 1.0 / in.pxRadius, u.time);
    }

    if (shape == 3) {
        // Brush ring: white with a dark outline so it reads on any background.
        float d = abs(r - 0.93);
        float px = 1.0 / in.pxRadius;
        float ring = smoothstep(2.2 * px, 0.6 * px, d);
        float outline = smoothstep(3.6 * px, 2.0 * px, d) * (1.0 - ring);
        float fill = smoothstep(0.93, 0.9, r) * 0.07;
        float3 col = float3(1.0) * (ring * 0.9 + fill) ;
        float alpha = ring * 0.9 + outline * 0.35 + fill;
        return float4(col, alpha) * in.alpha;
    }

    if (shape == 0) {
        float wobble = 1.0 + 0.13 * sin(atan2(uv.y, uv.x) * 5.0 + in.seed * 40.0) * (1.0 - in.soft);
        float rr = r * wobble;
        float sharp = mix(5.5, 2.2, in.soft);
        a = exp(-rr * rr * sharp) * smoothstep(1.6, 1.0, rr);
        a = min(1.0, a * 1.25);
    } else if (shape == 1) {
        a = dendrite(uv, in.seed, aa);
        a = max(a, 0.35 * exp(-r * r * 6.0));
    } else if (shape == 2) {
        a = plate(uv, in.seed, aa);
        a = max(a, 0.25 * exp(-r * r * 5.0));
    } else {
        float d = sdSegment(uv, float2(-0.5, 0.0), float2(0.5, 0.0));
        a = smoothstep(0.2 + aa, 0.2 - aa, d) * 0.85;
        a = max(a, 0.25 * exp(-d * d * 30.0));
    }

    // Faint cool shadow/halo keeps flakes readable over white windows.
    float shadow = exp(-r * r * 1.4) * 0.17 * (1.0 - 0.6 * in.soft);
    float3 snow = float3(0.965, 0.98, 1.0);
    // Occasional glint on crystal shapes.
    if (shape == 1 || shape == 2) {
        float glint = pow(0.5 + 0.5 * sin(u.time * 2.3 + in.seed * 60.0), 24.0);
        snow += glint * 0.25;
    }
    float3 shadowCol = float3(0.30, 0.38, 0.50);
    float alpha = a + shadow * (1.0 - a);
    float3 col = snow * a + shadowCol * shadow * (1.0 - a);
    return float4(col, alpha) * in.alpha;
}

// ---------------------------------------------------------------- sprites (Santa)

struct SpriteInstance {
    float x, y, w, h, rot, cell, flip, alpha, r, g, b, cells;
};

struct SpriteOut {
    float4 position [[position]];
    float2 uv;
    float  alpha;
    float3 tint;
};

vertex SpriteOut spriteVertex(uint vid [[vertex_id]],
                              uint iid [[instance_id]],
                              const device SpriteInstance* inst [[buffer(0)]],
                              constant Uniforms& u [[buffer(1)]]) {
    SpriteInstance s = inst[iid];
    float2 corner = float2((vid & 1) ? 1.0 : -1.0, (vid & 2) ? 1.0 : -1.0);
    float2 local = corner * float2(s.w, s.h) * 0.5;
    float c = cos(s.rot), sn = sin(s.rot);
    float2 p = float2(s.x, s.y) + float2(local.x * c - local.y * sn, local.x * sn + local.y * c);
    SpriteOut o;
    o.position = float4(p / u.viewSize * 2.0 - 1.0, 0.0, 1.0);
    float uu = corner.x * s.flip * 0.5 + 0.5;
    // Inset slightly so mip levels don't bleed between atlas cells.
    uu = mix(0.004, 0.996, uu);
    o.uv = float2((s.cell + uu) / s.cells, 1.0 - (corner.y * 0.5 + 0.5));
    o.alpha = s.alpha;
    o.tint = float3(s.r, s.g, s.b);
    return o;
}

fragment float4 spriteFragment(SpriteOut in [[stage_in]],
                               texture2d<float> atlas [[texture(0)]],
                               sampler smp [[sampler(0)]]) {
    float4 c = atlas.sample(smp, in.uv);   // premultiplied
    return float4(c.rgb * in.tint, c.a) * in.alpha;
}

// ---------------------------------------------------------------- ground

struct GroundOut {
    float4 position [[position]];
    float2 p;      // display points
    float2 local;  // points relative to the pile's origin
};

vertex GroundOut groundVertex(uint vid [[vertex_id]], constant Uniforms& u [[buffer(1)]]) {
    float2 corner = float2((vid & 1) ? 1.0 : 0.0, (vid & 2) ? 1.0 : 0.0);
    float2 local = corner * float2(u.pileWidth, u.snowTop);
    float2 p = local + float2(u.originX, u.baseY);
    GroundOut o;
    o.position = float4(p / u.viewSize * 2.0 - 1.0, 0.0, 1.0);
    o.p = p;
    o.local = local;
    return o;
}

float sampleHeight(const device float* h, constant Uniforms& u, float x) {
    float c = clamp(x / u.colWidth, 0.0, u.columnCount - 1.001);
    int i = int(c);
    float f = c - float(i);
    // Cubic Hermite (Catmull-Rom) for a soft, rounded surface.
    int n = int(u.columnCount);
    float p0 = h[max(i - 1, 0)], p1 = h[i], p2 = h[min(i + 1, n - 1)], p3 = h[min(i + 2, n - 1)];
    float f2 = f * f, f3 = f2 * f;
    return 0.5 * ((2.0 * p1) + (-p0 + p2) * f + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * f2 + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * f3);
}

fragment float4 groundFragment(GroundOut in [[stage_in]],
                               const device float* heights [[buffer(0)]],
                               constant Uniforms& u [[buffer(1)]]) {
    float x = in.local.x, y = in.local.y;
    float H = sampleHeight(heights, u, x);
    if (H < 0.15) discard_fragment();

    // Powdery, slightly fuzzy top edge.
    float fuzz = (valueNoise(float2(x * 0.7, y * 0.7)) - 0.5) * 0.9 + (valueNoise(float2(x * 2.3, u.time * 0.2)) - 0.5) * 0.35;
    float d = H - y + fuzz;
    float px = 1.0 / u.scale;

    float Hl = sampleHeight(heights, u, x - 3.0);
    float Hr = sampleHeight(heights, u, x + 3.0);
    float slope = (Hr - Hl) / 6.0;
    float curvature = (Hl + Hr - 2.0 * H);

    // Top-left key light on the surface normal.
    float2 n = normalize(float2(-slope, 1.0));
    float2 L = normalize(float2(-0.45, 1.0));
    float lambert = clamp(dot(n, L), 0.0, 1.0);

    float surface = exp(-max(d, 0.0) / 6.0);     // 1 at the surface, fades with depth
    float3 topCol  = float3(0.985, 0.99, 1.0);
    float3 deepCol = float3(0.78, 0.85, 0.95);   // subsurface blue
    float3 col = mix(deepCol, topCol, exp(-max(d, 0.0) / 38.0));
    col *= 0.86 + 0.14 * mix(1.0, lambert, surface);
    // Valleys and grooves sit in soft shadow.
    col -= surface * clamp(-curvature * 0.08, 0.0, 0.10) * float3(0.9, 0.7, 0.4);
    col += surface * clamp(curvature * 0.05, 0.0, 0.05);
    // Bright compacted rim right at the surface.
    col += 0.06 * exp(-max(d, 0.0) / 1.2);

    // Fine crystalline grain.
    float grain = valueNoise(in.p * 1.3) * 0.5 + valueNoise(in.p * 0.35) * 0.5;
    col *= 0.965 + 0.05 * grain;

    // Sparkles near the surface.
    float2 cell = floor(in.p * u.scale / 2.5);
    float hsh = hash21(cell);
    if (hsh > 0.9965 && d < 22.0) {
        float tw = pow(0.5 + 0.5 * sin(u.time * (2.0 + hsh * 3.0) + hsh * 80.0), 12.0);
        col += tw * 0.6 * float3(0.9, 0.95, 1.0);
    }
    // Thin, melting snow turns grey-blue and slushy.
    float3 slush = float3(0.80, 0.86, 0.93);
    col = mix(slush, col, smoothstep(1.0, 9.0, H));
    col = min(col, float3(1.0));

    float body = smoothstep(-1.2 * px, 1.2 * px, d) * 0.97;
    // Where it is very thin it breaks into patches and becomes see-through.
    float patch = valueNoise(float2(x * 0.06, y * 0.25)) * 0.7 + valueNoise(float2(x * 0.21, y * 0.6)) * 0.3;
    body *= smoothstep(0.0, 1.0, (H - patch * 4.0) / 2.5) * mix(0.75, 1.0, smoothstep(2.0, 8.0, H));
    // Soft contact shadow just above the surface for contrast on light backgrounds.
    float halo = (1.0 - body) * smoothstep(-4.0, 0.0, d) * 0.13;
    float3 haloCol = float3(0.25, 0.32, 0.45);
    float alpha = body + halo;
    return float4(col * body + haloCol * halo, alpha);
}
"""
