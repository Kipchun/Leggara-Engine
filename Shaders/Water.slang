#include "_Common.slang"

// --- Sky lookup (shared with Sky.slang): radiance of the sky in a direction, from the sky view table.
float3 sampleSky(float3 dir, float3 sunDir, Texture2D<float4> skyView) {
    float lat = asin(clamp(dir.y, -1.0f, 1.0f));
    float az = atan2(dir.z, dir.x);   // absolute compass direction (sun and moon both light the table)
    float v = 0.5f + 0.5f * sign(lat) * sqrt(abs(lat) / (0.5f * M_PI_F));
    return skyView.SampleLevel(skySampler, float2(az / (2.0f * M_PI_F), v), 0.0f).rgb;
}

// Colors are picked as they look on screen (sRGB); lighting needs them in linear light.
float3 srgbToLinear(float3 c) { return pow(c, 2.2f); }

// --- Object shadows (trees and grass) from the cascaded shadow map -------------
struct ShadowUniforms {
    float4x4 cascades[3];   // world -> sun clip space, nearest cascade first
    float4 splits;          // xyz: far distance of each cascade (m)
    float4 texel;           // xyz: world size of one shadow texel in each cascade (m)
};

// 1 = lit, 0 = in a tree's or grass blade's shadow. `dist` is the distance from the camera.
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

// --- Terrain shadow lookup (built once by terrain_lighting in Terrain.metal).
// r: shadow height, g: distance to the shadow caster, b: ambient occlusion.

// How much the terrain lets the sun reach point p (ground or air): 0 in a mountain's shadow, 1 in sun.
float terrainSunVisibility(float3 p, float halfSize, float cell, Texture2D<float4> lighting) {
    float2 uv = ((p.xz + halfSize) / cell + 0.5f) / float(textureSize(lighting).x);
    if (any(uv < 0.0f) || any(uv > 1.0f)) return 1.0f;
    float2 sh = lighting.SampleLevel(linearClamp, uv, 0.0f).rg;
    float penumbra = 1.0f + sh.y * 0.03f;   // softer the further away the mountain casting it is
    return saturate((p.y - sh.x) / penumbra + 0.5f);
}

struct WaterUniforms {
    float4x4 viewProjection;
    float4x4 invViewProjection;
    float4 cameraPosition;   // xyz, w: time (s)
    float4 sunDirection;     // xyz: towards the sun, w: water level (m)
    float4 sunColor;         // rgb: sunlight at the ground (HDR, linear), w: haze density
    float4 weather;          // x: rain, y: sun scale, z: ambient scale, w: lightning flash
    float4 params;           // x: cloud shadow map half extent, y: terrain half size, z: wave energy, w: meters per heightmap cell
};


// ===========================================================================
// Shore distance field (runs once at startup)
// Jump flooding: seed the texels on the shoreline, then spread "nearest seed" outwards in
// passes of halving step size. Result: signed distance to shore in meters (+ in water).
// ===========================================================================

bool isWater(Texture2D<float4> heightMap, int2 c, int n, float waterLevel) {
    c = clamp(c, int2(0), int2(n - 1));
    return heightMap[uint2(c)].r < waterLevel;
}

Texture2D<float4> heightMap : register(t0);        // shore_init
WTexture2D<float4> seedsOut : register(u1);
ConstantBuffer<float> waterLevel : register(b0);

[shader("compute")] [numthreads(16, 16, 1)]
void shore_init(uint2 gid : SV_DispatchThreadID) {
    int n = int(textureSize(seedsOut).x);
    if (int(gid.x) >= n || int(gid.y) >= n) return;
    int2 c = int2(gid);
    bool w = isWater(heightMap, c, n, waterLevel);
    bool boundary = w != isWater(heightMap, c + int2(1, 0), n, waterLevel)
                 || w != isWater(heightMap, c - int2(1, 0), n, waterLevel)
                 || w != isWater(heightMap, c + int2(0, 1), n, waterLevel)
                 || w != isWater(heightMap, c - int2(0, 1), n, waterLevel);
    seedsOut.Store(gid, boundary ? float4(float2(gid), 0, 0) : float4(-1));
}

Texture2D<float4> src : register(t0);
WTexture2D<float4> dst : register(u1);
ConstantBuffer<int> stepSize : register(b0);

