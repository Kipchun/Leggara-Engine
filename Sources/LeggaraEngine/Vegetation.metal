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

// `wrap`: how far light reaches around the surface (0 = plain Lambert). A tree crown is a volume of
// needles, not a hard shell, so its far side still catches some sun. `sheen`: strength of the waxy
// highlight on grass blades. `leak`: fraction of sunlight that still gets through the shadow of
// other branches; a crown is full of gaps, so its shaded side isn't fully cut off from the sun.
static float3 shadeVegetation(float3 p, float3 n, float3 albedo, float occlusion, float translucency,
                              float wrap, float sheen, float leak,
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
    sun *= mix(objectShadow(p, n, dist, shadows, shadowMap), 1.0f, leak);
    float ao = tl.b * occlusion;

    // Diffuse, plus light coming through thin leaves/blades when lit from behind.
    float NdotL = saturate((dot(n, L) + wrap) / (1.0f + wrap));
    float3 H = normalize(L + V);
    float highlight = sheen * pow(saturate(dot(n, H)), 24.0f) * NdotL;
    float backlight = translucency * pow(saturate(dot(-V, L)), 3.0f);
    // A blade or needle is thin: the face turned away from the sun still glows with light passing
    // through it, so it doesn't drop to near-black (which read as dark specks across a meadow).
    float through = translucency * 0.5f * saturate(-dot(n, L));
    float3 skyUp = sampleSky(float3(0, 1, 0), L, skyView);
    // Light scattered and bounced around inside the grass/canopy: even a shaded blade facing away
    // from the sun gets some, so it stays dark green rather than black.
    float scattered = translucency * (0.06f + 0.10f * sun) * u.sunColor.w;
    float3 light = u.sunColor.rgb * (sun * (NdotL + backlight + through) + scattered) + skyUp * M_PI_F * ao * u.terrain.w;
    float3 color = albedo / M_PI_F * light + u.sunColor.rgb * sun * highlight;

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
    // Color variation: mostly per patch (a few meters across), a little per blade, so the field
    // shows lusher and drier areas instead of uniform salt-and-pepper noise.
    float tint = noise.sample(linearRepeat, float3(xz / 14.0f, 0.61f)).g;
    float variation = saturate(mix(r2.y, smoothstep(0.3f, 0.8f, tint), 0.6f));
    blades[index].base = float4(root, height);
    blades[index].shape = float4(r2.x * 2.0f * M_PI_F, cellSize * 0.35f, variation, r2.z * 6.28f);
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
    // Blades are folded along their midrib: tilting the normal across the width rounds the shading
    // instead of lighting each blade as one flat card.
    out.normal = normalize(forward + float3(0, 0.6f, 0) + float3(windDir.x, 0, windDir.y) * bend + right * side * 0.5f);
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
    // Turn the normal towards the viewer for the blade's back face, but only sideways: flipping the
    // whole vector would also point its upward tilt into the ground and turn the blade black.
    float3 n = normalize(in.normal);
    if (!frontFacing) n.xz = -n.xz;
    float3 root = mix(float3(0.17f, 0.24f, 0.08f), float3(0.24f, 0.29f, 0.11f), in.variation);
    float3 tip = mix(float3(0.32f, 0.42f, 0.17f), float3(0.44f, 0.45f, 0.23f), in.variation * in.variation * in.variation);
    // The driest patches have straw-colored tips.
    float3 straw = float3(0.52f, 0.48f, 0.28f);
    tip = mix(tip, straw, smoothstep(0.75f, 1.0f, in.variation) * smoothstep(0.5f, 1.0f, in.t));
    float3 albedo = srgbToLinear(mix(root, tip, in.t));
    float occlusion = mix(0.35f, 1.0f, in.t);   // the base of a blade is shaded by its neighbors
    float3 c = shadeVegetation(in.worldPos, n, albedo, occlusion, 0.6f, 0.0f, 0.12f, 0.0f, u, cloudShadow, skyView, terrainLighting, shadows, shadowMap);
    return float4(c, 1.0f);
}

// ===========================================================================
// Trees (conifers), placed once at startup
// ===========================================================================

