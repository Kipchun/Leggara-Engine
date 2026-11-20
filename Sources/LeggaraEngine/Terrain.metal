#include <metal_stdlib>
using namespace metal;

// --- Sky lookup (shared with Sky.metal): radiance of the sky in a direction, from the sky view table.
constexpr sampler skySampler(filter::linear, s_address::repeat, t_address::clamp_to_edge);

static float3 sampleSky(float3 dir, float3 sunDir, texture2d<float> skyView) {
    float lat = asin(clamp(dir.y, -1.0f, 1.0f));
    float az = atan2(dir.z, dir.x);   // absolute compass direction (sun and moon both light the table)
    float v = 0.5f + 0.5f * sign(lat) * sqrt(abs(lat) / (0.5f * M_PI_F));
    return skyView.sample(skySampler, float2(az / (2.0f * M_PI_F), v)).rgb;
}

// Colors are picked as they look on screen (sRGB); lighting needs them in linear light.
static float3 srgbToLinear(float3 c) { return pow(c, 2.2f); }

// --- Object shadows (trees and grass) from the cascaded shadow map -------------
struct ShadowUniforms {
    float4x4 cascades[3];   // world -> sun clip space, nearest cascade first
    float4 splits;          // xyz: far distance of each cascade (m)
    float4 texel;           // xyz: world size of one shadow texel in each cascade (m)
};

constexpr sampler shadowCompareSampler(filter::linear, address::clamp_to_edge, compare_func::less_equal);

// 1 = lit, 0 = in a tree's or grass blade's shadow. `dist` is the distance from the camera.
static float objectShadow(float3 p, float3 n, float dist, constant ShadowUniforms &s, depth2d_array<float> map) {
    uint c = dist < s.splits.x ? 0u : (dist < s.splits.y ? 1u : 2u);
    if (dist > s.splits.z) return 1.0f;
    float texel = s.texel[c];
    float3 q = p + n * texel * 1.5f;   // nudge along the normal so surfaces don't shadow themselves
    float4 lp = s.cascades[c] * float4(q, 1.0f);
    float2 uv = float2(lp.x * 0.5f + 0.5f, 0.5f - lp.y * 0.5f);
    float z = lp.z - 0.0004f;
    // 4 filtered comparisons half a texel apart: together they cover a 4×4 texel area (soft edges).
    float2 ts = 0.5f / float2(map.get_width(), map.get_height());
    float shadow = 0.25f * (map.sample_compare(shadowCompareSampler, uv + float2(-ts.x, -ts.y), c, z)
                          + map.sample_compare(shadowCompareSampler, uv + float2( ts.x, -ts.y), c, z)
                          + map.sample_compare(shadowCompareSampler, uv + float2(-ts.x,  ts.y), c, z)
                          + map.sample_compare(shadowCompareSampler, uv + float2( ts.x,  ts.y), c, z));
    // Fade out towards the end of the last cascade instead of stopping at a line.
    return mix(shadow, 1.0f, smoothstep(s.splits.z * 0.8f, s.splits.z, dist));
}

// --- Terrain shadow lookup (built once by terrain_lighting in Terrain.metal).
// r: shadow height, g: distance to the shadow caster, b: ambient occlusion.
constexpr sampler terrainLightingSampler(filter::linear, address::clamp_to_edge);

// How much the terrain lets the sun reach point p (ground or air): 0 in a mountain's shadow, 1 in sun.
static float terrainSunVisibility(float3 p, float halfSize, float cell, texture2d<float> lighting) {
    float2 uv = ((p.xz + halfSize) / cell + 0.5f) / float(lighting.get_width());
    if (any(uv < 0.0f) || any(uv > 1.0f)) return 1.0f;
    float2 sh = lighting.sample(terrainLightingSampler, uv).rg;
    float penumbra = 1.0f + sh.y * 0.03f;   // softer the further away the mountain casting it is
    return saturate((p.y - sh.x) / penumbra + 0.5f);
}

// ===========================================================================
// Terrain lighting (runs once per sun direction)
//  r: shadow height. A point at this XZ that is higher than this sees the sun past the
//     mountains; a point below is in shadow. Works for the ground and for the air above it,
//     so the same texture gives ground shadows and shadowed light shafts.
//  g: distance to the terrain casting that shadow (used to widen the penumbra).
//  b: ambient occlusion: fraction of the sky not hidden by the surrounding terrain.
// ===========================================================================