[shader("compute")] [numthreads(16, 16, 1)]
void shore_jfa(uint2 gid : SV_DispatchThreadID) {
    int n = int(textureSize(src).x);
    if (int(gid.x) >= n || int(gid.y) >= n) return;
    float2 here = float2(gid);
    float2 best = float2(-1);
    float bestDist = INFINITY;
    for (int dy = -1; dy <= 1; dy++)
    for (int dx = -1; dx <= 1; dx++) {
        int2 c = int2(gid) + int2(dx, dy) * stepSize;
        if (any(c < 0) || any(c >= n)) continue;
        float2 seed = src[uint2(c)].xy;
        if (seed.x < 0) continue;
        float d = distance(seed, here);
        if (d < bestDist) { bestDist = d; best = seed; }
    }
    dst.Store(gid, float4(best, 0, 0));
}

Texture2D<float4> seeds : register(t0);
Texture2D<float4> finishHeightMap : register(t1);
WTexture2D<float4> distanceOut : register(u2);
ConstantBuffer<float2> finishParams : register(b0);    // x: water level, y: meters per texel

[shader("compute")] [numthreads(16, 16, 1)]
void shore_finish(uint2 gid : SV_DispatchThreadID) {
    float2 p = finishParams;
    int n = int(textureSize(distanceOut).x);
    if (int(gid.x) >= n || int(gid.y) >= n) return;
    float2 seed = seeds[gid].xy;
    bool w = isWater(finishHeightMap, int2(gid), n, p.x);
    float d = seed.x < 0 ? 1000.0f : distance(seed, float2(gid)) * p.y;
    distanceOut.Store(gid, float4(w ? d : -d));
}

// Adds "fetch": the largest distance-to-shore within ~40 m. Small for ponds, large for open
// lakes, so wave size can follow how much open water the wind has to build waves on.
// Output: r = signed distance to shore, g = fetch (both meters).
Texture2D<float4> dist : register(t0);
WTexture2D<float4> fetchOut : register(u1);
ConstantBuffer<float> metersPerTexel : register(b0);

[shader("compute")] [numthreads(16, 16, 1)]
void shore_fetch(uint2 gid : SV_DispatchThreadID) {
    int n = int(textureSize(dist).x);
    if (int(gid.x) >= n || int(gid.y) >= n) return;
    float s = dist[gid].r;
    float fetch = s;
    for (int ring = 1; ring <= 2; ring++) {
        float radius = 20.0f * float(ring) / metersPerTexel;
        for (int i = 0; i < 16; i++) {
            float a = float(i) * (2.0f * M_PI_F / 16.0f);
            int2 c = clamp(int2(gid) + int2(round(float2(cos(a), sin(a)) * radius)), int2(0), int2(n - 1));
            fetch = max(fetch, dist[uint2(c)].r);
        }
    }
    fetchOut.Store(gid, float4(s, fetch, 0, 0));
}

// ===========================================================================
// Waves
// ===========================================================================

struct WaveSample {
    float height;   // surface offset from the still water level (m)
    float crest;    // 0...1, 1 on a wave crest
    float sets;     // 0...1, how big the current set of waves is here
    float phase;    // wave phase, increases away from shore
    float shore;    // signed distance to shore (m), + in water
    float lakeSize; // 0...1: 0 for small ponds, 1 for lakes big enough for full waves
};