kernel void trees_generate(constant VegetationUniforms &u [[buffer(0)]],
                           device Tree *trees [[buffer(1)]],
                           device atomic_uint *args [[buffer(2)]],
                           constant uint &maxTrees [[buffer(3)]],     // per tree type
                           constant uint &typeCount [[buffer(4)]],    // tree models (1 = procedural conifer)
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

    // Each tree type has its own block of `maxTrees` slots and its own indirect draw arguments
    // (5 words each, the layout of an indexed draw; the instance count is the second word).
    float4 r2 = hash4(int2(gid), 1337u);
    uint type = min(uint(r2.w * float(typeCount)), typeCount - 1u);
    uint index = atomic_fetch_add_explicit(&args[type * 5u + 1u], 1u, memory_order_relaxed);
    if (index >= maxTrees) return;
    index += type * maxTrees;
    // Mesh trees are about 9 m tall as modeled; the procedural conifer about 13.5 m.
    float2 sizeRange = typeCount > 1u ? float2(0.85f, 1.35f) : float2(0.7f, 1.35f);
    trees[index].base = float4(xz.x, h - (typeCount > 1u ? 0.15f : 0.3f), xz.y, mix(sizeRange.x, sizeRange.y, r.w));
    trees[index].shape = float4(r2.x * 6.28f, r2.y, r2.z * 6.28f, 0.0f);
}

// Whether a sphere is at least partly inside a view: tested against the six planes of its
// view-projection matrix (works for perspective and orthographic projections alike).
static bool sphereInView(float3 center, float radius, float4x4 m) {
    float4 r0 = float4(m[0][0], m[1][0], m[2][0], m[3][0]);
    float4 r1 = float4(m[0][1], m[1][1], m[2][1], m[3][1]);
    float4 r2 = float4(m[0][2], m[1][2], m[2][2], m[3][2]);
    float4 r3 = float4(m[0][3], m[1][3], m[2][3], m[3][3]);
    float4 planes[6] = { r3 + r0, r3 - r0, r3 + r1, r3 - r1, r2, r3 - r2 };   // Metal depth is 0...1
    for (uint k = 0; k < 6; k++) {
        if (dot(planes[k].xyz, center) + planes[k].w < -radius * length(planes[k].xyz)) return false;
    }
    return true;
}

// Per frame: copies the trees inside each view into that view's list (culledTrees), counting them in
// its draw arguments. Views: camera, then the shadow cascades. A tree is kept if its bounding sphere
// is inside the view.
// info: x slots per type, y tree types, z views, w 1 = mesh trees (else the procedural conifer).
kernel void trees_cull(const device Tree *trees [[buffer(0)]],
                       device Tree *culled [[buffer(1)]],
                       device atomic_uint *args [[buffer(2)]],
                       constant float4x4 *views [[buffer(3)]],
                       constant uint4 &info [[buffer(4)]],
                       const device uint *placed [[buffer(5)]],
                       uint2 gid [[thread_position_in_grid]]) {
    uint type = gid.y, slot = gid.x, capacity = info.x, types = info.y;
    if (type >= types || slot >= placed[type * 5u + 1u]) return;
    Tree tree = trees[type * capacity + slot];
    float s = tree.base.w;
    // Mesh trees: ~9 m tall, ~2.8 m crown radius. Procedural conifer: ~13.5 m tall, ~3 m radius.
    // A little extra for the sway.
    float3 center = tree.base.xyz + float3(0.0f, (info.w == 1u ? 4.5f : 6.75f) * s, 0.0f);
    float radius = (info.w == 1u ? 5.8f : 7.6f) * s;
    for (uint v = 0; v < info.z; v++) {
        if (!sphereInView(center, radius, views[v])) continue;
        uint list = v * types + type;
        uint index = atomic_fetch_add_explicit(&args[list * 5u + 1u], 1u, memory_order_relaxed);
        culled[list * capacity + index] = tree;
    }
}