static float heightAt(texture2d<float, access::read> hm, float2 g) {
    float last = float(hm.get_width() - 1);
    g = clamp(g, 0.0f, last - 0.001f);
    uint2 i = uint2(floor(g));
    float2 f = g - floor(g);
    float h00 = hm.read(i).r, h10 = hm.read(i + uint2(1, 0)).r;
    float h01 = hm.read(i + uint2(0, 1)).r, h11 = hm.read(i + uint2(1, 1)).r;
    return mix(mix(h00, h10, f.x), mix(h01, h11, f.x), f.y);
}

kernel void terrain_lighting(texture2d<float, access::read> heightMap [[texture(0)]],
                             texture2d<float, access::write> out [[texture(1)]],
                             texture2d<float, access::read> previous [[texture(2)]],
                             constant float4 &sun [[buffer(0)]],   // xyz: towards the light, w: meters per cell
                             constant uint4 &job [[buffer(1)]],    // x: first row, y: 1 = also compute AO
                             uint2 tid [[thread_position_in_grid]]) {
    // Re-bakes run a slice of rows per frame; AO doesn't depend on the light, so those just copy it.
    uint2 gid = uint2(tid.x, tid.y + job.x);
    uint n = heightMap.get_width();
    if (gid.x >= n || gid.y >= n) return;
    float cell = sun.w;
    float2 g = float2(gid);
    float h0 = heightMap.read(gid).r;

    // Shadow height: walk towards the sun. At horizontal distance t, terrain of height h
    // blocks every point here lower than h - t·rise (rise = how fast the sun ray climbs).
    float3 L = normalize(sun.xyz);
    float horizontal = length(L.xz);
    float shadowHeight = -1e4f, occluder = 0.0f;
    if (horizontal > 1e-4f) {
        float2 stepDir = L.xz / horizontal;
        float rise = L.y / horizontal;
        float t = 1.0f;
        for (int i = 0; i < 96; i++) {
            float2 q = g + stepDir * (t / cell);
            if (any(q < 0.0f) || any(q > float(n - 1))) break;
            float needed = heightAt(heightMap, q) - t * rise;
            if (needed > shadowHeight) { shadowHeight = needed; occluder = t; }
            t += max(1.0f, t * 0.06f);   // fine steps nearby, coarser further out (~1.5 km reach)
        }
    }

    if (job.y == 0u) {
        out.write(float4(shadowHeight, occluder, previous.read(gid).b, 1.0f), gid);
        return;
    }

    // Ambient occlusion: in 16 directions, find how high the horizon rises within ~80 m.
    float visibleSky = 0.0f;
    for (int d = 0; d < 16; d++) {
        float a = (float(d) + 0.5f) * (2.0f * M_PI_F / 16.0f);
        float2 dir = float2(cos(a), sin(a));
        float maxSlope = 0.0f;
        float r = 2.0f;
        for (int s = 0; s < 10; s++) {
            maxSlope = max(maxSlope, (heightAt(heightMap, g + dir * (r / cell)) - h0) / r);
            r *= 1.5f;
        }
        visibleSky += 1.0f - maxSlope / sqrt(1.0f + maxSlope * maxSlope);   // 1 - sin(horizon angle)
    }
    out.write(float4(shadowHeight, occluder, visibleSky / 16.0f, 1.0f), gid);
}

struct TerrainUniforms {
    float4x4 viewProjection;
    float4 cameraPosition;
    float4 lightDirection;   // direction towards the sun
    float4 params;           // x: vertices per side, y: meters per cell, z: water level, w: cloud shadow map half extent
    float4 sunColor;         // rgb: sunlight reaching the ground (HDR, linear)
    float4 weather;          // x: wetness, y: sun scale, z: ambient scale, w: haze density
    float4 flash;            // xyz: lightning position, w: flash intensity
};

// ---------------------------------------------------------------------------
// Noise
// ---------------------------------------------------------------------------

// Pseudo-random unit gradient for an integer lattice cell.
static float2 gradient(int2 cell) {
    uint2 q = as_type<uint2>(cell) * uint2(1597334673u, 3812015801u);
    uint n = (q.x ^ q.y) * 1597334673u;
    float angle = float(n) * (2.0f * M_PI_F / 4294967296.0f);
    return float2(cos(angle), sin(angle));
}