// Shore waves: wave trains whose crests follow the shoreline and roll in towards it.
// They grow as the water gets shallower (shoaling), sharpen, break, then run up the beach
// as a thin sheet that drains back.
WaveSample sampleWaves(float2 xz, float time, float energy, float halfSize,
                              Texture2D<float4> shoreDistance, Texture3D<float4> noise) {
    const float wavelength = 9.0f;
    const float speed = 2.4f;             // m/s towards the shore
    const float k = 2.0f * M_PI_F / wavelength;

    WaveSample w;
    float2 shoreSample = shoreDistance.SampleLevel(linearClamp, xz / (2.0f * halfSize) + 0.5f, 0.0f).rg;
    w.shore = shoreSample.r;
    w.lakeSize = smoothstep(3.0f, 18.0f, shoreSample.g);
    // Low-frequency noise bends the crest lines so they don't look stamped out of the shoreline.
    float n = noise.SampleLevel(linearRepeat, float3(xz * (1.0f / 45.0f), 0.37f), 0.0f).r;

    w.phase = (w.shore + n * 14.0f) * k + time * speed * k;
    // Waves lean forward as they reach the beach: compress the phase on the shoreward face.
    float steepness = 0.7f * (1.0f - smoothstep(1.0f, 14.0f, w.shore));
    float c = 0.5f + 0.5f * cos(w.phase + steepness * sin(w.phase));
    w.crest = c;

    // Waves arrive in sets, and the sets roll along the shore rather than hitting it all at once.
    float n2 = noise.SampleLevel(linearRepeat, float3(xz * (1.0f / 120.0f), 0.71f), 0.0f).r;
    float sets = saturate(0.5f + 0.5f * sin(time * 0.31f + n2 * 25.0f));
    w.sets = sets;
    float offshore = 1.0f - smoothstep(12.0f, 32.0f, w.shore);          // only near the shore
    float shoaling = 1.0f + 1.5f * (1.0f - smoothstep(0.0f, 12.0f, w.shore));
    float amplitude = 0.07f * energy * (0.35f + 0.65f * sets) * offshore * shoaling * w.lakeSize;

    if (w.shore >= 0.0f) {
        w.height = amplitude * (2.0f * c * c - 0.5f * smoothstep(0.0f, 3.0f, w.shore));
    } else {
        // Swash: a sheet of water pushed up the beach by each crest, thinning out inland.
        w.height = amplitude * 2.0f * c * c * exp(w.shore / 3.0f);
    }
    return w;
}

// Wind waves over open water. Eight components spread around the wind direction, with
// wavelengths that don't share a common period. Two things stop them reading as a tiling
// pattern from far away:
//  - gusts: slow, drifting noise that roughens some patches and leaves others glassy, and
//  - domain warping: the wave phase is bent by a few meters of noise, so crests aren't straight.
// Components too small to see at this distance are not dropped but turned into roughness
// (`variance`), which widens the sun glint instead.
static const float2 windDirection = float2(0.92f, 0.39f);   // matches the cloud drift
static const float3 windWaves[8] = {
    // x: angle from the wind (radians), y: wavelength (m), z: amplitude (m)
    float3( 0.00f, 4.30f, 0.030f),
    float3( 0.44f, 2.90f, 0.020f),
    float3(-0.52f, 2.10f, 0.015f),
    float3( 0.87f, 1.55f, 0.010f),
    float3(-0.26f, 1.13f, 0.008f),
    float3( 1.22f, 0.83f, 0.005f),
    float3(-0.96f, 0.61f, 0.004f),
    float3( 0.17f, 0.45f, 0.003f),
};

// 0...~1.3: how hard the wind is blowing on this patch of water right now.
float gustAt(float2 xz, float time, Texture3D<float4> noise) {
    float2 drift = windDirection * time * 3.0f;   // gusts travel with the wind, ~3 m/s
    float g1 = noise.SampleLevel(linearRepeat, float3((xz - drift) / 160.0f, 0.13f), 0.0f).r;
    float g2 = noise.SampleLevel(linearRepeat, float3((xz - drift * 0.5f) / 610.0f, 0.61f), 0.0f).r;
    float gust = saturate((g1 - 0.55f) / 0.35f) * saturate((g2 - 0.45f) / 0.4f + 0.3f);
    return 0.35f + 1.0f * gust;
}

float2 windSlope(float2 xz, float time, float strength, float footprint, float gust,
                        Texture3D<float4> noise, out float variance) {
    float2 warp = float2(noise.SampleLevel(linearRepeat, float3(xz / 37.0f, 0.29f), 0.0f).g,
                         noise.SampleLevel(linearRepeat, float3(xz / 37.0f, 0.83f), 0.0f).g) * 8.0f - 4.0f;
    float2 q = xz + warp;
    float2 g = float2(0.0f);
    variance = 0.0f;
    for (int i = 0; i < 8; i++) {
        float a = windWaves[i].x;
        float2 d = float2(windDirection.x * cos(a) - windDirection.y * sin(a),
                          windDirection.x * sin(a) + windDirection.y * cos(a));
        float wavelength = windWaves[i].y;
        float k = 2.0f * M_PI_F / wavelength;
        float omega = sqrt(9.81f * k);                 // deep-water dispersion
        float slope = windWaves[i].z * k * strength * gust;
        float visible = 1.0f - smoothstep(0.15f * wavelength, 0.5f * wavelength, footprint);
        g += d * (slope * visible * cos(dot(d, q) * k + omega * time + float(i) * 1.7f));
        variance += 0.5f * slope * slope * (1.0f - visible);
    }
    return g;
}

