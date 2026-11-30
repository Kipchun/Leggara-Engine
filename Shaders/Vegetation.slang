#include "_Common.slang"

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

// A Bézier grass blade (see grass_generate). 32 bytes.
struct Blade {
    float4 base;    // xyz: root position, w: height (m)
    float facing;   // angle the blade faces (radians)
    float width;    // m
    uint color;     // pack4: rgb sqrt(2 × ground color), a: color variation
    uint params;    // pack4: tip lean, grass density, sway phase, clump shade
};

struct GrassBlade {
    float4 base;    // xyz: root position, w: height (m)
    float4 shape;   // x: facing angle, y: width (m), z: color variation, w: sway phase
};

// Vertex of the glTF models (trees and grass clumps), as MeshAssets.swift packs them
// (32 bytes: Slang packs float3 tightly in structured buffers on Metal, like packed_float3).
struct MeshVertex {
    float3 position;   // meters, base at the origin
    float3 normal;
    float2 uv;
};

struct Tree {
    float4 base;    // xyz: root position, w: size scale
    float4 shape;   // x: rotation, y: color variation, z: sway phase, w: tree type
};

// What placement, culling and drawing need to know about a tree type (TreeTypeInfo in
// Uniforms.h; filled from the generated meshes and the types' placement settings).
struct TreeType {
    float4 shape;      // x: height (m), y: height of the crown's middle, z: crown radius, w: bounding radius around (0, x / 2, 0)
    float4 leafTint;   // rgb: leaf color (sRGB), multiplied with the leaf texture
    float4 barkTint;   // rgb: bark color (sRGB)
    float4 habitat;    // chance per candidate in: x forest, y forest edge, z meadow, w open ground
    float4 size;       // x, y: scale range, z: how deep the foot sits in the ground (m), w: max distance (m, 0: no limit)
    float4 extra;      // x: layer (0 canopy, 1 understory), y, z: distances (m) to the simpler meshes
};

float3 sampleSky(float3 dir, float3 sunDir, Texture2D<float4> skyView) {
    float lat = asin(clamp(dir.y, -1.0f, 1.0f));
    float az = atan2(dir.z, dir.x);   // absolute compass direction (sun and moon both light the table)
    float v = 0.5f + 0.5f * sign(lat) * sqrt(abs(lat) / (0.5f * M_PI_F));
    return skyView.SampleLevel(skySampler, float2(az / (2.0f * M_PI_F), v), 0.0f).rgb;
}

float3 srgbToLinear(float3 c) { return pow(c, 2.2f); }

// --- Object shadows (trees) from the cascaded shadow map ----------------------
struct ShadowUniforms {
    float4x4 cascades[3];   // world -> sun clip space, nearest cascade first
    float4 splits;          // xyz: far distance of each cascade (m)
    float4 texel;           // xyz: world size of one shadow texel in each cascade (m)
};

// 1 = lit, 0 = in a tree's shadow. `dist` is the distance from the camera.
float objectShadow(float3 p, float3 n, float dist, ShadowUniforms s, Texture2DArray<float> map) {
    uint c = dist < s.splits.x ? 0u : (dist < s.splits.y ? 1u : 2u);
    if (dist > s.splits.z) return 1.0f;
    float texel = s.texel[c];
    float3 q = p + n * texel * 1.5f;   // nudge along the normal so surfaces don't shadow themselves
    float4 lp = mul(s.cascades[c], float4(q, 1.0f));
    float2 uv = float2(lp.x * 0.5f + 0.5f, 0.5f - lp.y * 0.5f);
    float z = lp.z - 0.0004f;
    // 4 filtered comparisons half a texel apart: together they cover a 4×4 texel area (soft edges).
    uint mapW, mapH, mapLayers;
    map.GetDimensions(mapW, mapH, mapLayers);
    float2 ts = 0.5f / float2(mapW, mapH);
    float shadow = 0.25f * (map.SampleCmpLevelZero(shadowCompareSampler, float3(uv + float2(-ts.x, -ts.y), c), z)
                          + map.SampleCmpLevelZero(shadowCompareSampler, float3(uv + float2( ts.x, -ts.y), c), z)
                          + map.SampleCmpLevelZero(shadowCompareSampler, float3(uv + float2(-ts.x,  ts.y), c), z)
                          + map.SampleCmpLevelZero(shadowCompareSampler, float3(uv + float2( ts.x,  ts.y), c), z));
    // Fade out towards the end of the last cascade instead of stopping at a line.
    return lerp(shadow, 1.0f, smoothstep(s.splits.z * 0.8f, s.splits.z, dist));
}

ConstantBuffer<VegetationUniforms> u : register(b0);
ConstantBuffer<ShadowUniforms> shadows : register(b1);   // fragment stages
ConstantBuffer<float4> layer : register(b1);              // grass placement
RWStructuredBuffer<Blade> blades : register(u2);          // grass placement (blades)
RWStructuredBuffer<GrassBlade> clumps : register(u2);     // grass placement (clumps)
RWStructuredBuffer<uint> grassArgs : register(u3);
ConstantBuffer<uint> maxBlades : register(b4);
ConstantBuffer<uint> capacity : register(b4);
StructuredBuffer<Blade> bladesIn : register(t1);         // grass drawing
StructuredBuffer<GrassBlade> clumpsIn : register(t1);
ConstantBuffer<uint> maxBladesDrawn : register(b2);
ConstantBuffer<uint> bladeSegments : register(b3);       // grass blade vertex stage: curve segments
Texture3D<float4> vertexNoise : register(t0);             // grass vertex stages
Texture2D<float4> heightMap : register(t0);               // placement
Texture3D<float4> noise : register(t1);                   // placement
RWStructuredBuffer<Tree> trees : register(u1);            // tree placement
RWStructuredBuffer<uint> treeArgs : register(u2);         // tree placement and culling
ConstantBuffer<uint> maxTrees : register(b3);             // per tree type
ConstantBuffer<uint> typeCount : register(b4);            // tree models (1 = procedural conifer)
StructuredBuffer<Tree> treeInstances : register(t1);      // tree drawing
StructuredBuffer<MeshVertex> vertices : register(t2);     // mesh trees and grass
Texture2D<float4> cloudShadow : register(t0);             // fragment stages
Texture2D<float4> skyView : register(t1);
Texture2D<float4> terrainLighting : register(t2);
Texture3D<float4> fragmentNoise : register(t3);
Texture2DArray<float> shadowMap : register(t4);
Texture2D<float4> treeTexture : register(t5);
Texture2D<float4> shadowTreeTexture : register(t0);       // shadow pass
Texture2D<float4> cards : register(t5);
StructuredBuffer<TreeType> treeTypes : register(t6);       // tree placement, culling and drawing
StructuredBuffer<float4> specimens : register(t7);         // trees_plant
ConstantBuffer<uint> specimenCount : register(b5);

