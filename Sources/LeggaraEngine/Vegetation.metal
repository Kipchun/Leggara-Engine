#include <metal_stdlib>
using namespace metal;

// ===========================================================================
// Vegetation: grass blades near the camera and conifer trees across the forest band.
// Placement runs in compute shaders that append instances to a buffer, and each kind is
// drawn with one indirect draw call (instance count written by the GPU).
// ===========================================================================

struct VegetationUniforms {
    float4x4 viewProjection;
    float4 cameraPosition;   // xyz, w: time (s)
    float4 sunDirection;     // xyz: towards the sun, w: water level
    float4 sunColor;         // rgb: sunlight at the ground, w: sun scale (weather)
    float4 terrain;          // x: terrain half size, y: meters per cell, z: cloud shadow half extent, w: ambient scale
    float4 wind;             // xy: wind direction, z: wind strength, w: haze density
};

struct GrassBlade {
    float4 base;    // xyz: root position, w: height (m)
    float4 shape;   // x: facing angle, y: width (m), z: color variation, w: sway phase
};

struct Tree {
    float4 base;    // xyz: root position, w: size scale
    float4 shape;   // x: rotation, y: color variation, z: sway phase, w: unused
};

constexpr sampler linearRepeat(filter::linear, address::repeat);
constexpr sampler linearClamp(filter::linear, address::clamp_to_edge);
constexpr sampler skySampler(filter::linear, s_address::repeat, t_address::clamp_to_edge);

static float3 sampleSky(float3 dir, float3 sunDir, texture2d<float> skyView) {
    float lat = asin(clamp(dir.y, -1.0f, 1.0f));
    float az = atan2(dir.z, dir.x);   // absolute compass direction (sun and moon both light the table)
    float v = 0.5f + 0.5f * sign(lat) * sqrt(abs(lat) / (0.5f * M_PI_F));
    return skyView.sample(skySampler, float2(az / (2.0f * M_PI_F), v)).rgb;
}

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

static float4 hash4(int2 c, uint seed) {
    uint4 v = uint4(as_type<uint2>(c), seed, seed ^ 0x9E3779B9u);
    v = v * 1664525u + 1013904223u;
    v.x += v.y * v.w; v.y += v.z * v.x; v.z += v.x * v.y; v.w += v.y * v.z;
    v ^= v >> 16u;
    v.x += v.y * v.w; v.y += v.z * v.x; v.z += v.x * v.y; v.w += v.y * v.z;
    return float4(v) * (1.0f / 4294967295.0f);
}

static float groundHeight(float2 xz, float halfSize, float cell, texture2d<float, access::read> hm) {
    float last = float(hm.get_width() - 1);
    float2 g = clamp((xz + halfSize) / cell, 0.0f, last - 0.001f);
    uint2 i = uint2(floor(g));
    float2 f = g - floor(g);
    float h00 = hm.read(i).r, h10 = hm.read(i + uint2(1, 0)).r;
    float h01 = hm.read(i + uint2(0, 1)).r, h11 = hm.read(i + uint2(1, 1)).r;
    return mix(mix(h00, h10, f.x), mix(h01, h11, f.x), f.y);
}

static float3 groundNormal(float2 xz, float halfSize, float cell, texture2d<float, access::read> hm) {
    float hl = groundHeight(xz - float2(cell, 0), halfSize, cell, hm);
    float hr = groundHeight(xz + float2(cell, 0), halfSize, cell, hm);
    float hd = groundHeight(xz - float2(0, cell), halfSize, cell, hm);
    float hu = groundHeight(xz + float2(0, cell), halfSize, cell, hm);
    return normalize(float3(hl - hr, 2.0f * cell, hd - hu));
}

// Where forests grow. Must match forestDensity in Terrain.metal (which darkens the forest floor).
static float forestDensity(float h, float slope, float water, float2 xz, texture3d<float> noise) {
    float band = smoothstep(35.0f, 60.0f, h) * (1.0f - smoothstep(100.0f, 125.0f, h));
    float flat = 1.0f - smoothstep(0.12f, 0.25f, slope);
    float dry = smoothstep(water + 5.0f, water + 9.0f, h);
    float n = saturate((noise.sample(linearRepeat, float3(xz / 180.0f, 0.83f)).r - 0.62f) / 0.33f);
    return band * flat * dry * smoothstep(0.35f, 0.55f, n);
}