struct TreeOut {
    float4 position [[position]];
    float3 worldPos;
    float3 normal;
    float heightFraction;
    float foliage;        // 1 for needles, 0 for the trunk
    float variation;
    float radial;         // 0 at a tier's center (by the trunk), 1 at its branch tips
    float branch;         // angle around the tier in branch units: whole numbers lie on a branch
};

// A conifer from 486 vertices (triangle list): a 6-sided trunk (36) and five tiers of drooping
// branches (5 × 90). Each tier is a fan from the trunk to a middle ring plus a band out to the rim.
// The rim alternates long and short branch tips and sags under its own weight, which gives the
// jagged, layered spruce silhouette instead of a smooth cone.
constant uint treeTiers = 5;
constant uint treeSides = 10;
constant float treeHeight = 13.5f;   // tip of the top tier before scaling (m)

vertex TreeOut tree_vertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                           constant VegetationUniforms &u [[buffer(0)]],
                           const device Tree *trees [[buffer(1)]]) {
    Tree tree = trees[iid];
    float s = tree.base.w;
    float3 local, normal;
    float foliage, radial = 0.0f, branch = 0.0f;
    if (vid < 36) {
        // Trunk: 6 quads.
        uint quad = vid / 6, corner = vid % 6;
        const uint2 pick[6] = { uint2(0, 0), uint2(1, 0), uint2(0, 1), uint2(1, 0), uint2(1, 1), uint2(0, 1) };
        uint2 c = pick[corner];
        float a = (float(quad + c.x) / 6.0f) * 2.0f * M_PI_F;
        float radius = 0.28f * (c.y == 1 ? 0.5f : 1.0f);
        local = float3(cos(a) * radius, c.y == 1 ? 9.0f : 0.0f, sin(a) * radius);
        normal = float3(cos(a), 0.0f, sin(a));
        foliage = 0.0f;
    } else {
        uint v = vid - 36;
        uint perTier = treeSides * 9;
        uint tier = v / perTier, tri = (v % perTier) / 3, corner = v % 3;
        float f = float(tier) / float(treeTiers - 1);
        // Tiers get smaller and closer together towards the top; the top one ends in a spike.
        float base = mix(1.9f, 9.4f, f);
        float top = base + (tier == treeTiers - 1 ? 4.1f : 3.1f);
        float R = mix(3.0f, 1.1f, f) * (0.9f + 0.2f * tree.shape.y);

        // Which ring (0 center, 1 middle, 2 rim) and which branch this corner sits on.
        uint ring, side;
        if (tri < treeSides) {
            ring = corner == 0 ? 0u : 1u;
            side = tri + (corner == 2 ? 1u : 0u);
        } else {
            uint q = (tri - treeSides) / 2;
            const uint2 quadCorners[6] = { uint2(1, 0), uint2(2, 0), uint2(2, 1), uint2(1, 0), uint2(2, 1), uint2(1, 1) };
            uint2 qc = quadCorners[((tri - treeSides) & 1u) * 3 + corner];
            ring = qc.x;
            side = q + qc.y;
        }
        float a = float(side) / float(treeSides) * 2.0f * M_PI_F + float(tier) * 0.9f;
        // Long and short branches alternate, each with its own random length.
        float h = hash4(int2(int(iid), int((side % treeSides) + tier * treeSides)), 5u).x;
        float spoke = ((side & 1u) ? 0.72f : 1.0f) * (0.82f + 0.36f * h);
        if (ring == 0) {
            float ac = (float(tri) + 0.5f) / float(treeSides) * 2.0f * M_PI_F + float(tier) * 0.9f;
            local = float3(0.0f, top, 0.0f);
            normal = normalize(float3(cos(ac), 1.6f, sin(ac)));
            branch = float(tri) + 0.5f;
        } else if (ring == 1) {
            // The middle ring sits above the straight line from center to rim: branches rise from
            // the trunk, then bend down towards their tips.
            local = float3(cos(a) * R * 0.5f * spoke, mix(top, base, 0.42f), sin(a) * R * 0.5f * spoke);
            normal = normalize(float3(cos(a), 1.0f, sin(a)));
            radial = 0.5f;
            branch = float(side);
        } else {
            local = float3(cos(a) * R * spoke, base - 0.7f * spoke * spoke, sin(a) * R * spoke);
            normal = normalize(float3(cos(a), 0.3f, sin(a)));
            radial = 1.0f;
            branch = float(side);
        }
        foliage = 1.0f;
    }

    // Rotate and scale, then a gentle sway that grows towards the top.
    float rot = tree.shape.x;
    float2x2 Rm = float2x2(float2(cos(rot), sin(rot)), float2(-sin(rot), cos(rot)));
    local.xz = Rm * local.xz;
    normal.xz = Rm * normal.xz;
    float heightFraction = local.y / treeHeight;
    float time = u.cameraPosition.w;
    float sway = sin(time * 0.9f + tree.shape.z) * 0.12f * u.wind.z * heightFraction * heightFraction;
    // Branch tips flutter a little on their own.
    float flutter = sin(time * 2.7f + tree.shape.z * 3.0f + branch * 1.7f) * 0.04f * u.wind.z * radial;
    float3 p = tree.base.xyz + local * s + float3(u.wind.x, 0.0f, u.wind.y) * (sway * 1.3f + flutter) * s;

    TreeOut out;
    out.position = u.viewProjection * float4(p, 1.0f);
    out.worldPos = p;
    out.normal = normal;
    out.heightFraction = heightFraction;
    out.foliage = foliage;
    out.variation = tree.shape.y;
    out.radial = radial;
    out.branch = branch;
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
    float occlusion, translucency = 0.0f;
    if (in.foliage > 0.5f) {
        // Along each branch the needles are dense; between branches you see into the dark crown.
        float ridge = 0.5f + 0.5f * cos(in.branch * 2.0f * M_PI_F);
        float clumps = noise.sample(linearRepeat, in.worldPos * 0.8f).g * 0.6f
                     + noise.sample(linearRepeat, in.worldPos * 2.3f).r * 0.4f;
        float coarse = noise.sample(linearRepeat, in.worldPos * 0.21f).b;
        // Per tree: from blue-green spruce to warmer yellow-green pine.
        float3 old = mix(float3(0.10f, 0.18f, 0.14f), float3(0.17f, 0.24f, 0.10f), in.variation);
        // Fresh growth at the branch tips is lighter and yellower.
        float3 fresh = mix(float3(0.22f, 0.32f, 0.16f), float3(0.33f, 0.39f, 0.15f), in.variation);
        float tips = smoothstep(0.6f, 1.0f, in.radial) * smoothstep(0.35f, 0.75f, clumps * 0.6f + ridge * 0.4f);
        albedo = srgbToLinear(mix(old, fresh, tips * 0.7f) * (0.75f + 0.5f * coarse));

        // Seen from below, a tier shows its shaded underside. The geometric normal (turned towards
        // the camera) points down there.
        float3 g = normalize(cross(dfdx(in.worldPos), dfdy(in.worldPos)));
        float3 V = normalize(u.cameraPosition.xyz - in.worldPos);
        if (dot(g, V) < 0.0f) g = -g;
        float underside = smoothstep(0.05f, -0.35f, g.y);
        n = normalize(mix(n, float3(n.x, -abs(n.y), n.z), underside));
        n = normalize(n + (float3(clumps, 0.5f, 1.0f - clumps) - 0.5f) * 0.7f);

        // Inside the crown and under the tiers above, little skylight gets in.
        occlusion = mix(0.4f, 1.0f, pow(in.radial, 0.7f)) * mix(0.7f, 1.0f, in.heightFraction)
                  * (0.7f + 0.3f * ridge) * (1.0f - 0.4f * underside);
        translucency = mix(0.2f, 0.55f, in.radial);
    } else {
        // Bark: darker grooves running up the trunk.
        float grooves = noise.sample(linearRepeat, in.worldPos * float3(3.0f, 0.4f, 3.0f)).r;
        albedo = srgbToLinear(float3(0.29f, 0.21f, 0.15f) * (0.6f + 0.6f * grooves));
        occlusion = 0.35f;
    }
    float3 c = shadeVegetation(in.worldPos, n, albedo, occlusion, translucency, in.foliage * 0.45f, 0.0f,
                               in.foliage * mix(0.12f, 0.3f, in.radial),
                               u, cloudShadow, skyView, terrainLighting, shadows, shadowMap);
    return float4(c, 1.0f);
}