float4 hash4(int2 c, uint seed) {
    uint4 v = uint4(asuint(c), seed, seed ^ 0x9E3779B9u);
    v = v * 1664525u + 1013904223u;
    v.x += v.y * v.w; v.y += v.z * v.x; v.z += v.x * v.y; v.w += v.y * v.z;
    v ^= v >> 16u;
    v.x += v.y * v.w; v.y += v.z * v.x; v.z += v.x * v.y; v.w += v.y * v.z;
    return float4(v) * (1.0f / 4294967295.0f);
}

float groundHeight(float2 xz, float halfSize, float cell, Texture2D<float4> hm) {
    float last = float(textureSize(hm).x - 1);
    float2 g = clamp((xz + halfSize) / cell, 0.0f, last - 0.001f);
    uint2 i = uint2(floor(g));
    float2 f = g - floor(g);
    float h00 = hm[i].r, h10 = hm[i + uint2(1, 0)].r;
    float h01 = hm[i + uint2(0, 1)].r, h11 = hm[i + uint2(1, 1)].r;
    return lerp(lerp(h00, h10, f.x), lerp(h01, h11, f.x), f.y);
}

float3 groundNormal(float2 xz, float halfSize, float cell, Texture2D<float4> hm) {
    float hl = groundHeight(xz - float2(cell, 0), halfSize, cell, hm);
    float hr = groundHeight(xz + float2(cell, 0), halfSize, cell, hm);
    float hd = groundHeight(xz - float2(0, cell), halfSize, cell, hm);
    float hu = groundHeight(xz + float2(0, cell), halfSize, cell, hm);
    return normalize(float3(hl - hr, 2.0f * cell, hd - hu));
}

// Where forests grow. Must match forestDensity in Terrain.metal (which darkens the forest floor).
float forestDensity(float h, float slope, float water, float2 xz, Texture3D<float4> noise) {
    float band = smoothstep(35.0f, 60.0f, h) * (1.0f - smoothstep(100.0f, 125.0f, h));
    float flat = 1.0f - smoothstep(0.12f, 0.25f, slope);
    float dry = smoothstep(water + 5.0f, water + 9.0f, h);
    float n = saturate((noise.SampleLevel(linearRepeat, float3(xz / 180.0f, 0.83f), 0.0f).r - 0.62f) / 0.33f);
    return band * flat * dry * smoothstep(0.35f, 0.55f, n);
}

// The band just outside the forests, where bushes and young trees gather: the ground rules of
// forestDensity with its noise threshold moved outwards (it peaks where the forest fades out).
float forestEdge(float h, float slope, float water, float2 xz, Texture3D<float4> noise) {
    float band = smoothstep(35.0f, 60.0f, h) * (1.0f - smoothstep(100.0f, 125.0f, h));
    float flat = 1.0f - smoothstep(0.12f, 0.25f, slope);
    float dry = smoothstep(water + 5.0f, water + 9.0f, h);
    float n = saturate((noise.SampleLevel(linearRepeat, float3(xz / 180.0f, 0.83f), 0.0f).r - 0.62f) / 0.33f);
    return band * flat * dry * smoothstep(0.18f, 0.34f, n) * (1.0f - smoothstep(0.42f, 0.56f, n));
}

bool outsideView(float3 p, float4x4 vp, float margin) {
    float4 c = mul(vp, float4(p, 1.0f));
    return c.w <= 0.0f || abs(c.x) > c.w * margin || abs(c.y) > c.w * margin;
}

// --- Lighting shared by grass and trees ---------------------------------------

// `wrap`: how far light reaches around the surface (0 = plain Lambert). A tree crown is a volume of
// needles, not a hard shell, so its far side still catches some sun. `sheen`: strength of the waxy
// highlight on grass blades. `leak`: fraction of sunlight that still gets through the shadow of
// other branches; a crown is full of gaps, so its shaded side isn't fully cut off from the sun.
// `sunReach`: fraction of the sun that gets this far down into the grass (grassSelfShadow; 1 for trees).
float3 shadeVegetation(float3 p, float3 n, float3 albedo, float occlusion, float translucency,
                              float wrap, float sheen, float leak, float sunReach,
                              VegetationUniforms u, Texture2D<float4> cloudShadow,
                              Texture2D<float4> skyView, Texture2D<float4> terrainLighting,
                              ShadowUniforms shadows, Texture2DArray<float> shadowMap) {
    float3 L = normalize(u.sunDirection.xyz);
    float3 toCamera = u.cameraPosition.xyz - p;
    float dist = length(toCamera);
    float3 V = toCamera / dist;

    // Sunlight: through the clouds and past the mountains.
    float2 cloudUV = (p.xz - L.xz * (p.y / L.y)) / (2.0f * u.terrain.z) + 0.5f;
    float sun = cloudShadow.SampleLevel(linearClamp, cloudUV, 0.0f).r * u.sunColor.w;
    float halfSize = u.terrain.x, cell = u.terrain.y;
    float2 tuv = ((p.xz + halfSize) / cell + 0.5f) / float(textureSize(terrainLighting).x);
    float4 tl = terrainLighting.SampleLevel(linearClamp, tuv, 0.0f);
    sun *= saturate((p.y - tl.r) / (1.0f + tl.g * 0.03f) + 0.5f);
    sun *= lerp(objectShadow(p, n, dist, shadows, shadowMap), 1.0f, leak) * sunReach;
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
    return lerp(color, fogColor, hazeAmount(u.cameraPosition.xyz, p, u.wind.w));
}

// ===========================================================================
// Grass
// ===========================================================================

// Blades are cubic Bézier curves, built on the GPU every frame (the approach Ghost of Tsushima
// took): placement stores a few numbers per blade, and the vertex shader evaluates the curve.
// Three things make a field read as one surface with the ground instead of objects on it:
//  - Each blade's root color is the meadow color of the terrain under it (meadowShade), so the
//    grass is the ground, grown upwards, and fades into the bare terrain at the edge.
//  - Blades come in clumps (Voronoi cells about a meter across) that share height, lean and
//    shade, which gives the field its tufts and partings.
//  - Wind moves the curve's control points, so blades bend along their length.