// 2D gradient (Perlin-style) noise, roughly in -0.7...0.7.
static float gradientNoise(float2 p) {
    float2 i = floor(p);
    float2 f = p - i;
    float2 u = f * f * f * (f * (f * 6.0f - 15.0f) + 10.0f);
    int2 c = int2(i);
    float a = dot(gradient(c),               f);
    float b = dot(gradient(c + int2(1, 0)),  f - float2(1, 0));
    float d = dot(gradient(c + int2(0, 1)),  f - float2(0, 1));
    float e = dot(gradient(c + int2(1, 1)),  f - float2(1, 1));
    return mix(mix(a, b, u.x), mix(d, e, u.x), u.y);
}

constant float2x2 octaveRotation = float2x2(float2(0.8f, 0.6f), float2(-0.6f, 0.8f));

// Fractal Brownian motion: layered noise for rolling hills.
static float fbm(float2 p, int octaves) {
    float sum = 0.0f, amp = 0.5f;
    for (int i = 0; i < octaves; i++) {
        sum += amp * gradientNoise(p);
        p = octaveRotation * p * 2.0f + float2(13.7f, 7.3f);
        amp *= 0.5f;
    }
    return sum;
}

// Ridged noise: sharp crests for mountain ranges, roughly 0...1.
static float ridged(float2 p, int octaves) {
    float sum = 0.0f, amp = 0.5f, prev = 1.0f;
    for (int i = 0; i < octaves; i++) {
        float n = 1.0f - abs(gradientNoise(p));
        n *= n;
        sum += n * amp * prev;
        prev = n;
        p = octaveRotation * p * 2.0f + float2(5.1f, 19.3f);
        amp *= 0.5f;
    }
    return sum;
}

// Terrain height in meters at a world-space XZ position.
static float terrainHeight(float2 xz) {
    float2 p = xz * 0.0025f;                                    // ~400 m base features
    float hills = fbm(p, 6);
    float mountainMask = smoothstep(0.0f, 0.35f, fbm(p * 0.5f + float2(31.4f, 47.2f), 3));
    float mountains = ridged(p * 1.5f, 6);
    return 30.0f + hills * 70.0f + mountains * mountainMask * 300.0f;
}

// ---------------------------------------------------------------------------
// Heightmap generation (runs once at startup)
// ---------------------------------------------------------------------------

kernel void generate_heightmap(texture2d<float, access::write> heightMap [[texture(0)]],
                               constant float2 &layout [[buffer(0)]],   // x: meters per cell, y: half size
                               uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= heightMap.get_width() || gid.y >= heightMap.get_height()) return;
    float2 xz = float2(gid) * layout.x - layout.y;
    heightMap.write(float4(terrainHeight(xz)), gid);
}

// ---------------------------------------------------------------------------
// Rendering
// ---------------------------------------------------------------------------

struct TerrainOut {
    float4 position [[position]];
    float3 worldPos;
    float3 normal;
    float height;     // ground height (m)
};

vertex TerrainOut terrain_vertex(uint vid [[vertex_id]],
                                 texture2d<float, access::read> heightMap [[texture(0)]],
                                 constant TerrainUniforms &u [[buffer(1)]]) {
    uint side = uint(u.params.x);
    float cell = u.params.y;
    // The index buffer holds grid indices, so the vertex id gives the grid cell.
    uint2 g = uint2(vid % side, vid / side);
    uint last = side - 1;

    float h  = heightMap.read(g).r;
    float hl = heightMap.read(uint2(uint(max(int(g.x) - 1, 0)), g.y)).r;
    float hr = heightMap.read(uint2(min(g.x + 1, last), g.y)).r;
    float hd = heightMap.read(uint2(g.x, uint(max(int(g.y) - 1, 0)))).r;
    float hu = heightMap.read(uint2(g.x, min(g.y + 1, last))).r;

    // Normal from central differences of the heightmap.
    float3 normal = normalize(float3(hl - hr, 2.0f * cell, hd - hu));

    float halfSize = float(last) * cell * 0.5f;
    float3 world = float3(float(g.x) * cell - halfSize, h, float(g.y) * cell - halfSize);

    TerrainOut out;
    out.position = u.viewProjection * float4(world, 1.0f);
    out.worldPos = world;
    out.normal = normal;
    out.height = h;
    return out;
}