// ===========================================================================
// Mesh trees (loaded from glTF by MeshAssets.swift), drawn instead of the procedural conifer
// when the models are found. Same instance data (Tree) and lighting as above.
// ===========================================================================

// Vertex of the glTF models (trees and grass clumps), as MeshAssets.swift packs them.
struct MeshVertex {
    packed_float3 position;   // meters, base at the origin
    packed_float3 normal;
    float2 uv;
};

struct TreeMeshOut {
    float4 position [[position]];
    float3 worldPos;
    float3 normal;
    float3 crown;          // from the middle of the crown to this vertex (m, unscaled)
    float2 uv;
    float heightFraction;
    float variation;
};

constant float treeMeshHeight = 9.0f;   // about the models' height (m) before scaling
constexpr sampler treeSampler(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(4));

// The texture's left part is a leaf card (cut out by alpha), the right strip is bark.
static bool isLeaf(float2 uv) { return uv.x < 0.65f; }

// Alpha for the cut-out test. Mipmaps average leaf edges with the transparent background, so
// distant crowns would thin out and vanish; boosting alpha with the mip level keeps them full.
static float leafAlpha(texture2d<float> tex, float2 uv, float a) {
    float lod = tex.calculate_unclamped_lod(treeSampler, uv);
    return a * (1.0f + max(lod, 0.0f) * 0.3f);
}