// Fake self-shadowing inside the grass. Blades don't cast into the shadow map (blade-on-blade
// shadows from it were sharp, noisy streaks), so the shade a meadow casts on itself is
// approximated from how deep a point sits in the grass:
//  - Sunlight enters from above at the sun's angle and is thinned by the blades it passes
//    (Beer-Lambert over the slanted path), so the lower part of a blade sinks into shade, more
//    with a low sun and in thick grass. A little always gets through the gaps.
//  - Sky light: the deeper, the less sky shows between the blades overhead.
// `depth`: meters below the top of the grass, `density`: 0...1 how thick it is there,
// `sunHeight`: the sun direction's y. Returns x: sunlight reaching the point, y: sky visibility.
float2 grassSelfShadow(float depth, float density, float sunHeight) {
    float path = depth / max(sunHeight, 0.15f);
    float sunReach = lerp(0.2f, 1.0f, exp(-path * 3.0f * density));
    float sky = 1.0f - 0.55f * saturate(depth / 0.45f) * lerp(0.5f, 1.0f, density);
    return float2(sunReach, sky);
}

// Bit-packing helpers (four 0...1 values in a uint, 8 bits each).
uint pack4(float4 v) {
    uint4 b = uint4(round(saturate(v) * 255.0f));
    return b.x | (b.y << 8u) | (b.z << 16u) | (b.w << 24u);
}
float4 unpack4(uint p) {
    return float4(p & 255u, (p >> 8u) & 255u, (p >> 16u) & 255u, p >> 24u) / 255.0f;
}

// Nearest clump center around xz (Voronoi over a jittered grid of `size` m cells).
// xy: the center, z: distance to it, w: unused.
float4 nearestClump(float2 xz, float size, out int2 clumpCell) {
    int2 c = int2(floor(xz / size));
    float best = 1e9f;
    float2 center = xz;
    clumpCell = c;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            int2 k = c + int2(x, y);
            float2 q = (float2(k) + 0.15f + hash4(k, 5150u).xy * 0.7f) * size;
            float d = distance(xz, q);
            if (d < best) { best = d; center = q; clumpCell = k; }
        }
    }
    return float4(center, best, 0.0f);
}

// One thread per cell of a grid centered on (and snapped to) the camera, so blades keep their
// place in the world as the camera moves. `layer`: x cell size, y cells per side, z inner radius,
// w outer radius (negative for the last layer). Three layers: dense, finely curved blades near the camera, fewer, wider and
// simpler ones further out. Neighboring layers cross-fade (by dropping blades at random) over a
// band at their shared radius, so there's no ring where the density changes.
[shader("compute")] [numthreads(16, 16, 1)]
void grass_generate(uint2 gid : SV_DispatchThreadID) {
    uint n = uint(layer.y);
    if (gid.x >= n || gid.y >= n) return;
    float cellSize = layer.x;
    float3 cam = u.cameraPosition.xyz;
    int2 wc = int2(floor(cam.xz / cellSize)) + int2(gid) - int2(n / 2);
    float4 r = hash4(wc, uint(cellSize * 1000.0f));
    float4 r2 = hash4(wc, 77u + uint(cellSize * 1000.0f));
    float2 xz = (float2(wc) + r.xy) * cellSize;
    float d = distance(xz, cam.xz);
    float halfSize = u.terrain.x, cell = u.terrain.y;
    // `layer.w` is negative for the last layer, whose blades shrink into the ground instead.
    bool last = layer.w < 0.0f;
    float inner = layer.z, outer = abs(layer.w);
    // Cross-fade over ±20% of each shared radius: this layer's share rises across its inner
    // radius and falls across its outer one, as the neighbor's does the other way.
    float bandIn = inner * 0.2f, bandOut = last ? 0.0f : outer * 0.2f;
    if (d < inner - bandIn || d > outer + bandOut || any(abs(xz) > halfSize - 2.0f)) return;
    float keep = inner > 0.0f ? smoothstep(inner - bandIn, inner + bandIn, d) : 1.0f;
    if (!last) keep *= 1.0f - smoothstep(outer - bandOut, outer + bandOut, d);

    // Clumps: blades lean towards their clump's center a little and share its character.
    int2 clumpCell;
    float4 clump = nearestClump(xz, 1.1f, clumpCell);
    float4 cr = hash4(clumpCell, 911u);
    xz = lerp(xz, clump.xy, 0.15f);

    float h = groundHeight(xz, halfSize, cell, heightMap);
    float3 nrm = groundNormal(xz, halfSize, cell, heightMap);
    float slope = 1.0f - nrm.y;
    float water = u.sunDirection.w;
    // Same rules as the grass material: not on steep rock, not up in the snow, not on the beach.
    float density = (1.0f - smoothstep(0.16f, 0.30f, slope)) * (1.0f - smoothstep(125.0f, 150.0f, h))
                  * smoothstep(water + 3.5f, water + 6.0f, h);
    // Fuller and thinner areas, and the odd parting between clumps.
    float patches = noise.SampleLevel(linearRepeat, float3(xz / 40.0f, 0.27f), 0.0f).r;
    density *= 0.7f + 0.3f * smoothstep(0.55f, 0.85f, patches);
    density *= 1.0f - 0.35f * smoothstep(0.35f, 0.55f, clump.z / 1.1f);
    if (r.z > density * keep) return;

    float3 root = float3(xz.x, h - 0.02f, xz.y);
    if (outsideView(root + float3(0, 0.4f, 0), u.viewProjection, 1.15f)) return;

    // Blades shrink into the ground at the outer edge of the last layer.
    float fade = last ? 1.0f - smoothstep(outer * 0.7f, outer, d) : 1.0f;
    float clumpHeight = lerp(0.65f, 1.3f, cr.x);
    float height = lerp(0.28f, 0.62f, r.w) * clumpHeight * (0.65f + 0.35f * density) * fade;
    if (height < 0.03f) return;

    uint index = atomicAdd(grassArgs, 1, 1u);
    if (index >= maxBlades) return;

    // The ground's color here, exactly as the terrain shader computes it for its grass.
    float macro = noise.SampleLevel(linearRepeat, float3(xz / 230.0f, 0.37f), 0.0f).r;
    float macro2 = noise.SampleLevel(linearRepeat, float3(xz / 61.0f, 0.71f), 0.0f).r;
    float3 ground = MEADOW_ALBEDO * meadowShade(h, macro, macro2) * forestFloor(forestDensity(h, slope, water, xz, noise));

    // Facing: mostly the clump's own direction, so blades in a tuft lean together; leaning out
    // from the center for the blades at its edge.
    float2 out2 = xz - clump.xy;
    float outward = atan2(out2.y, out2.x);
    float facing = lerp(cr.y * 2.0f * M_PI_F, outward, smoothstep(0.2f, 0.7f, clump.z)) + (r2.x - 0.5f) * 1.6f;
    // Color variation: per clump and a little per blade.
    float variation = saturate(lerp(r2.y, cr.z, 0.7f));

    Blade b;
    b.base = float4(root, height);
    b.facing = facing;
    b.width = cellSize * 0.24f * lerp(0.8f, 1.2f, r2.w);
    b.color = pack4(float4(sqrt(ground * 2.0f), variation));   // sqrt: more precision for dark colors
    // Lean of the tip (0...1 → 5°...45°), grass density here (for the self-shadowing), sway phase, clump shade.
    b.params = pack4(float4(saturate(cr.w * 0.6f + r2.z * 0.4f), density, r2.z, cr.x));
    blades[index] = b;
}