static bool outsideView(float3 p, float4x4 vp, float margin) {
    float4 c = vp * float4(p, 1.0f);
    return c.w <= 0.0f || abs(c.x) > c.w * margin || abs(c.y) > c.w * margin;
}

// --- Lighting shared by grass and trees ---------------------------------------

constexpr sampler terrainLightingSampler(filter::linear, address::clamp_to_edge);

static float3 shadeVegetation(float3 p, float3 n, float3 albedo, float occlusion, float translucency,
                              constant VegetationUniforms &u, texture2d<float> cloudShadow,
                              texture2d<float> skyView, texture2d<float> terrainLighting,
                              constant ShadowUniforms &shadows, depth2d_array<float> shadowMap) {
    float3 L = normalize(u.sunDirection.xyz);
    float3 toCamera = u.cameraPosition.xyz - p;
    float dist = length(toCamera);
    float3 V = toCamera / dist;

    // Sunlight: through the clouds and past the mountains.
    float2 cloudUV = (p.xz - L.xz * (p.y / L.y)) / (2.0f * u.terrain.z) + 0.5f;
    float sun = cloudShadow.sample(linearClamp, cloudUV).r * u.sunColor.w;
    float halfSize = u.terrain.x, cell = u.terrain.y;
    float2 tuv = ((p.xz + halfSize) / cell + 0.5f) / float(terrainLighting.get_width());
    float4 tl = terrainLighting.sample(terrainLightingSampler, tuv);
    sun *= saturate((p.y - tl.r) / (1.0f + tl.g * 0.03f) + 0.5f);
    sun *= objectShadow(p, n, dist, shadows, shadowMap);
    float ao = tl.b * occlusion;

    // Diffuse, plus light coming through thin leaves/blades when lit from behind.
    float NdotL = saturate(dot(n, L));
    float backlight = translucency * pow(saturate(dot(-V, L)), 3.0f);
    float3 skyUp = sampleSky(float3(0, 1, 0), L, skyView);
    // Light scattered and bounced around inside the grass/canopy: even a shaded blade facing away
    // from the sun gets some, so it stays dark green rather than black.
    float scattered = translucency * (0.06f + 0.10f * sun) * u.sunColor.w;
    float3 light = u.sunColor.rgb * (sun * (NdotL + backlight) + scattered) + skyUp * M_PI_F * ao * u.terrain.w;
    float3 color = albedo / M_PI_F * light;

    float3 fogColor = sampleSky(normalize(float3(-V.x, max(-V.y, 0.03f), -V.z)), L, skyView);
    return mix(color, fogColor, 1.0f - exp(-dist * u.wind.w));
}

// ===========================================================================
// Grass
// ===========================================================================