vertex TreeMeshOut tree_mesh_vertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                                    constant VegetationUniforms &u [[buffer(0)]],
                                    const device Tree *trees [[buffer(1)]],
                                    const device MeshVertex *vertices [[buffer(2)]]) {
    Tree tree = trees[iid];
    MeshVertex v = vertices[vid];
    float s = tree.base.w;
    float3 local = float3(v.position), normal = float3(v.normal);
    float3 crown = local - float3(0.0f, treeMeshHeight * 0.6f, 0.0f);

    float rot = tree.shape.x;
    float2x2 Rm = float2x2(float2(cos(rot), sin(rot)), float2(-sin(rot), cos(rot)));
    local.xz = Rm * local.xz;
    normal.xz = Rm * normal.xz;
    crown.xz = Rm * crown.xz;

    // Whole tree sways, more towards the top; leaves flutter a little on their own.
    float heightFraction = saturate(local.y / treeMeshHeight);
    float time = u.cameraPosition.w;
    float sway = sin(time * 0.9f + tree.shape.z) * 0.12f * u.wind.z * heightFraction * heightFraction;
    float leaf = isLeaf(v.uv) ? 1.0f : 0.0f;
    float flutter = sin(time * 3.1f + tree.shape.z * 3.0f + dot(local, float3(1.7f, 1.1f, 1.3f))) * 0.05f * u.wind.z * leaf;
    float3 p = tree.base.xyz + local * s + float3(u.wind.x, 0.0f, u.wind.y) * (sway * 1.3f + flutter) * s;

    TreeMeshOut out;
    out.position = u.viewProjection * float4(p, 1.0f);
    out.worldPos = p;
    out.normal = normal;
    out.crown = crown;
    out.uv = v.uv;
    out.heightFraction = heightFraction;
    out.variation = tree.shape.y;
    return out;
}