struct GrassOut {
    float4 position : SV_Position;
    float3 worldPos;
    float3 normal;
    float t;               // 0 at the root, 1 at the tip
    nointerpolation float3 ground;
    nointerpolation float4 variation;   // x: color variation, y: clump shade, z: grass density, w: height (m)
};

// The blade's cubic Bézier curve: point and tangent at t.
void bezier(float3 p0, float3 p1, float3 p2, float3 p3, float t, out float3 p, out float3 tangent) {
    float s = 1.0f - t;
    p = s * s * s * p0 + 3.0f * s * s * t * p1 + 3.0f * s * t * t * p2 + t * t * t * p3;
    tangent = 3.0f * s * s * (p1 - p0) + 6.0f * s * t * (p2 - p1) + 3.0f * t * t * (p3 - p2);
}

// Triangle strip of 2 × bladeSegments + 1 vertices: pairs across the blade up the curve, then the tip.
[shader("vertex")]
GrassOut grass_vertex(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    GrassOut o;
    if (iid >= maxBladesDrawn) { o.position = float4(2, 2, 2, 1); return o; }
    Blade b = bladesIn[iid];
    float4 params = unpack4(b.params);
    uint segments = bladeSegments;
    float t = vid >= 2u * segments ? 1.0f : float(vid / 2u) / float(segments);
    float side = vid >= 2u * segments ? 0.0f : ((vid & 1u) != 0u ? 1.0f : -1.0f);

    float3 right = float3(cos(b.facing), 0.0f, sin(b.facing));
    float3 forward = float3(-right.z, 0.0f, right.x);
    float3 up = float3(0, 1, 0);
    float height = b.base.w;
    float3 p0 = b.base.xyz;

    // Rest shape: upright at the root, the tip leaning forward by 5°...45°, and the middle bowed.
    float lean = lerp(0.09f, 0.8f, params.x);
    float3 tip = up * cos(lean) + forward * sin(lean);
    float bow = lerp(0.1f, 0.35f, frac(b.facing * 7.31f));   // random per blade

    // Wind: gusts rolling across the field plus each blade's own sway push the tip downwind; the
    // tip then drops so the blade keeps its length, and the middle follows half as far.
    float time = u.cameraPosition.w;
    float2 windDir = u.wind.xy;
    float gust = vertexNoise.SampleLevel(linearRepeat, float3((p0.xz - windDir * time * 4.0f) / 25.0f, 0.5f), 0.0f).r;
    float phase = params.z * 6.2832f;
    float sway = 0.5f + 0.5f * sin(time * 1.9f + phase + dot(p0.xz, windDir) * 0.35f);
    float flutter = sin(time * 7.0f + phase * 3.0f) * 0.04f;
    float push = (0.12f + sway * 0.25f + saturate((gust - 0.55f) * 2.5f) * 0.8f) * u.wind.z + flutter;
    float3 wind3 = float3(windDir.x, 0.0f, windDir.y);
    float3 chord = normalize(tip + wind3 * push);

    float3 p3 = p0 + chord * height;
    float3 p1 = p0 + up * height * 0.35f;
    float3 p2 = p0 + (up * 0.7f + chord * 0.2f) * height + (forward + wind3 * push * 0.5f) * bow * height;

    float3 p, tangent;
    bezier(p0, p1, p2, p3, t, p, tangent);
    tangent = normalize(tangent);

    // Width: a narrow base, widest a little way up, then tapering slowly to the point.
    float width = b.width * pow(saturate(1.0f - t), 0.6f) * smoothstep(-0.4f, 0.15f, t);
    // Seen edge-on a blade would thin to nothing and flicker: widen it a little as it turns away.
    float3 toCamera = normalize(u.cameraPosition.xyz - p0);
    float edgeOn = 1.0f - abs(dot(normalize(cross(tangent, right)), toCamera));
    width *= 1.0f + 0.6f * edgeOn * edgeOn;
    p += right * side * width;

    o.position = mul(u.viewProjection, float4(p, 1.0f));
    o.worldPos = p;
    // The face points forward, bending upwards with the blade; tilting it across the width rounds
    // the shading as if the blade were folded along its midrib.
    float3 n = normalize(cross(right, tangent));
    o.normal = normalize(n + right * side * 0.45f + up * 0.25f);
    o.t = t;
    float4 color = unpack4(b.color);
    o.ground = color.rgb * color.rgb * 0.5f;
    o.variation = float4(color.a, params.w, params.y, height);
    return o;
}

[shader("fragment")]
float4 grass_fragment(GrassOut i, bool frontFacing : SV_IsFrontFace) : SV_Target {
    // Turn the normal towards the viewer for the blade's back face, but only sideways: flipping the
    // whole vector would also point its upward tilt into the ground and turn the blade black.
    float3 n = normalize(i.normal);
    if (!frontFacing) n.xz = -n.xz;
    // The ground's own color at the root, lighter and a touch yellower towards the tip (younger,
    // thinner tissue); per clump a little lusher or drier, and straw-colored tips in the driest.
    float v = i.variation.x;
    float3 tipTint = lerp(float3(1.05f, 1.18f, 1.0f), float3(1.3f, 1.2f, 0.85f), v * v);
    float3 albedo = i.ground * lerp(float3(0.8f), tipTint, smoothstep(0.0f, 1.0f, i.t));
    albedo *= lerp(0.85f, 1.12f, i.variation.y);
    float3 straw = MEADOW_ALBEDO * float3(2.4f, 1.6f, 1.3f);
    albedo = lerp(albedo, straw, smoothstep(0.8f, 1.0f, v) * smoothstep(0.4f, 1.0f, i.t) * 0.7f);
    // Shade from the blades around it (no shadow map, see grassSelfShadow). The ground's own
    // occlusion (hollows, slopes) comes in through the terrain lighting in shadeVegetation.
    float2 self = grassSelfShadow((1.0f - i.t) * i.variation.w, i.variation.z, normalize(u.sunDirection.xyz).y);
    float3 c = shadeVegetation(i.worldPos, n, albedo, self.y, 0.35f, 0.0f, 0.1f, 0.0f, self.x,
                               u, cloudShadow, skyView, terrainLighting, shadows, shadowMap);
    return float4(c, 1.0f);
}

// ===========================================================================
// Trees and bushes, placed once at startup (again when the tree editor changes the types)
// ===========================================================================