// One thread per cell of a grid centered on (and snapped to) the camera, so blades keep their
// place in the world as the camera moves. `layer`: x cell size, y cells per side, z inner radius,
// w outer radius. Two layers: fine blades near the camera, sparser wider ones further out.
kernel void grass_generate(constant VegetationUniforms &u [[buffer(0)]],
                           constant float4 &layer [[buffer(1)]],
                           device GrassBlade *blades [[buffer(2)]],
                           device atomic_uint *args [[buffer(3)]],
                           constant uint &maxBlades [[buffer(4)]],
                           texture2d<float, access::read> heightMap [[texture(0)]],
                           texture3d<float> noise [[texture(1)]],
                           uint2 gid [[thread_position_in_grid]]) {
    uint n = uint(layer.y);
    if (gid.x >= n || gid.y >= n) return;
    float cellSize = layer.x;
    float3 cam = u.cameraPosition.xyz;
    int2 wc = int2(floor(cam.xz / cellSize)) + int2(gid) - int2(n / 2);
    float4 r = hash4(wc, uint(cellSize * 1000.0f));
    float2 xz = (float2(wc) + r.xy) * cellSize;
    float d = distance(xz, cam.xz);
    float halfSize = u.terrain.x, cell = u.terrain.y;
    if (d < layer.z || d > layer.w || any(abs(xz) > halfSize - 2.0f)) return;

    float h = groundHeight(xz, halfSize, cell, heightMap);
    float3 nrm = groundNormal(xz, halfSize, cell, heightMap);
    float slope = 1.0f - nrm.y;
    float water = u.sunDirection.w;
    // Same rules as the grass material: not on steep rock, not up in the snow, not on the beach.
    float density = (1.0f - smoothstep(0.16f, 0.30f, slope)) * (1.0f - smoothstep(125.0f, 150.0f, h))
                  * smoothstep(water + 3.5f, water + 6.0f, h);
    // Thicker and thinner patches.
    float patches = noise.sample(linearRepeat, float3(xz / 40.0f, 0.27f)).r;
    density *= 0.35f + 0.65f * smoothstep(0.6f, 0.85f, patches);
    if (r.z > density) return;

    float3 root = float3(xz.x, h, xz.y);
    if (outsideView(root + float3(0, 0.4f, 0), u.viewProjection, 1.15f)) return;

    // Blades shrink to nothing at the outer edge, so the field fades into the ground texture.
    float fade = 1.0f - smoothstep(layer.w * 0.7f, layer.w, d);
    float height = mix(0.3f, 0.8f, r.w) * (0.6f + 0.4f * density) * fade;
    if (height < 0.03f) return;

    uint index = atomic_fetch_add_explicit(&args[1], 1u, memory_order_relaxed);
    if (index >= maxBlades) return;
    float4 r2 = hash4(wc, 77u);
    blades[index].base = float4(root, height);
    blades[index].shape = float4(r2.x * 2.0f * M_PI_F, cellSize * 0.35f, r2.y, r2.z * 6.28f);
}

struct GrassOut {
    float4 position [[position]];
    float3 worldPos;
    float3 normal;
    float t;              // 0 at the root, 1 at the tip
    float variation;
};

// 7 vertices as a triangle strip: three tapering segments and a pointed tip.
vertex GrassOut grass_vertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                             constant VegetationUniforms &u [[buffer(0)]],
                             const device GrassBlade *blades [[buffer(1)]],
                             constant uint &maxBlades [[buffer(2)]],
                             texture3d<float> noise [[texture(0)]]) {
    GrassOut out;
    if (iid >= maxBlades) { out.position = float4(2, 2, 2, 1); return out; }
    GrassBlade b = blades[iid];
    float t = vid == 6 ? 1.0f : float(vid / 2) / 3.0f;
    float side = vid == 6 ? 0.0f : ((vid & 1) ? 1.0f : -1.0f);

    float a = b.shape.x;
    float3 right = float3(cos(a), 0.0f, sin(a));
    float3 forward = float3(-right.z, 0.0f, right.x);
    float height = b.base.w;
    float time = u.cameraPosition.w;
    float2 windDir = u.wind.xy;

    // Wind: gusts rolling across the field, plus each blade's own slow sway.
    float gust = noise.sample(linearRepeat, float3((b.base.xz - windDir * time * 4.0f) / 25.0f, 0.5f)).r;
    float sway = 0.5f + 0.5f * sin(time * 1.8f + b.shape.w + dot(b.base.xz, windDir) * 0.35f);
    float bend = (0.15f + (sway * 0.3f + saturate((gust - 0.6f) * 3.0f)) * u.wind.z) * t * t;

    float3 p = b.base.xyz;
    p += float3(0, 1, 0) * t * height * (1.0f - 0.3f * bend);
    p += right * side * b.shape.y * (1.0f - 0.85f * t);
    p += float3(windDir.x, 0.0f, windDir.y) * bend * height + forward * 0.2f * height * t * t;

    out.position = u.viewProjection * float4(p, 1.0f);
    out.worldPos = p;
    out.normal = normalize(forward + float3(0, 0.6f, 0) + float3(windDir.x, 0, windDir.y) * bend);
    out.t = t;
    out.variation = b.shape.z;
    return out;
}