float3 hash32(float2 cell) {
    uint3 v = uint3(asuint(int2(cell)), 0x9E3779B9u);
    v = v * 1664525u + 1013904223u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    v ^= v >> 16u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    return float3(v) * (1.0f / 4294967295.0f);
}

// Rain drops hitting the surface: expanding rings, one per cell, on two offset grids.
float2 rippleSlope(float2 xz, float time, float rain) {
    if (rain <= 0.0f) return float2(0.0f);
    float2 g = float2(0.0f);
    for (int layer = 0; layer < 2; layer++) {
        float2 pos = xz * 1.6f + float(layer) * 0.37f;
        float2 cell = floor(pos);
        float3 h = hash32(cell + float(layer) * 17.0f);
        if (h.z > rain) continue;                       // fewer drops in light rain
        float2 toDrop = frac(pos) - 0.5f - (h.xy - 0.5f) * 0.5f;
        float r = length(toDrop);
        float age = frac(time * 1.2f + h.x * 7.0f);
        float d = r - age * 0.45f;
        float ring = sin(d * 45.0f) * exp(-d * d * 400.0f) * (1.0f - age);
        g += toDrop / max(r, 1e-3f) * ring;
    }
    return g * 0.25f;
}

// ===========================================================================
// Water pass: full screen. Each pixel finds where its view ray meets the wave surface;
// if that's in front of the terrain, it shades the water volume between the surface and
// the ground behind it. Otherwise it passes the scene through unchanged.
// ===========================================================================

struct FullscreenOut {
    float4 position : SV_Position;
    float2 uv;
};

[shader("vertex")]
FullscreenOut water_fullscreen_vertex(uint vid : SV_VertexID) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    FullscreenOut o;
    o.position = float4(p * 2.0f - 1.0f, 0.0f, 1.0f);
    o.uv = float2(p.x, 1.0f - p.y);
    return o;
}

// Bilinear ground height from the heightmap (r32Float can't use hardware filtering everywhere).
float groundHeight(float2 xz, float halfSize, float cell, Texture2D<float4> heightMap) {
    float last = float(textureSize(heightMap).x - 1);
    float2 g = clamp((xz + halfSize) / cell, 0.0f, last - 0.001f);
    uint2 i = uint2(floor(g));
    float2 f = g - floor(g);
    float h00 = heightMap[i].r, h10 = heightMap[i + uint2(1, 0)].r;
    float h01 = heightMap[i + uint2(0, 1)].r, h11 = heightMap[i + uint2(1, 1)].r;
    return lerp(lerp(h00, h10, f.x), lerp(h01, h11, f.x), f.y);
}

float viewDistance(float2 pixel, float depth, float2 size, WaterUniforms u) {
    if (depth >= 1.0f) return INFINITY;
    float2 uv = pixel / size;
    float4 w = mul(u.invViewProjection, float4(uv.x * 2.0f - 1.0f, 1.0f - uv.y * 2.0f, depth, 1.0f));
    return distance(w.xyz / w.w, u.cameraPosition.xyz);
}

// Combined surface normal: shore waves (finite differences) + wind chop + rain ripples.
float3 surfaceNormal(float2 xz, WaveSample ws, float time, float energy, float halfSize,
                            float detailFade, float footprint, float chopStrength, float rain,
                            Texture2D<float4> shoreDistance, Texture3D<float4> noise,
                            out float variance) {
    const float e = 0.3f;
    float hx = sampleWaves(xz + float2(e, 0), time, energy, halfSize, shoreDistance, noise).height;
    float hz = sampleWaves(xz + float2(0, e), time, energy, halfSize, shoreDistance, noise).height;
    float2 grad = float2(hx - ws.height, hz - ws.height) / e * detailFade;
    grad += windSlope(xz, time, chopStrength, footprint, gustAt(xz, time, noise), noise, variance);
    grad += (1.0f - smoothstep(0.03f, 0.12f, footprint)) * rippleSlope(xz, time, rain);
    return normalize(float3(-grad.x, 1.0f, -grad.y));
}