// Two layers: the canopy (trees, one candidate per 4.5 m cell) and the understory (bushes, one
// per 3 m cell, so they grow between and under the trees rather than competing for their
// cells). The types of a layer share its candidates: each type's chance there is its habitat
// weights (TreeType.habitat) times the kind of ground, and a candidate takes one type in
// proportion to those chances. With the default weights (glTF or procedural trees) this is the
// old rule: forest × 0.85 plus a few lone trees.
[shader("compute")] [numthreads(16, 16, 1)]
void trees_generate(uint3 gid : SV_DispatchThreadID) {
    uint layerIndex = gid.z;
    float spacing = layerIndex == 0u ? 4.5f : 3.0f;
    float halfSize = u.terrain.x, cell = u.terrain.y;
    uint n = uint(2.0f * halfSize / spacing);
    if (gid.x >= n || gid.y >= n) return;
    float4 r = hash4(int2(gid.xy), layerIndex == 0u ? 991u : 4711u);
    float2 xz = (float2(gid.xy) + 0.15f + r.xy * 0.7f) * spacing - halfSize;
    float h = groundHeight(xz, halfSize, cell, heightMap);
    float slope = 1.0f - groundNormal(xz, halfSize, cell, heightMap).y;
    float water = u.sunDirection.w;
    float forest = forestDensity(h, slope, water, xz, noise);
    float edge = forestEdge(h, slope, water, xz, noise);
    // Open grassland: the rules of the grass (not on rock, snow or the beach), outside the
    // forests, and in loose groups rather than evenly sprinkled.
    float meadow = (1.0f - smoothstep(0.16f, 0.30f, slope)) * (1.0f - smoothstep(125.0f, 150.0f, h))
                 * smoothstep(water + 3.5f, water + 6.0f, h) * (1.0f - smoothstep(0.05f, 0.3f, forest));
    meadow *= smoothstep(0.4f, 0.7f, noise.SampleLevel(linearRepeat, float3(xz / 45.0f, 0.37f), 0.0f).g);
    // Any gentle, dry ground below the tree line (lone trees).
    float open = (1.0f - smoothstep(0.1f, 0.2f, slope)) * smoothstep(water + 5.0f, water + 9.0f, h)
               * (1.0f - smoothstep(110.0f, 130.0f, h));
    float4 ground = float4(forest, edge, meadow, open);

    float total = 0.0f;
    for (uint t = 0; t < typeCount; t++)
        if (uint(treeTypes[t].extra.x) == layerIndex) total += dot(treeTypes[t].habitat, ground);
    if (r.z >= total) return;
    uint type = 0;
    float sum = 0.0f;
    for (uint t = 0; t < typeCount; t++) {
        if (uint(treeTypes[t].extra.x) != layerIndex) continue;
        sum += dot(treeTypes[t].habitat, ground);
        type = t;
        if (r.z < sum) break;
    }

    // Each tree type has its own block of `maxTrees` slots and its own indirect draw arguments
    // (5 words each, the layout of an indexed draw; the instance count is the second word).
    float4 r2 = hash4(int2(gid.xy), layerIndex == 0u ? 1337u : 2029u);
    uint index = atomicAdd(treeArgs, type * 5u + 1u, 1u);
    if (index >= maxTrees) return;
    index += type * maxTrees;
    TreeType ti = treeTypes[type];
    trees[index].base = float4(xz.x, h - ti.size.z, xz.y, lerp(ti.size.x, ti.size.y, r.w));
    trees[index].shape = float4(r2.x * 6.28f, r2.y, r2.z * 6.28f, float(type));
}

// Trees planted by hand (the editor's "Plant" button, the snapshot lineup): per specimen
// x, z, type and scale. Set on the ground like the scattered ones, at the end of their type's block.
[shader("compute")] [numthreads(64, 1, 1)]
void trees_plant(uint3 gid : SV_DispatchThreadID) {
    if (gid.x >= specimenCount) return;
    float4 sp = specimens[gid.x];
    uint type = min(uint(sp.z), typeCount - 1u);
    float h = groundHeight(sp.xy, u.terrain.x, u.terrain.y, heightMap);
    uint index = atomicAdd(treeArgs, type * 5u + 1u, 1u);
    if (index >= maxTrees) return;
    float4 r = hash4(int2(int(gid.x), int(type)), 55u);
    trees[type * maxTrees + index].base = float4(sp.x, h - treeTypes[type].size.z, sp.y, sp.w);
    trees[type * maxTrees + index].shape = float4(r.x * 6.28f, 0.5f, r.z * 6.28f, float(type));
}

// Whether a sphere is at least partly inside a view: tested against the six planes of its
// view-projection matrix (works for perspective and orthographic projections alike).
bool sphereInView(float3 center, float radius, float4x4 m) {
    float4 r0 = m[0], r1 = m[1], r2 = m[2], r3 = m[3];   // rows
    float4 planes[6] = { r3 + r0, r3 - r0, r3 + r1, r3 - r1, r2, r3 - r2 };   // Metal depth is 0...1
    for (uint k = 0; k < 6; k++) {
        if (dot(planes[k].xyz, center) + planes[k].w < -radius * length(planes[k].xyz)) return false;
    }
    return true;
}

// Per frame: copies the trees inside each view into that view's list (culledTrees), counting them in
// its draw arguments. Views: camera, then the shadow cascades. A tree is kept if its bounding sphere
// is inside the view (and within its type's draw distance). Types with several meshes (levels of
// detail) have a list per mesh: the full one near the camera, simpler ones from the type's LOD
// distances on (decided by the distance to the camera in every view, so a tree's shadow comes
// from the mesh that is drawn).
// info: x slots per type, y tree types, z views, w meshes per type (1 or 3).
struct CullViews {
    float4x4 m[4];   // camera, then the shadow cascades
    float4 camera;   // xyz: camera position
};

StructuredBuffer<Tree> placedTrees : register(t0);
RWStructuredBuffer<Tree> culled : register(u1);
ConstantBuffer<CullViews> views : register(b3);
ConstantBuffer<uint4> info : register(b4);
StructuredBuffer<uint> placed : register(t5);

[shader("compute")] [numthreads(64, 1, 1)]
void trees_cull(uint2 gid : SV_DispatchThreadID) {
    uint type = gid.y, slot = gid.x, capacity = info.x, types = info.y;
    if (type >= types || slot >= placed[type * 5u + 1u]) return;
    Tree tree = placedTrees[type * capacity + slot];
    TreeType ti = treeTypes[type];
    float s = tree.base.w;
    float3 center = tree.base.xyz + float3(0.0f, ti.shape.x * 0.5f * s, 0.0f);
    float radius = ti.shape.w * s;
    float dist = distance(center, views.camera.xyz);
    if (ti.size.w > 0.0f && dist > ti.size.w + radius) return;
    uint lods = info.w, parts = types * lods;
    uint level = dist > ti.extra.z ? 2u : (dist > ti.extra.y ? 1u : 0u);
    uint part = type * lods + min(level, lods - 1u);
    for (uint v = 0; v < info.z; v++) {
        if (!sphereInView(center, radius, views.m[v])) continue;
        uint list = v * parts + part;
        uint index = atomicAdd(treeArgs, list * 5u + 1u, 1u);
        culled[list * capacity + index] = tree;
    }
}