fragment float4 grass_fragment(GrassOut in [[stage_in]],
                               constant VegetationUniforms &u [[buffer(0)]],
                               texture2d<float> cloudShadow [[texture(0)]],
                               texture2d<float> skyView [[texture(1)]],
                               texture2d<float> terrainLighting [[texture(2)]],
                               depth2d_array<float> shadowMap [[texture(4)]],
                               constant ShadowUniforms &shadows [[buffer(1)]],
                               bool frontFacing [[front_facing]]) {
    float3 n = normalize(in.normal) * (frontFacing ? 1.0f : -1.0f);
    float3 root = mix(float3(0.17f, 0.24f, 0.08f), float3(0.24f, 0.29f, 0.11f), in.variation);
    float3 tip = mix(float3(0.32f, 0.42f, 0.17f), float3(0.44f, 0.45f, 0.23f), in.variation * in.variation * in.variation);
    float3 albedo = srgbToLinear(mix(root, tip, in.t));
    float occlusion = mix(0.35f, 1.0f, in.t);   // the base of a blade is shaded by its neighbors
    float3 c = shadeVegetation(in.worldPos, n, albedo, occlusion, 0.6f, u, cloudShadow, skyView, terrainLighting, shadows, shadowMap);
    return float4(c, 1.0f);
}

// ===========================================================================
// Trees (conifers), placed once at startup
// ===========================================================================

kernel void trees_generate(constant VegetationUniforms &u [[buffer(0)]],
                           device Tree *trees [[buffer(1)]],
                           device atomic_uint *args [[buffer(2)]],
                           constant uint &maxTrees [[buffer(3)]],
                           texture2d<float, access::read> heightMap [[texture(0)]],
                           texture3d<float> noise [[texture(1)]],
                           uint2 gid [[thread_position_in_grid]]) {
    const float spacing = 4.5f;
    float halfSize = u.terrain.x, cell = u.terrain.y;
    uint n = uint(2.0f * halfSize / spacing);
    if (gid.x >= n || gid.y >= n) return;
    float4 r = hash4(int2(gid), 991u);
    float2 xz = (float2(gid) + 0.15f + r.xy * 0.7f) * spacing - halfSize;
    float h = groundHeight(xz, halfSize, cell, heightMap);
    float slope = 1.0f - groundNormal(xz, halfSize, cell, heightMap).y;
    float water = u.sunDirection.w;
    float forest = forestDensity(h, slope, water, xz, noise);
    // A few lone trees outside the forests too.
    float lone = 0.012f * (1.0f - smoothstep(0.1f, 0.2f, slope)) * smoothstep(water + 5.0f, water + 9.0f, h)
               * (1.0f - smoothstep(110.0f, 130.0f, h));
    if (r.z > forest * 0.85f + lone) return;

    uint index = atomic_fetch_add_explicit(&args[1], 1u, memory_order_relaxed);
    if (index >= maxTrees) return;
    float4 r2 = hash4(int2(gid), 1337u);
    trees[index].base = float4(xz.x, h - 0.3f, xz.y, mix(0.7f, 1.35f, r.w));
    trees[index].shape = float4(r2.x * 6.28f, r2.y, r2.z * 6.28f, 0.0f);
}

struct TreeOut {
    float4 position [[position]];
    float3 worldPos;
    float3 normal;
    float heightFraction;
    float foliage;        // 1 for needles, 0 for the trunk
    float variation;
};

// A conifer from 108 vertices (triangle list): a 6-sided trunk (36) and three cones of
// foliage (3 × 8 sides × 3 = 72) whose rims are jagged so the silhouette isn't too perfect.
constant float4 treeCones[3] = {
    // x: base height, y: tip height, z: base radius (m, before scaling)
    float4(2.0f, 7.5f, 2.7f, 0.0f),
    float4(4.8f, 10.5f, 2.1f, 0.0f),
    float4(7.6f, 13.0f, 1.4f, 0.0f),
};