// Direct sunlight reaching p through the clouds, scaled by the weather.
float sunlightAt(float3 p, float3 L, WaterUniforms u, Texture2D<float4> cloudShadow) {
    float2 shadowUV = (p.xz - L.xz * (p.y / L.y)) / (2.0f * u.params.x) + 0.5f;
    return cloudShadow.SampleLevel(linearClamp, shadowUV, 0.0f).r * u.weather.y;
}

float causticsAt(float3 bed, float waterLevel, float time, float sun, Texture3D<float4> noise) {
    float bedDepth = waterLevel - bed.y;
    if (bedDepth <= 0.0f) return 0.0f;
    // Two layers at unrelated scales and angles: their product never lines up into a grid.
    float2 r = float2(bed.x * 0.8f - bed.z * 0.6f, bed.x * 0.6f + bed.z * 0.8f);
    float c1 = noise.SampleLevel(linearRepeat, float3(bed.xz * 0.12f + time * 0.015f, time * 0.025f), 0.0f).g;
    float c2 = noise.SampleLevel(linearRepeat, float3(r * 0.071f - time * 0.011f, 0.5f + time * 0.019f), 0.0f).g;
    float patches = noise.SampleLevel(linearRepeat, float3(bed.xz / 70.0f, 0.44f), 0.0f).r;   // brighter/dimmer areas
    float c = c1 * 0.55f + c2 * 0.45f;
    return pow(saturate((c - 0.5f) * 3.2f), 2.0f) * exp(-bedDepth * 0.25f) * sun * saturate((patches - 0.5f) * 3.0f + 0.6f);
}

// Screen-space reflection: march the reflected ray in world space, projecting each step onto
// the screen, until it passes behind something in the depth buffer. Returns how much to trust
// the hit (0 = missed / off screen, so use the sky instead).
float traceReflection(float3 origin, float3 R, float2 size, WaterUniforms u,
                             Texture2D<float> sceneDepth,
                             Texture2D<float4> sceneColor, inout float3 hitColor) {
    float3 cam = u.cameraPosition.xyz;
    float tPrev = 0.0f, stepLength = 2.0f;
    for (int i = 0; i < 28; i++) {
        float tCur = tPrev + stepLength;
        stepLength *= 1.18f;                       // ~1.1 km reach in 28 steps
        float3 q = origin + R * tCur;
        float4 clip = mul(u.viewProjection, float4(q, 1.0f));
        if (clip.w <= 0.0f) return 0.0f;
        float3 ndc = clip.xyz / clip.w;
        if (any(abs(ndc.xy) > 1.0f)) return 0.0f;
        float2 pix = float2(ndc.x * 0.5f + 0.5f, 0.5f - ndc.y * 0.5f) * size;
        float d = sceneDepth[uint2(min(pix, size - 1.0f))];
        if (d < ndc.z) {
            // Only count it if the ray went just behind that surface, not far behind it.
            float behind = distance(q, cam) - viewDistance(pix, d, size, u);
            if (behind > stepLength * 2.0f + 5.0f) { tPrev = tCur; continue; }
            // Binary search for the crossing point.
            float a = tPrev, b = tCur;
            for (int j = 0; j < 5; j++) {
                float m = 0.5f * (a + b);
                float4 mc = mul(u.viewProjection, float4(origin + R * m, 1.0f));
                float3 mn = mc.xyz / mc.w;
                float2 mp = float2(mn.x * 0.5f + 0.5f, 0.5f - mn.y * 0.5f) * size;
                if (sceneDepth[uint2(clamp(mp, float2(0), size - 1.0f))] < mn.z) { b = m; pix = mp; ndc = mn; }
                else a = m;
            }
            hitColor = sceneColor[uint2(clamp(pix, float2(0), size - 1.0f))].rgb;
            // Fade out near the screen edges, where the reflected scene runs out.
            float2 edge = 1.0f - smoothstep(0.5f, 1.0f, abs(ndc.xy));
            return edge.x * edge.y;
        }
        tPrev = tCur;
    }
    return 0.0f;
}