fragment float4 tree_mesh_fragment(TreeMeshOut in [[stage_in]], bool front [[front_facing]],
                                   constant VegetationUniforms &u [[buffer(0)]],
                                   texture2d<float> cloudShadow [[texture(0)]],
                                   texture2d<float> skyView [[texture(1)]],
                                   texture2d<float> terrainLighting [[texture(2)]],
                                   depth2d_array<float> shadowMap [[texture(4)]],
                                   texture2d<float> treeTexture [[texture(5)]],
                                   constant ShadowUniforms &shadows [[buffer(1)]]) {
    float4 tex = treeTexture.sample(treeSampler, in.uv);
    bool leaf = isLeaf(in.uv);
    if (leaf && leafAlpha(treeTexture, in.uv, tex.a) < 0.5f) discard_fragment();

    float3 n = normalize(in.normal);
    if (!front) n = -n;   // leaf cards are two-sided
    float3 albedo = srgbToLinear(tex.rgb);
    float occlusion, translucency = 0.0f, wrap = 0.0f, leak = 0.0f;
    if (leaf) {
        // A crown is a rough ball of leaves: bend the flat cards' normals outwards from its middle,
        // so it's lit as a volume instead of a scatter of random flat planes.
        float3 out = normalize(in.crown + float3(0.0f, 0.5f, 0.0f));
        n = normalize(n * 0.5f + out);
        // Per tree: a little more blue-green or yellow-green.
        albedo *= mix(float3(0.85f, 1.0f, 0.95f), float3(1.1f, 1.02f, 0.8f), in.variation);
        // Deep inside the crown and low down, little skylight gets in.
        float depth = saturate(length(in.crown) / 4.0f);
        occlusion = mix(0.45f, 1.0f, depth) * mix(0.7f, 1.0f, in.heightFraction);
        translucency = 0.5f;
        wrap = 0.45f;
        leak = mix(0.1f, 0.25f, depth);
    } else {
        occlusion = 0.4f;
    }
    float3 c = shadeVegetation(in.worldPos, n, albedo, occlusion, translucency, wrap, 0.0f, leak,
                               u, cloudShadow, skyView, terrainLighting, shadows, shadowMap);
    return float4(c, 1.0f);
}

// Shadow map pass: only the cut-out test, so leaves cast leaf-shaped shadows.
fragment void tree_mesh_shadow_fragment(TreeMeshOut in [[stage_in]],
                                        texture2d<float> treeTexture [[texture(0)]]) {
    if (isLeaf(in.uv) && leafAlpha(treeTexture, in.uv, treeTexture.sample(treeSampler, in.uv).a) < 0.5f)
        discard_fragment();
}

// ===========================================================================
// Mesh grass (clumps of alpha-cut cards loaded by MeshAssets.swift), placed around the camera every
// frame instead of the procedural blades when the models are found. Instances use GrassBlade:
// base = (root, scale), shape = (rotation, type, color variation, sway phase).
// ===========================================================================

// Clump types, in the order of MeshAssets.grassFiles.
constant uint grassGreenA = 0, grassGreenB = 1, grassTall = 2, grassDry = 3, grassSeeds = 4,
              flowersYellow = 5, flowersBlue = 6, flowersOrange = 7, grassReeds = 8;
constant uint grassClumpTypes = 9;