// ===========================================================================
// Materials
// ===========================================================================

constexpr sampler materialSampler(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(4));
constexpr sampler macroSampler(filter::linear, address::repeat);

// Number of material layers: grass, rock, sand, dirt, snow, wet sand.
#define MATERIAL_COUNT 6
// World size (m) of one repeat of each material.
constant float materialScale[MATERIAL_COUNT] = { 3.0f, 8.0f, 3.0f, 3.5f, 5.0f, 3.0f };
// Pushes each material's roughness towards fully matte. The grass texture is a photographed lawn
// and fairly shiny (~0.55), but here it's ground seen between grass blades, which should be dull:
// at its own roughness it picks up a pale sky sheen at grazing angles.
constant float roughnessBias[MATERIAL_COUNT] = { 0.6f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f };

struct Material {
    float3 albedo;    // linear
    float2 bump;      // slope of the surface detail along the two texture axes
    float roughness;
    float height;     // 0...1, for blending between materials
};

static Material readMaterial(texture2d_array<float> albedoTex, texture2d_array<float> surfaceTex,
                             float2 uv, uint layer) {
    float4 a = albedoTex.sample(materialSampler, uv, layer);
    float4 s = surfaceTex.sample(materialSampler, uv, layer);
    Material m;
    // Alpha holds the texture's ambient occlusion (1 for procedural layers). Only partly applied:
    // the terrain already gets large-scale occlusion, and full AO would also darken direct sun.
    m.albedo = srgbToLinear(a.rgb) * mix(1.0f, a.a, 0.7f);
    m.bump = s.xy * 2.0f - 1.0f;
    m.roughness = mix(s.z, 1.0f, roughnessBias[layer]);
    m.height = s.w;
    return m;
}

static Material mixMaterial(Material a, Material b, float t) {
    Material m;
    m.albedo = mix(a.albedo, b.albedo, t);
    m.bump = mix(a.bump, b.bump, t);
    m.roughness = mix(a.roughness, b.roughness, t);
    m.height = mix(a.height, b.height, t);
    return m;
}

// Top-down material lookup that doesn't visibly repeat: two lookups at unrelated scales and
// angles, cross-faded by slow, large-scale noise.
static Material untiledMaterial(texture2d_array<float> albedoTex, texture2d_array<float> surfaceTex,
                                float2 xz, uint layer, float blend) {
    float scale = materialScale[layer];
    Material a, b;
    // Only read the lookup(s) actually needed: the blend is fully one way over most of the terrain.
    if (blend < 0.99f) a = readMaterial(albedoTex, surfaceTex, xz / scale, layer);
    if (blend > 0.01f) {
        float2 r = float2(xz.x * 0.8f - xz.y * 0.6f, xz.x * 0.6f + xz.y * 0.8f);   // rotated ~37°
        b = readMaterial(albedoTex, surfaceTex, r / (scale * 2.37f) + 0.31f, layer);
        b.bump = float2(b.bump.x * 0.8f + b.bump.y * 0.6f, -b.bump.x * 0.6f + b.bump.y * 0.8f);   // rotate back
    }
    if (blend <= 0.01f) return a;
    if (blend >= 0.99f) return b;
    return mixMaterial(a, b, blend);
}

// Projected from three directions (triplanar), so steep cliffs don't show stretched texture.
// The bump is returned already as a world-space normal offset (in .bump3).
struct Triplanar { Material m; float3 bump3; };

static Triplanar triplanarMaterial(texture2d_array<float> albedoTex, texture2d_array<float> surfaceTex,
                                   float3 p, float3 n, uint layer) {
    float scale = materialScale[layer];
    float3 w = pow(abs(n), 4.0f);
    w /= (w.x + w.y + w.z);
    Material mx = readMaterial(albedoTex, surfaceTex, p.zy / scale, layer);
    Material my = readMaterial(albedoTex, surfaceTex, p.xz / scale, layer);
    Material mz = readMaterial(albedoTex, surfaceTex, p.xy / scale, layer);
    Triplanar t;
    t.m.albedo = mx.albedo * w.x + my.albedo * w.y + mz.albedo * w.z;
    t.m.roughness = mx.roughness * w.x + my.roughness * w.y + mz.roughness * w.z;
    t.m.height = mx.height * w.x + my.height * w.y + mz.height * w.z;
    t.m.bump = float2(0.0f);
    t.bump3 = float3(0.0f, mx.bump.y, mx.bump.x) * w.x
            + float3(my.bump.x, 0.0f, my.bump.y) * w.y
            + float3(mz.bump.x, mz.bump.y, 0.0f) * w.z;
    return t;
}