ConstantBuffer<WaterUniforms> uniforms : register(b0);
ConstantBuffer<ShadowUniforms> shadows : register(b1);
Texture2D<float4> sceneColor : register(t0);
Texture2D<float> sceneDepth : register(t1);
Texture2D<float4> shoreDistance : register(t2);
Texture3D<float4> noise : register(t3);
Texture2D<float4> cloudShadow : register(t4);
Texture2D<float4> waterHeightMap : register(t5);
Texture2D<float4> skyView : register(t6);
Texture2D<float4> terrainLighting : register(t7);
Texture2DArray<float> shadowMap : register(t8);

[shader("fragment")]
float4 water_fragment(FullscreenOut i) : SV_Target {
    WaterUniforms u = uniforms;
    const float3 absorption = float3(0.45f, 0.075f, 0.05f);   // per meter: red disappears first
    const float3 waterGlow = float3(0.004f, 0.035f, 0.06f);   // fraction of light the water scatters back (linear)

    uint2 pix = uint2(i.position.xy);
    float4 scene = sceneColor[pix];

    float3 cam = u.cameraPosition.xyz;
    float time = u.cameraPosition.w;
    float waterLevel = u.sunDirection.w;
    float halfSize = u.params.y;
    float energy = u.params.z;
    float cell = u.params.w;
    float3 L = normalize(u.sunDirection.xyz);
    float ambient = u.weather.z;
    float flash = u.weather.w;
    float3 skyUp = sampleSky(float3(0, 1, 0), L, skyView);

    float2 size = float2(textureSize(sceneColor).x, textureSize(sceneColor).y);
    float2 uv = i.position.xy / size;
    float4 farPoint = mul(u.invViewProjection, float4(uv.x * 2.0f - 1.0f, 1.0f - uv.y * 2.0f, 1.0f, 1.0f));
    float3 dir = normalize(farPoint.xyz / farPoint.w - cam);
    float sceneDist = viewDistance(i.position.xy, sceneDepth[pix], size, u);
    float footprintScale = 1.15f / size.y;   // ≈ 2·tan(30°) / height: meters per pixel per meter of distance

    // =======================================================================
    // Camera under the water
    // =======================================================================
    if (cam.y < waterLevel) {
        if (any(abs(cam.xz) > halfSize) || groundHeight(cam.xz, halfSize, cell, waterHeightMap) >= cam.y) {
            return scene;   // inside the ground, not in a lake
        }
        float sun = sunlightAt(cam, L, u, cloudShadow) * terrainSunVisibility(cam, halfSize, cell, terrainLighting);
        float3 light = waterGlow * (u.sunColor.rgb * sun * 0.45f + skyUp * (M_PI_F * 0.8f * ambient) + flash * 12.0f);
        float3 seen = scene.rgb;
        float path = sceneDist;
        bool seesBed = true;

        if (dir.y > 1e-4f) {
            // Looking up: find the underside of the wavy surface.
            float t = (waterLevel - cam.y) / dir.y;
            WaveSample ws;
            for (int i = 0; i < 3; i++) {
                ws = sampleWaves((cam + dir * t).xz, time, energy, halfSize, shoreDistance, noise);
                t = max((waterLevel + ws.height - cam.y) / dir.y, 0.0f);
            }
            if (t < sceneDist) {
                float3 p = cam + dir * t;
                float footprint = t * footprintScale / max(dir.y, 0.05f);
                float roughness;
                float3 n = surfaceNormal(p.xz, ws, time, energy, halfSize, 1.0f, footprint,
                                         energy * (0.4f + 0.6f * ws.lakeSize), u.weather.x, shoreDistance, noise, roughness);
                // Snell's window: rays steeper than ~49° leave the water and show the sky (squeezed
                // into a bright circle overhead); flatter ones reflect back down off the surface.
                const float eta = 1.33f;
                float cosI = saturate(dot(dir, n));
                float k = 1.0f - eta * eta * (1.0f - cosI * cosI);   // < 0 means total internal reflection
                // Transmission falls to zero smoothly as the angle nears the critical angle.
                float transmission = smoothstep(0.0f, 0.35f, k) * (1.0f - 0.02f);
                float3 outDir = k > 0.0f ? refract(dir, -n, eta) : float3(0, 1, 0);
                float3 skyLook = sampleSky(outDir, L, skyView);
                skyLook += u.sunColor.rgb * pow(saturate(dot(outDir, L)), 300.0f) * 1.5f * sun;
                seen = skyLook * transmission + light * 0.8f * (1.0f - transmission);
                path = t;
                seesBed = false;
            }
        }
        if (seesBed && isfinite(sceneDist)) {
            seen *= 1.0f + causticsAt(cam + dir * sceneDist, waterLevel, time, sun, noise) * 0.8f;
        }
        path = min(path, 80.0f);
        float3 color = seen * exp(-absorption * path) + light * (1.0f - exp(-0.3f * path));
        // The deeper the camera, the less sunlight is left down here.
        color *= exp(-absorption * (waterLevel - cam.y) * 0.5f);
        return float4(color, 1.0f);
    }

    // =======================================================================
    // Camera above the water
    // =======================================================================
    if (dir.y > -1e-4f) return scene;
    // Cheap early out: the terrain is in front of even the highest possible wave.
    if ((cam.y - (waterLevel + 0.8f)) / -dir.y >= sceneDist) return scene;

    // Find the displaced surface with a few fixed-point steps along the ray,
    // starting from the still-water plane (and skipping rays that land outside the terrain).
    float t = (cam.y - waterLevel) / -dir.y;
    if (any(abs((cam + dir * t).xz) > halfSize + 2.0f)) return scene;
    WaveSample ws;
    for (int i = 0; i < 4; i++) {
        ws = sampleWaves((cam + dir * t).xz, time, energy, halfSize, shoreDistance, noise);
        t = max((cam.y - (waterLevel + ws.height)) / -dir.y, 0.0f);
    }
    float3 p = cam + dir * t;
    if (t >= sceneDist || any(abs(p.xz) > halfSize)) return scene;

    // Water depth straight down, for the swash edge and foam.
    float verticalDepth = p.y - groundHeight(p.xz, halfSize, cell, waterHeightMap);
    float viewThickness = sceneDist - t;

    // Distant water gets calmer normals: detail smaller than a pixel would only shimmer.
    float detailFade = 1.0f - smoothstep(150.0f, 700.0f, t);
    float footprint = t * footprintScale / max(-dir.y, 0.05f);
    float chopStrength = energy * (0.4f + 0.6f * ws.lakeSize) * smoothstep(0.0f, 1.5f, verticalDepth);
    float roughness;   // slope variance of waves too small to see from here
    float3 n = surfaceNormal(p.xz, ws, time, energy, halfSize, detailFade, footprint, chopStrength,
                             u.weather.x, shoreDistance, noise, roughness);

    float3 V = -dir;
    float sun = sunlightAt(p, L, u, cloudShadow) * terrainSunVisibility(p, halfSize, cell, terrainLighting)
              * objectShadow(p, float3(0, 1, 0), t, shadows, shadowMap);

    // --- Refraction: look up the scene behind through a bent ray (more bending in deeper water).
    float2 offset = n.xz * 60.0f * saturate(viewThickness / 3.0f) * (size.y / 1600.0f);
    uint2 rp = uint2(clamp(i.position.xy + offset, float2(0), size - 1.0f));
    float refractedDist = viewDistance(float2(rp) + 0.5f, sceneDepth[rp], size, u);
    float3 behind = sceneColor[rp].rgb;
    float path = refractedDist - t;
    if (path <= 0.0f) { behind = scene.rgb; path = viewThickness; }   // bent onto something above water
    path = min(path, 80.0f);

    // --- Caustics: sunlight focused by the waves, dancing on the lake bed.
    if (isfinite(sceneDist)) behind *= 1.0f + causticsAt(cam + dir * sceneDist, waterLevel, time, sun, noise) * 0.8f;

    // --- Volume: light from the bed is absorbed (red first), and the water itself scatters
    // a blue-green glow, the longer the path the more.
    // The water itself isn't uniform: greener patches, and murkier water near breaking waves,
    // in drifting plumes, and after rain.
    float algae = saturate((noise.SampleLevel(linearRepeat, float3(p.xz / 90.0f, 0.52f), 0.0f).r - 0.6f) / 0.3f);
    float plume = noise.SampleLevel(linearRepeat, float3((p.xz + windDirection * time * 0.4f) / 50.0f, 0.18f), 0.0f).g;
    float breaking = smoothstep(-0.5f, 2.0f, ws.shore) * (1.0f - smoothstep(4.0f, 14.0f, ws.shore)) * ws.lakeSize * energy;
    float turbidity = saturate(plume * 0.5f - 0.15f + breaking * 0.6f + u.weather.x * 0.4f);
    float3 glow = lerp(waterGlow, float3(0.010f, 0.040f, 0.025f), algae * 0.7f);
    glow = lerp(glow, float3(0.030f, 0.032f, 0.020f), turbidity * 0.5f);
    float scatterRate = 0.3f * (1.0f + 2.0f * turbidity);
    float3 transmitted = behind * exp(-absorption * path * (1.0f + turbidity));
    float3 scattered = glow * (u.sunColor.rgb * sun * 0.35f + skyUp * (M_PI_F * 0.5f * ambient) + flash * 8.0f) * (1.0f - exp(-scatterRate * path));
    float3 underwater = transmitted + scattered;

    // --- Surface: reflection of the terrain (screen-space) or the sky, with Fresnel, and the sun's glint.
    float3 R = reflect(dir, n);
    R.y = abs(R.y);
    float3 reflection = sampleSky(normalize(float3(R.x, max(R.y, 0.01f), R.z)), L, skyView);
    float3 hitColor;
    float hit = traceReflection(p, R, size, u, sceneDepth, sceneColor, hitColor);
    reflection = lerp(reflection, hitColor, hit);
    float fresnel = 0.02f + 0.98f * pow(1.0f - saturate(dot(n, V)), 5.0f);
    float3 color = lerp(underwater, reflection, fresnel);
    float3 H = normalize(L + V);
    // Sub-pixel waves widen and dim the glint (a rough patch sparkles over a broad area,
    // a glassy slick shows a tight bright sun), so distant water keeps its gust patterns.
    float glintPower = 1.0f / (1.0f / 500.0f + roughness * 4.0f);
    color += u.sunColor.rgb * pow(saturate(dot(n, H)), glintPower) * ((glintPower + 8.0f) / (8.0f * M_PI_F)) * 0.05f * sun * (1.0f - hit);

    // --- Foam: breaking crests, the foam they leave behind, and the edge of the swash.
    float s = ws.shore;
    float breakZone = smoothstep(-0.5f, 1.5f, s) * (1.0f - smoothstep(4.0f, 9.0f, s));
    float breaker = smoothstep(0.80f, 0.97f, ws.crest) * breakZone;
    float sinceCrest = frac(ws.phase / (2.0f * M_PI_F));
    float trail = exp(-sinceCrest * 6.0f) * smoothstep(-1.0f, 1.0f, s) * (1.0f - smoothstep(6.0f, 12.0f, s)) * 0.7f;
    float edge = (1.0f - smoothstep(0.02f, 0.12f, verticalDepth)) * (1.0f - smoothstep(2.0f, 5.0f, s));
    float foam = ((breaker + trail) * smoothstep(0.25f, 0.85f, ws.sets) + edge) * ws.lakeSize * saturate(energy) * detailFade;
    float2 pr = float2(p.x * 0.6f + p.z * 0.8f, -p.x * 0.8f + p.z * 0.6f);
    float bubbles = noise.SampleLevel(linearRepeat, float3(p.xz * 0.35f + float2(time * 0.05f, 0.0f), time * 0.02f), 0.0f).g * 0.6f
                  + noise.SampleLevel(linearRepeat, float3(pr * 0.13f, 0.7f + time * 0.013f), 0.0f).g * 0.4f;
    foam = saturate(foam * 1.5f - (1.0f - bubbles) * 1.2f);
    float3 foamColor = (0.8f / M_PI_F) * (u.sunColor.rgb * sun * saturate(L.y) + skyUp * (M_PI_F * ambient) + flash * 10.0f);
    color = lerp(color, foamColor, foam);

    // Fade into the ground at the very edge so the waterline isn't a hard cut.
    color = lerp(scene.rgb, color, smoothstep(0.0f, 0.04f, verticalDepth));

    // Distance haze, matching the terrain.
    float3 fogColor = sampleSky(normalize(float3(dir.x, max(dir.y, 0.03f), dir.z)), L, skyView);
    color = lerp(color, fogColor, hazeAmount(cam, cam + dir * t, u.sunColor.w));
    return float4(color, 1.0f);
}