// `layer`: x cell size, y cells per side, z inner radius (unused), w outer radius.
// Each type has its own block of `capacity` slots and its own indexed draw arguments (5 words).
kernel void grass_mesh_generate(constant VegetationUniforms &u [[buffer(0)]],
                                constant float4 &layer [[buffer(1)]],
                                device GrassBlade *clumps [[buffer(2)]],
                                device atomic_uint *args [[buffer(3)]],
                                constant uint &capacity [[buffer(4)]],
                                texture2d<float, access::read> heightMap [[texture(0)]],
                                texture3d<float> noise [[texture(1)]],
                                uint2 gid [[thread_position_in_grid]]) {
    uint n = uint(layer.y);
    if (gid.x >= n || gid.y >= n) return;
    float cellSize = layer.x;
    float3 cam = u.cameraPosition.xyz;
    int2 wc = int2(floor(cam.xz / cellSize)) + int2(gid) - int2(n / 2);
    float4 r = hash4(wc, 4242u);
    float4 r2 = hash4(wc, 77u);
    float2 xz = (float2(wc) + r.xy) * cellSize;
    float d = distance(xz, cam.xz);
    float halfSize = u.terrain.x, cell = u.terrain.y;
    if (d > layer.w || any(abs(xz) > halfSize - 3.0f)) return;

    float h = groundHeight(xz, halfSize, cell, heightMap);
    float slope = 1.0f - groundNormal(xz, halfSize, cell, heightMap).y;
    float water = u.sunDirection.w;

    // Reeds: in patches along the waterline, from just under the water to the top of the beach.
    float reedPatch = noise.sample(linearRepeat, float3(xz / 22.0f, 0.43f)).g;
    float reeds = smoothstep(water - 0.6f, water - 0.2f, h) * (1.0f - smoothstep(water + 1.5f, water + 2.5f, h))
                * (1.0f - smoothstep(0.12f, 0.22f, slope)) * smoothstep(0.55f, 0.7f, reedPatch);
    // Grass: the same rules as the grass material and the blades (not on rock, snow or the beach),
    // with thicker and thinner patches.
    float density = (1.0f - smoothstep(0.16f, 0.30f, slope)) * (1.0f - smoothstep(125.0f, 150.0f, h))
                  * smoothstep(water + 3.5f, water + 6.0f, h);
    float patches = noise.sample(linearRepeat, float3(xz / 40.0f, 0.27f)).r;
    density *= 0.45f + 0.55f * smoothstep(0.6f, 0.85f, patches);

    uint type;
    if (r.z < reeds * 0.8f) {
        type = grassReeds;
    } else if (r.z < density) {
        // Color variation as for the blades: mostly per patch, a little per clump.
        float tint = noise.sample(linearRepeat, float3(xz / 14.0f, 0.61f)).g;
        float variation = saturate(mix(r2.y, smoothstep(0.3f, 0.8f, tint), 0.6f));
        // Wildflowers in meadow patches (each patch mostly one kind), dry grass in the dry patches.
        float flowerPatch = noise.sample(linearRepeat, float3(xz / 35.0f, 0.13f)).b;
        float flowerKind = noise.sample(linearRepeat, float3(xz / 70.0f, 0.89f)).r;
        if (r2.w < smoothstep(0.6f, 0.8f, flowerPatch) * 0.6f && h < 110.0f) {
            type = flowerKind < 0.45f ? flowersYellow : (flowerKind < 0.6f ? flowersBlue : flowersOrange);
        } else if (variation > 0.72f) {
            type = r2.w < 0.6f ? grassDry : grassSeeds;
        } else {
            type = r2.w < 0.45f ? grassGreenA : (r2.w < 0.85f ? grassGreenB : grassTall);
        }
    } else {
        return;
    }

    // Clumps shrink to nothing at the outer edge, so the grass fades into the ground texture.
    float fade = 1.0f - smoothstep(layer.w * 0.65f, layer.w, d);
    float scale = mix(0.6f, 1.05f, r.w) * (type == grassReeds ? 1.0f : 0.7f + 0.3f * density) * fade;
    if (scale < 0.05f) return;
    float3 root = float3(xz.x, h - 0.05f, xz.y);
    // Clumps are up to ~5 m across and 2 m tall.
    if (!sphereInView(root + float3(0.0f, 0.6f, 0.0f) * scale, 2.8f * scale, u.viewProjection)) return;

    uint index = atomic_fetch_add_explicit(&args[type * 5u + 1u], 1u, memory_order_relaxed);
    if (index >= capacity) return;
    float tint = noise.sample(linearRepeat, float3(xz / 14.0f, 0.61f)).g;
    clumps[type * capacity + index].base = float4(root, scale);
    clumps[type * capacity + index].shape = float4(r2.x * 2.0f * M_PI_F, float(type),
                                                   saturate(mix(r2.y, smoothstep(0.3f, 0.8f, tint), 0.6f)), r2.z * 6.28f);
}

struct GrassMeshOut {
    float4 position [[position]];
    float3 worldPos;
    float3 normal;
    float2 uv;
    float t;              // 0 at the ground, 1 at about the top of the clump
    float variation;
};

constexpr sampler grassCardSampler(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(4));

// Cut-out alpha, boosted a little with the mip level so stems don't vanish too soon. Only a
// little: the cards are mostly empty space between thin stems, so in small mips almost every
// texel is partly covered, and a strong boost turns whole cards into solid blobs.
static float cardAlpha(texture2d<float> tex, float2 uv, float a) {
    float lod = tex.calculate_unclamped_lod(grassCardSampler, uv);
    return a * (1.0f + clamp(lod, 0.0f, 3.0f) * 0.12f);
}