// Where forests grow. Must match forestDensity in Vegetation.metal (which places the trees).
static float forestDensity(float h, float slope, float water, float2 xz, texture3d<float> noise) {
    float band = smoothstep(35.0f, 60.0f, h) * (1.0f - smoothstep(100.0f, 125.0f, h));
    float flat = 1.0f - smoothstep(0.12f, 0.25f, slope);
    float dry = smoothstep(water + 5.0f, water + 9.0f, h);
    float n = saturate((noise.sample(macroSampler, float3(xz / 180.0f, 0.83f)).r - 0.62f) / 0.33f);
    return band * flat * dry * smoothstep(0.35f, 0.55f, n);
}

// GGX / Smith specular (the standard microfacet model): how much sunlight a surface of a
// given roughness reflects towards the viewer.
static float3 specularGGX(float3 n, float3 v, float3 l, float roughness, float3 F0) {
    float3 h = normalize(v + l);
    float NdotH = saturate(dot(n, h)), NdotV = max(dot(n, v), 1e-3f), NdotL = saturate(dot(n, l));
    float VdotH = saturate(dot(v, h));
    float a = roughness * roughness, a2 = a * a;
    float d = NdotH * NdotH * (a2 - 1.0f) + 1.0f;
    float D = a2 / (M_PI_F * d * d);
    float k = (roughness + 1.0f) * (roughness + 1.0f) / 8.0f;
    float G = NdotV / (NdotV * (1.0f - k) + k) * NdotL / (NdotL * (1.0f - k) + k);
    float3 F = F0 + (1.0f - F0) * pow(1.0f - VdotH, 5.0f);
    return D * G * F / (4.0f * NdotV);   // the usual ÷ NdotL cancels with the × NdotL of the light
}