struct TreeOut {
    float4 position : SV_Position;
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
static const uint treeTiers = 5;
static const uint treeSides = 10;
static const float treeHeight = 13.5f;   // tip of the top tier before scaling (m)

[shader("vertex")]
TreeOut tree_vertex(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    Tree tree = treeInstances[iid];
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
        float base = lerp(1.9f, 9.4f, f);
        float top = base + (tier == treeTiers - 1 ? 4.1f : 3.1f);
        float R = lerp(3.0f, 1.1f, f) * (0.9f + 0.2f * tree.shape.y);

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
        float spoke = ((side & 1u) != 0 ? 0.72f : 1.0f) * (0.82f + 0.36f * h);
        if (ring == 0) {
            float ac = (float(tri) + 0.5f) / float(treeSides) * 2.0f * M_PI_F + float(tier) * 0.9f;
            local = float3(0.0f, top, 0.0f);
            normal = normalize(float3(cos(ac), 1.6f, sin(ac)));
            branch = float(tri) + 0.5f;
        } else if (ring == 1) {
            // The middle ring sits above the straight line from center to rim: branches rise from
            // the trunk, then bend down towards their tips.
            local = float3(cos(a) * R * 0.5f * spoke, lerp(top, base, 0.42f), sin(a) * R * 0.5f * spoke);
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
    local.xz = mul(local.xz, Rm);
    normal.xz = mul(normal.xz, Rm);
    float heightFraction = local.y / treeHeight;
    float time = u.cameraPosition.w;
    float sway = sin(time * 0.9f + tree.shape.z) * 0.12f * u.wind.z * heightFraction * heightFraction;
    // Branch tips flutter a little on their own.
    float flutter = sin(time * 2.7f + tree.shape.z * 3.0f + branch * 1.7f) * 0.04f * u.wind.z * radial;
    float3 p = tree.base.xyz + local * s + float3(u.wind.x, 0.0f, u.wind.y) * (sway * 1.3f + flutter) * s;

    TreeOut o;
    o.position = mul(u.viewProjection, float4(p, 1.0f));
    o.worldPos = p;
    o.normal = normal;
    o.heightFraction = heightFraction;
    o.foliage = foliage;
    o.variation = tree.shape.y;
    o.radial = radial;
    o.branch = branch;
    return o;
}

[shader("fragment")]
float4 tree_fragment(TreeOut i) : SV_Target {
    float3 n = normalize(i.normal);
    float3 albedo;
    float occlusion, translucency = 0.0f;
    if (i.foliage > 0.5f) {
        // Along each branch the needles are dense; between branches you see into the dark crown.
        float ridge = 0.5f + 0.5f * cos(i.branch * 2.0f * M_PI_F);
        float clumps = fragmentNoise.SampleLevel(linearRepeat, i.worldPos * 0.8f, 0.0f).g * 0.6f
                     + fragmentNoise.SampleLevel(linearRepeat, i.worldPos * 2.3f, 0.0f).r * 0.4f;
        float coarse = fragmentNoise.SampleLevel(linearRepeat, i.worldPos * 0.21f, 0.0f).b;
        // Per tree: from blue-green spruce to warmer yellow-green pine.
        float3 old = lerp(float3(0.10f, 0.18f, 0.14f), float3(0.17f, 0.24f, 0.10f), i.variation);
        // Fresh growth at the branch tips is lighter and yellower.
        float3 fresh = lerp(float3(0.22f, 0.32f, 0.16f), float3(0.33f, 0.39f, 0.15f), i.variation);
        float tips = smoothstep(0.6f, 1.0f, i.radial) * smoothstep(0.35f, 0.75f, clumps * 0.6f + ridge * 0.4f);
        albedo = srgbToLinear(lerp(old, fresh, tips * 0.7f) * (0.75f + 0.5f * coarse));

        // Seen from below, a tier shows its shaded underside. The geometric normal (turned towards
        // the camera) points down there.
        float3 g = normalize(cross(ddx(i.worldPos), ddy(i.worldPos)));
        float3 V = normalize(u.cameraPosition.xyz - i.worldPos);
        if (dot(g, V) < 0.0f) g = -g;
        float underside = smoothstep(0.05f, -0.35f, g.y);
        n = normalize(lerp(n, float3(n.x, -abs(n.y), n.z), underside));
        n = normalize(n + (float3(clumps, 0.5f, 1.0f - clumps) - 0.5f) * 0.7f);

        // Inside the crown and under the tiers above, little skylight gets i.
        occlusion = lerp(0.4f, 1.0f, pow(i.radial, 0.7f)) * lerp(0.7f, 1.0f, i.heightFraction)
                  * (0.7f + 0.3f * ridge) * (1.0f - 0.4f * underside);
        translucency = lerp(0.2f, 0.55f, i.radial);
    } else {
        // Bark: darker grooves running up the trunk.
        float grooves = fragmentNoise.SampleLevel(linearRepeat, i.worldPos * float3(3.0f, 0.4f, 3.0f), 0.0f).r;
        albedo = srgbToLinear(float3(0.29f, 0.21f, 0.15f) * (0.6f + 0.6f * grooves));
        occlusion = 0.35f;
    }
    float3 c = shadeVegetation(i.worldPos, n, albedo, occlusion, translucency, i.foliage * 0.45f, 0.0f,
                               i.foliage * lerp(0.12f, 0.3f, i.radial), 1.0f,
                               u, cloudShadow, skyView, terrainLighting, shadows, shadowMap);
    return float4(c, 1.0f);
}

// ===========================================================================
// Mesh trees: the generated types (vegetation/TreeGenerator), or the glTF models when there are
// none, drawn instead of the procedural conifer. Same instance data (Tree) and lighting as above.
// ===========================================================================


struct TreeMeshOut {
    float4 position : SV_Position;
    float3 worldPos;
    float3 normal;
    float3 crown;          // from the middle of the crown to this vertex (m, unscaled)
    float2 uv;
    float heightFraction;
    float variation;
    nointerpolation uint type;
};

// Leaf card and bark: anisoRepeat (mipmapped, 4× anisotropic).

// The texture's left part is a leaf card (cut out by alpha), the right strip is bark.
bool isLeaf(float2 uv) { return uv.x < 0.65f; }

// Alpha for the cut-out test. Mipmaps average leaf edges with the transparent background, so
// distant crowns would thin out and vanish; boosting alpha with the mip level keeps them full.
float leafAlpha(Texture2D<float4> tex, float2 uv, float a) {
    float lod = tex.CalculateLevelOfDetailUnclamped(anisoRepeat, uv);
    return a * (1.0f + max(lod, 0.0f) * 0.3f);
}

[shader("vertex")]
TreeMeshOut tree_mesh_vertex(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    Tree tree = treeInstances[iid];
    MeshVertex v = vertices[vid];
    uint type = uint(tree.shape.w);
    TreeType ti = treeTypes[type];
    float s = tree.base.w;
    // Types with a draw distance (small bushes) shrink away towards it instead of popping out.
    if (ti.size.w > 0.0f)
        s *= 1.0f - smoothstep(ti.size.w * 0.8f, ti.size.w, distance(tree.base.xyz, u.cameraPosition.xyz));
    float3 local = float3(v.position), normal = float3(v.normal);
    // From the middle of the crown, in crown radii (1 at its outside).
    float3 crown = (local - float3(0.0f, ti.shape.y, 0.0f)) / ti.shape.z;

    float rot = tree.shape.x;
    float2x2 Rm = float2x2(float2(cos(rot), sin(rot)), float2(-sin(rot), cos(rot)));
    local.xz = mul(local.xz, Rm);
    normal.xz = mul(normal.xz, Rm);
    crown.xz = mul(crown.xz, Rm);

    // Whole tree sways, more towards the top; leaves flutter a little on their own.
    float heightFraction = saturate(local.y / ti.shape.x);
    float time = u.cameraPosition.w;
    float sway = sin(time * 0.9f + tree.shape.z) * 0.12f * u.wind.z * heightFraction * heightFraction;
    float leaf = isLeaf(v.uv) ? 1.0f : 0.0f;
    float flutter = sin(time * 3.1f + tree.shape.z * 3.0f + dot(local, float3(1.7f, 1.1f, 1.3f))) * 0.05f * u.wind.z * leaf;
    float3 p = tree.base.xyz + local * s + float3(u.wind.x, 0.0f, u.wind.y) * (sway * 1.3f + flutter) * s;

    TreeMeshOut o;
    o.position = mul(u.viewProjection, float4(p, 1.0f));
    o.worldPos = p;
    o.normal = normal;
    o.crown = crown;
    o.uv = v.uv;
    o.heightFraction = heightFraction;
    o.variation = tree.shape.y;
    o.type = type;
    return o;
}

[shader("fragment")]
float4 tree_mesh_fragment(TreeMeshOut i, bool front : SV_IsFrontFace) : SV_Target {
    float4 tex = treeTexture.Sample(anisoRepeat, i.uv);
    bool leaf = isLeaf(i.uv);
    if (leaf && leafAlpha(treeTexture, i.uv, tex.a) < 0.5f) discard;

    float3 n = normalize(i.normal);
    if (!front) n = -n;   // leaf cards are two-sided
    // The generated types color the shared atlas with their own leaf and bark colors (white for
    // the glTF models, whose texture is already colored).
    TreeType ti = treeTypes[i.type];
    float3 albedo = srgbToLinear(tex.rgb * (leaf ? ti.leafTint.rgb : ti.barkTint.rgb));
    float occlusion, translucency = 0.0f, wrap = 0.0f, leak = 0.0f;
    if (leaf) {
        // A crown is a rough ball of leaves: bend the flat cards' normals outwards from its middle,
        // so it's lit as a volume instead of a scatter of random flat planes.
        float3 outward = normalize(i.crown + float3(0.0f, 0.125f, 0.0f));
        n = normalize(n * 0.5f + outward);
        // Per tree: a little more blue-green or yellow-green.
        albedo *= lerp(float3(0.85f, 1.0f, 0.95f), float3(1.1f, 1.02f, 0.8f), i.variation);
        // Deep inside the crown and low down, little skylight gets i.
        float depth = saturate(length(i.crown));
        occlusion = lerp(0.45f, 1.0f, depth) * lerp(0.7f, 1.0f, i.heightFraction);
        translucency = 0.5f;
        wrap = 0.45f;
        leak = lerp(0.1f, 0.25f, depth);
    } else {
        occlusion = 0.4f;
    }
    float3 c = shadeVegetation(i.worldPos, n, albedo, occlusion, translucency, wrap, 0.0f, leak, 1.0f,
                               u, cloudShadow, skyView, terrainLighting, shadows, shadowMap);
    return float4(c, 1.0f);
}

// Shadow map pass: only the cut-out test, so leaves cast leaf-shaped shadows.
[shader("fragment")]
void tree_mesh_shadow_fragment(TreeMeshOut i) {
    if (isLeaf(i.uv) && leafAlpha(shadowTreeTexture, i.uv, shadowTreeTexture.Sample(anisoRepeat, i.uv).a) < 0.5f)
        discard;
}

// ===========================================================================
// Mesh grass (clumps of alpha-cut cards loaded by MeshAssets.swift), placed around the camera every
// frame instead of the procedural blades when the models are found. Instances use GrassBlade:
// base = (root, scale), shape = (rotation, type, color variation, sway phase).
// ===========================================================================

// Clump types, in the order of MeshAssets.grassFiles.
static const uint grassGreenA = 0, grassGreenB = 1, grassTall = 2, grassDry = 3, grassSeeds = 4,
              flowersYellow = 5, flowersBlue = 6, flowersOrange = 7, grassReeds = 8;
static const uint grassClumpTypes = 9;

// `layer`: x cell size, y cells per side, z inner radius (unused), w outer radius.
// Each type has its own block of `capacity` slots and its own indexed draw arguments (5 words).
[shader("compute")] [numthreads(16, 16, 1)]
void grass_mesh_generate(uint2 gid : SV_DispatchThreadID) {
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
    float reedPatch = noise.SampleLevel(linearRepeat, float3(xz / 22.0f, 0.43f), 0.0f).g;
    float reeds = smoothstep(water - 0.6f, water - 0.2f, h) * (1.0f - smoothstep(water + 1.5f, water + 2.5f, h))
                * (1.0f - smoothstep(0.12f, 0.22f, slope)) * smoothstep(0.55f, 0.7f, reedPatch);
    // Flowers: the same rules as the grass material and the blades (not on rock, snow or the beach).
    float density = (1.0f - smoothstep(0.16f, 0.30f, slope)) * (1.0f - smoothstep(125.0f, 150.0f, h))
                  * smoothstep(water + 3.5f, water + 6.0f, h);
    float patches = noise.SampleLevel(linearRepeat, float3(xz / 40.0f, 0.27f), 0.0f).r;
    density *= 0.45f + 0.55f * smoothstep(0.6f, 0.85f, patches);

    uint type;
    if (r.z < reeds * 0.8f) {
        type = grassReeds;
    } else if (r.z < density) {
        // Color variation as for the blades: mostly per patch, a little per clump.
        float tint = noise.SampleLevel(linearRepeat, float3(xz / 14.0f, 0.61f), 0.0f).g;
        float variation = saturate(lerp(r2.y, smoothstep(0.3f, 0.8f, tint), 0.6f));
        float flowerPatch = noise.SampleLevel(linearRepeat, float3(xz / 35.0f, 0.13f), 0.0f).b;
        float flowerKind = noise.SampleLevel(linearRepeat, float3(xz / 70.0f, 0.89f), 0.0f).r;
        // The grass itself is Bézier blades (grass_generate); the clump models add the wildflowers
        // in meadow patches (each patch mostly one kind) and seed heads in the dry ones.
        if (r2.w < smoothstep(0.6f, 0.8f, flowerPatch) * 0.6f && h < 110.0f) {
            type = flowerKind < 0.45f ? flowersYellow : (flowerKind < 0.6f ? flowersBlue : flowersOrange);
        } else if (variation > 0.8f && r2.w < 0.25f) {
            type = grassSeeds;
        } else {
            return;
        }
    } else {
        return;
    }

    // Clumps shrink to nothing at the outer edge, so the grass fades into the ground texture.
    float fade = 1.0f - smoothstep(layer.w * 0.65f, layer.w, d);
    float scale = lerp(0.6f, 1.05f, r.w) * (type == grassReeds ? 1.0f : 0.7f + 0.3f * density) * fade;
    if (scale < 0.05f) return;
    float3 root = float3(xz.x, h - 0.05f, xz.y);
    // Clumps are up to ~5 m across and 2 m tall.
    if (!sphereInView(root + float3(0.0f, 0.6f, 0.0f) * scale, 2.8f * scale, u.viewProjection)) return;

    uint index = atomicAdd(grassArgs, type * 5u + 1u, 1u);
    if (index >= capacity) return;
    float tint = noise.SampleLevel(linearRepeat, float3(xz / 14.0f, 0.61f), 0.0f).g;
    clumps[type * capacity + index].base = float4(root, scale);
    clumps[type * capacity + index].shape = float4(r2.x * 2.0f * M_PI_F, float(type),
                                                   saturate(lerp(r2.y, smoothstep(0.3f, 0.8f, tint), 0.6f)), r2.z * 6.28f);
}

struct GrassMeshOut {
    float4 position : SV_Position;
    float3 worldPos;
    float3 normal;
    float2 uv;
    float t;              // 0 at the ground, 1 at about the top of the clump
    float variation;
};

// Grass cards: anisoClamp (mipmapped, 4× anisotropic).

// Cut-out alpha, boosted a little with the mip level so stems don't vanish too soon. Only a
// little: the cards are mostly empty space between thin stems, so in small mips almost every
// texel is partly covered, and a strong boost turns whole cards into solid blobs.
float cardAlpha(Texture2D<float4> tex, float2 uv, float a) {
    float lod = tex.CalculateLevelOfDetailUnclamped(anisoClamp, uv);
    return a * (1.0f + clamp(lod, 0.0f, 3.0f) * 0.12f);
}

[shader("vertex")]
GrassMeshOut grass_mesh_vertex(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    GrassBlade c = clumpsIn[iid];
    MeshVertex v = vertices[vid];
    float s = c.base.w;
    float3 local = float3(v.position), normal = float3(v.normal);
    float rot = c.shape.x;
    float2x2 Rm = float2x2(float2(cos(rot), sin(rot)), float2(-sin(rot), cos(rot)));
    local.xz = mul(local.xz, Rm);
    normal.xz = mul(normal.xz, Rm);
    float t = saturate(local.y / 1.0f);

    // Wind as for the blades: gusts rolling across the field, plus each clump's own slow sway.
    // The bend grows with height, so the roots stay put.
    float time = u.cameraPosition.w;
    float2 windDir = u.wind.xy;
    float3 root = c.base.xyz;
    float gust = vertexNoise.SampleLevel(linearRepeat, float3((root.xz - windDir * time * 4.0f) / 25.0f, 0.5f), 0.0f).r;
    float sway = 0.5f + 0.5f * sin(time * 1.8f + c.shape.w + dot(root.xz + local.xz, windDir) * 0.35f);
    float bend = (0.1f + (sway * 0.3f + saturate((gust - 0.6f) * 3.0f)) * u.wind.z) * t * t;
    float3 p = root + local * s;
    p += float3(windDir.x, 0.0f, windDir.y) * bend * local.y * s * 0.6f;
    p.y -= bend * bend * local.y * s * 0.15f;

    GrassMeshOut o;
    o.position = mul(u.viewProjection, float4(p, 1.0f));
    o.worldPos = p;
    // Cards are flat: lean their normals upwards so a clump is lit like a soft tuft, not a set of
    // planes that flip between bright and dark as they turn.
    o.normal = normalize(normal + float3(0.0f, 1.2f, 0.0f));
    o.uv = v.uv;
    o.t = t;
    o.variation = c.shape.z;
    return o;
}

[shader("fragment")]
float4 grass_mesh_fragment(GrassMeshOut i, bool front : SV_IsFrontFace) : SV_Target {
    float4 tex = cards.Sample(anisoClamp, i.uv);
    if (cardAlpha(cards, i.uv, tex.a) < 0.4f) discard;
    // Back faces: turn the normal towards the viewer sideways only (as for the blades).
    float3 n = normalize(i.normal);
    if (!front) n.xz = -n.xz;
    // Near the root the clump takes the meadow's color, so it grows out of the grass around it.
    float3 albedo = srgbToLinear(tex.rgb) * float3(0.85f, 0.92f, 0.85f);
    albedo = lerp(MEADOW_ALBEDO, albedo, smoothstep(0.0f, 0.45f, i.t));
    // Per patch: a touch lusher or drier.
    albedo *= lerp(float3(0.9f, 1.02f, 0.9f), float3(1.1f, 1.0f, 0.8f), i.variation);
    // Shaded inside like the blades around it (the clumps are ~0.5 m tall where they meet the grass).
    float2 self = grassSelfShadow(saturate(0.55f - i.t * 0.6f), 0.8f, normalize(u.sunDirection.xyz).y);
    // Translucency kept low: more made the clumps glow about twice as bright as the ground they stand on.
    float3 c = shadeVegetation(i.worldPos, n, albedo, self.y, 0.25f, 0.0f, 0.05f, 0.0f, self.x,
                               u, cloudShadow, skyView, terrainLighting, shadows, shadowMap);
    return float4(c, 1.0f);
}