vertex TreeOut tree_vertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                           constant VegetationUniforms &u [[buffer(0)]],
                           const device Tree *trees [[buffer(1)]]) {
    Tree tree = trees[iid];
    float s = tree.base.w;
    float3 local, normal;
    float foliage;
    if (vid < 36) {
        // Trunk: 6 quads.
        uint quad = vid / 6, corner = vid % 6;
        const uint2 pick[6] = { uint2(0, 0), uint2(1, 0), uint2(0, 1), uint2(1, 0), uint2(1, 1), uint2(0, 1) };
        uint2 c = pick[corner];
        float a = (float(quad + c.x) / 6.0f) * 2.0f * M_PI_F;
        float radius = 0.28f * (c.y == 1 ? 0.6f : 1.0f);
        local = float3(cos(a) * radius, c.y == 1 ? 4.0f : 0.0f, sin(a) * radius);
        normal = float3(cos(a), 0.0f, sin(a));
        foliage = 0.0f;
    } else {
        uint v = vid - 36;
        uint cone = v / 24, tri = (v % 24) / 3, corner = v % 3;
        float4 c = treeCones[cone];
        if (corner == 2) {
            local = float3(0.0f, c.y, 0.0f);
            float a = (float(tri) + 0.5f) / 8.0f * 2.0f * M_PI_F;
            normal = normalize(float3(cos(a), 0.6f, sin(a)));
        } else {
            uint side = tri + corner;
            float a = float(side) / 8.0f * 2.0f * M_PI_F + float(cone) * 0.4f;
            float jag = 0.75f + 0.5f * hash4(int2(int(iid), int(side % 8 + cone * 8)), 5u).x;
            local = float3(cos(a) * c.z * jag, c.x - 0.4f * jag, sin(a) * c.z * jag);
            normal = normalize(float3(cos(a), 0.45f, sin(a)));
        }
        foliage = 1.0f;
    }

    // Rotate and scale, then a gentle sway that grows towards the top.
    float rot = tree.shape.x;
    float2x2 R = float2x2(float2(cos(rot), sin(rot)), float2(-sin(rot), cos(rot)));
    local.xz = R * local.xz;
    normal.xz = R * normal.xz;
    float heightFraction = local.y / 13.0f;
    float time = u.cameraPosition.w;
    float sway = sin(time * 0.9f + tree.shape.z) * 0.12f * u.wind.z * heightFraction * heightFraction;
    float3 p = tree.base.xyz + local * s + float3(u.wind.x, 0.0f, u.wind.y) * sway * s * 13.0f * 0.1f;

    TreeOut out;
    out.position = u.viewProjection * float4(p, 1.0f);
    out.worldPos = p;
    out.normal = normal;
    out.heightFraction = heightFraction;
    out.foliage = foliage;
    out.variation = tree.shape.y;
    return out;
}

fragment float4 tree_fragment(TreeOut in [[stage_in]],
                              constant VegetationUniforms &u [[buffer(0)]],
                              texture2d<float> cloudShadow [[texture(0)]],
                              texture2d<float> skyView [[texture(1)]],
                              texture2d<float> terrainLighting [[texture(2)]],
                              texture3d<float> noise [[texture(3)]],
                              depth2d_array<float> shadowMap [[texture(4)]],
                              constant ShadowUniforms &shadows [[buffer(1)]]) {
    float3 n = normalize(in.normal);
    float3 albedo;
    float occlusion;
    if (in.foliage > 0.5f) {
        // Needle clumps: break up the flat cone faces with small-scale noise.
        float clumps = noise.sample(linearRepeat, in.worldPos * 0.45f).g;
        float3 needles = mix(float3(0.12f, 0.19f, 0.09f), float3(0.19f, 0.26f, 0.12f), in.variation);
        albedo = srgbToLinear(needles * (0.7f + 0.6f * clumps));
        n = normalize(n + (float3(clumps, 0.5f, 1.0f - clumps) - 0.5f) * 0.6f);
        occlusion = mix(0.45f, 1.0f, in.heightFraction) * (0.75f + 0.25f * clumps);
    } else {
        albedo = srgbToLinear(float3(0.27f, 0.20f, 0.14f));
        occlusion = 0.4f;
    }
    float3 c = shadeVegetation(in.worldPos, n, albedo, occlusion, in.foliage * 0.25f, u, cloudShadow, skyView, terrainLighting, shadows, shadowMap);
    return float4(c, 1.0f);
}