fragment float4 terrain_fragment(TerrainOut in [[stage_in]],
                                 constant TerrainUniforms &u [[buffer(1)]],
                                 texture2d<float> cloudShadow [[texture(0)]],
                                 texture2d<float> skyView [[texture(1)]],
                                 texture2d<float> terrainLighting [[texture(2)]],
                                 texture2d_array<float> materialAlbedo [[texture(3)]],
                                 texture2d_array<float> materialSurface [[texture(4)]],
                                 texture3d<float> noise [[texture(5)]],
                                 depth2d_array<float> shadowMap [[texture(6)]],
                                 constant ShadowUniforms &shadows [[buffer(2)]]) {
    float water = u.params.z;
    float h = in.height;
    float3 p = in.worldPos;
    float3 n = normalize(in.normal);
    float slope = 1.0f - n.y;   // 0 = flat, 1 = vertical (30° ≈ 0.13, 45° ≈ 0.29, 60° = 0.5)
    float3 L = normalize(u.lightDirection.xyz);
    float3 toCamera = u.cameraPosition.xyz - p;
    float dist = length(toCamera);
    float3 V = toCamera / dist;
    float wetness = u.weather.x;

    // Large-scale variation (tens to hundreds of meters), used to break up repetition.
    float macro = noise.sample(macroSampler, float3(p.xz / 230.0f, 0.37f)).r;
    float macro2 = noise.sample(macroSampler, float3(p.xz / 61.0f, 0.71f)).r;
    float tileBlend = smoothstep(0.55f, 0.85f, macro2);

    // Lake bed more than ~1.5 m down: the water above blurs and tints it so much that texture
    // detail can't be seen. Skip the materials there (a big saving, since water covers lots of screen).
    bool deepBed = h < water - 1.5f;

    // --- Where each material goes (same rules as before: height bands and slope) ---
    float wRock = smoothstep(0.18f, 0.33f, slope + (macro - 0.75f) * 0.15f);
    float wSnow = smoothstep(130.0f, 155.0f, h) * (1.0f - smoothstep(0.35f, 0.50f, slope));
    float wSand = 1.0f - smoothstep(water + 1.0f, water + 4.0f, h + (macro2 - 0.75f) * 3.0f);
    // Dirt where grass gives way to rock, and silt on the lake bed.
    // (Patchy, so it doesn't follow the slope contours as bands.)
    float wDirt = smoothstep(0.10f, 0.20f, slope) * (1.0f - wRock) * 0.6f * smoothstep(0.65f, 0.85f, macro2)
                + (1.0f - smoothstep(water - 5.0f, water - 0.5f, h));
    // Sand right at the waterline is wet (darker, smoother texture), with a wavy edge.
    float wWetSand = 1.0f - smoothstep(water + 0.2f, water + 1.6f, h + (macro - 0.5f) * 1.2f);
    float weights[MATERIAL_COUNT];
    weights[2] = wSand * (1.0f - wWetSand);
    weights[5] = wSand * wWetSand;
    weights[4] = wSnow * (1.0f - wSand);
    weights[1] = wRock * (1.0f - weights[4]) * (1.0f - wSand * 0.7f);
    weights[3] = wDirt * (1.0f - weights[1]) * (1.0f - weights[4]);
    weights[0] = max(1.0f - weights[1] - wSand - weights[3] - weights[4], 0.0f);

    // --- Read the materials that are present ---
    Material mats[MATERIAL_COUNT];
    float3 rockBump = float3(0.0f);
    for (uint i = 0; i < MATERIAL_COUNT; i++) {
        mats[i] = Material{ float3(0.0f), float2(0.0f), 1.0f, 0.0f };
        if (weights[i] < 0.01f) continue;
        if (deepBed) {   // flat stand-in colors, no texture reads
            const float3 flat[MATERIAL_COUNT] = { float3(0.05f, 0.08f, 0.02f), float3(0.15f, 0.13f, 0.11f), float3(0.45f, 0.38f, 0.22f),
                                     float3(0.09f, 0.065f, 0.04f), float3(0.8f, 0.85f, 0.92f), float3(0.2f, 0.17f, 0.12f) };
            mats[i] = Material{ flat[i], float2(0.0f), 0.9f, 0.5f };
            continue;
        }
        if (i == 1) {
            Triplanar t = triplanarMaterial(materialAlbedo, materialSurface, p, n, 1);
            mats[i] = t.m;
            rockBump = t.bump3;
        } else {
            mats[i] = untiledMaterial(materialAlbedo, materialSurface, p.xz, i, tileBlend);
        }
    }

    // --- Height-based blend: where two materials meet, the one whose surface is higher wins,
    // so grass fills the cracks between rocks instead of fading into them.
    float best = 0.0f;
    for (uint i = 0; i < MATERIAL_COUNT; i++) best = max(best, weights[i] + mats[i].height * weights[i] * 0.6f);
    float total = 0.0f;
    float blendW[MATERIAL_COUNT];
    for (uint i = 0; i < MATERIAL_COUNT; i++) {
        blendW[i] = weights[i] > 0.01f ? max(weights[i] + mats[i].height * weights[i] * 0.6f - best + 0.25f, 0.0f) : 0.0f;
        total += blendW[i];
    }
    float3 albedo = float3(0.0f);
    float roughness = 0.0f;
    float2 bump = float2(0.0f);
    float3 bump3 = float3(0.0f);
    for (uint i = 0; i < MATERIAL_COUNT; i++) {
        float w = blendW[i] / max(total, 1e-4f);
        albedo += mats[i].albedo * w;
        roughness += mats[i].roughness * w;
        if (i == 1) bump3 += rockBump * w; else bump += mats[i].bump * w;
    }

    // Grass darkens to forest higher up, and dries out to yellow-brown in irregular patches.
    float grassShare = blendW[0] / max(total, 1e-4f);
    albedo *= mix(float3(1.0f), float3(0.62f, 0.70f, 0.66f), smoothstep(45.0f, 110.0f, h) * grassShare);
    float dry = smoothstep(0.62f, 0.9f, macro2 * 0.6f + macro * 0.5f);
    albedo = mix(albedo, albedo * float3(1.45f, 1.15f, 0.8f), dry * 0.6f * grassShare);
    // Macro noise adds subtle color variation everywhere.
    albedo *= 0.85f + 0.3f * macro;
    // Forest floor: darker, browner ground (needles), shaded by the canopy.
    float forest = forestDensity(h, slope, water, p.xz, noise);
    albedo = mix(albedo, albedo * float3(0.55f, 0.48f, 0.40f), forest * 0.8f);
    // Lake bed is darker; sand just above the waterline stays wet from the waves.
    albedo *= mix(0.55f, 1.0f, smoothstep(water - 5.0f, water - 0.5f, h));
    float shoreWet = 1.0f - smoothstep(water + 0.1f, water + 0.7f, h);
    // Rain soaks everything: darker, and smoother (shinier), except grass, which stays matte-ish.
    // (The wet sand texture is already dark and shiny, so the shoreline darkening skips it.)
    float wetSandShare = blendW[5] / max(total, 1e-4f);
    float wet = max(wetness, shoreWet * (1.0f - wetSandShare));
    albedo *= mix(1.0f, 0.55f, wet);
    roughness = mix(roughness, roughness * 0.35f, wet * (1.0f - 0.7f * blendW[0] / max(total, 1e-4f)));

    // --- Detail normal: surface bumps on top of the terrain shape, fading with distance
    // (they'd only shimmer once smaller than a pixel).
    float detail = 1.0f - smoothstep(150.0f, 700.0f, dist);
    float3 shadingNormal = normalize(n + (float3(bump.x, 0.0f, bump.y) + bump3) * 0.6f * detail);

    // --- Light ---
    float2 shadowXZ = p.xz - L.xz * (p.y / L.y);
    constexpr sampler shadowSampler(filter::linear, address::clamp_to_edge);
    float sunlight = cloudShadow.sample(shadowSampler, shadowXZ / (2.0f * u.params.w) + 0.5f).r;
    float halfSize = (u.params.x - 1.0f) * u.params.y * 0.5f;
    float ao = terrainLighting.sample(terrainLightingSampler,
                   ((p.xz + halfSize) / u.params.y + 0.5f) / float(terrainLighting.get_width())).b;
    sunlight *= terrainSunVisibility(p, halfSize, u.params.y, terrainLighting) * u.weather.y;
    sunlight *= objectShadow(p, n, dist, shadows, shadowMap);   // trees and grass
    ao *= 1.0f - 0.5f * forest;   // the canopy also hides part of the sky

    float NdotL = saturate(dot(shadingNormal, L));
    float3 skyUp = sampleSky(float3(0, 1, 0), L, skyView);
    float3 skySide = sampleSky(normalize(float3(shadingNormal.x, 0.15f, shadingNormal.z)), L, skyView);
    float3 skyIrradiance = mix(skySide, skyUp, 0.5f + 0.5f * shadingNormal.y) * M_PI_F * pow(ao, 1.5f) * u.weather.z;
    float flashLight = u.flash.w * 25.0f * exp(-distance(p.xz, u.flash.xz) / 600.0f);

    // Diffuse (Lambert) + specular (GGX) from the sun, plus diffuse and a faint reflection of the sky.
    const float3 F0 = float3(0.04f);   // typical for non-metals
    float3 diffuse = albedo / M_PI_F * (u.sunColor.rgb * NdotL * sunlight + skyIrradiance + flashLight);
    float3 specular = specularGGX(shadingNormal, V, L, max(roughness, 0.05f), F0) * u.sunColor.rgb * sunlight;
    float3 R = reflect(-V, shadingNormal);
    float NdotV = saturate(dot(shadingNormal, V));
    float3 envF = F0 + (max(float3(1.0f - roughness), F0) - F0) * pow(1.0f - NdotV, 5.0f);
    float3 skyReflection = sampleSky(normalize(float3(R.x, max(R.y, 0.02f), R.z)), L, skyView)
                         * envF * (1.0f - roughness) * ao;
    float3 lit = diffuse + specular + skyReflection;

    // Aerial perspective: distant ground fades into the color of the sky behind it.
    float3 fogColor = sampleSky(normalize(float3(-V.x, max(-V.y, 0.03f), -V.z)), L, skyView);
    lit = mix(lit, fogColor, 1.0f - exp(-dist * u.weather.w));

    return float4(lit, 1.0f);
}