vertex GrassMeshOut grass_mesh_vertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                                      constant VegetationUniforms &u [[buffer(0)]],
                                      const device GrassBlade *clumps [[buffer(1)]],
                                      const device MeshVertex *vertices [[buffer(2)]],
                                      texture3d<float> noise [[texture(0)]]) {
    GrassBlade c = clumps[iid];
    MeshVertex v = vertices[vid];
    float s = c.base.w;
    float3 local = float3(v.position), normal = float3(v.normal);
    float rot = c.shape.x;
    float2x2 Rm = float2x2(float2(cos(rot), sin(rot)), float2(-sin(rot), cos(rot)));
    local.xz = Rm * local.xz;
    normal.xz = Rm * normal.xz;
    float t = saturate(local.y / 1.0f);

    // Wind as for the blades: gusts rolling across the field, plus each clump's own slow sway.
    // The bend grows with height, so the roots stay put.
    float time = u.cameraPosition.w;
    float2 windDir = u.wind.xy;
    float3 root = c.base.xyz;
    float gust = noise.sample(linearRepeat, float3((root.xz - windDir * time * 4.0f) / 25.0f, 0.5f), level(0)).r;
    float sway = 0.5f + 0.5f * sin(time * 1.8f + c.shape.w + dot(root.xz + local.xz, windDir) * 0.35f);
    float bend = (0.1f + (sway * 0.3f + saturate((gust - 0.6f) * 3.0f)) * u.wind.z) * t * t;
    float3 p = root + local * s;
    p += float3(windDir.x, 0.0f, windDir.y) * bend * local.y * s * 0.6f;
    p.y -= bend * bend * local.y * s * 0.15f;

    GrassMeshOut out;
    out.position = u.viewProjection * float4(p, 1.0f);
    out.worldPos = p;
    // Cards are flat: lean their normals upwards so a clump is lit like a soft tuft, not a set of
    // planes that flip between bright and dark as they turn.
    out.normal = normalize(normal + float3(0.0f, 1.2f, 0.0f));
    out.uv = v.uv;
    out.t = t;
    out.variation = c.shape.z;
    return out;
}

fragment float4 grass_mesh_fragment(GrassMeshOut in [[stage_in]], bool front [[front_facing]],
                                    constant VegetationUniforms &u [[buffer(0)]],
                                    texture2d<float> cloudShadow [[texture(0)]],
                                    texture2d<float> skyView [[texture(1)]],
                                    texture2d<float> terrainLighting [[texture(2)]],
                                    depth2d_array<float> shadowMap [[texture(4)]],
                                    texture2d<float> cards [[texture(5)]],
                                    constant ShadowUniforms &shadows [[buffer(1)]]) {
    float4 tex = cards.sample(grassCardSampler, in.uv);
    if (cardAlpha(cards, in.uv, tex.a) < 0.4f) discard_fragment();
    // Back faces: turn the normal towards the viewer sideways only (as for the blades).
    float3 n = normalize(in.normal);
    if (!front) n.xz = -n.xz;
    // Per patch: a touch lusher or drier.
    float3 albedo = srgbToLinear(tex.rgb) * mix(float3(0.9f, 1.02f, 0.9f), float3(1.08f, 1.0f, 0.82f), in.variation);
    float occlusion = mix(0.35f, 1.0f, saturate(in.t * 1.5f));   // the base of a clump is shaded by itself
    float3 c = shadeVegetation(in.worldPos, n, albedo, occlusion, 0.4f, 0.0f, 0.05f, 0.0f,
                               u, cloudShadow, skyView, terrainLighting, shadows, shadowMap);
    return float4(c, 1.0f);
}

fragment void grass_mesh_shadow_fragment(GrassMeshOut in [[stage_in]], texture2d<float> cards [[texture(0)]]) {
    if (cardAlpha(cards, in.uv, cards.sample(grassCardSampler, in.uv).a) < 0.4f) discard_fragment();
}
