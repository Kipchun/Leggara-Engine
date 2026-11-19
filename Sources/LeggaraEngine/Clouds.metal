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

struct CloudUniforms {
    float4x4 invViewProjection;
    float4 cameraPosition;   // xyz
    float4 sunDirection;     // xyz, towards the sun
    float4 layer;            // x: cloud base (m), y: cloud top (m), z: coverage 0...1, w: time (s)
    float4 targetInfo;       // xy: cloud target size in pixels, zw: scale from cloud pixels to depth pixels
    float4 weather;          // x: rain 0...1, y: cloud brightness, z: extinction scale, w: lightning flash
    float4 flashPosition;    // xyz: lightning position, w: haze density
    float4 sunColor;         // rgb: sunlight at the ground (HDR, linear), w: cloud shadow map half extent
    float4 terrain;          // x: terrain half size, y: meters per cell, z: haze scattering for light shafts, w: frame index
};

// ===========================================================================
// Tileable 3D noise, baked once into a 128³ texture at startup
// ===========================================================================

static uint3 pcg3d(uint3 v) {
    v = v * 1664525u + 1013904223u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    v ^= v >> 16u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    return v;
}

static float3 hash33(int3 c) {
    return float3(pcg3d(as_type<uint3>(c))) * (1.0f / 4294967295.0f);
}

static int3 wrapCell(int3 c, int period) {
    return ((c % period) + period) % period;
}

static float cornerDot(int3 cell, int3 offset, float3 f, int period) {
    float3 g = normalize(hash33(wrapCell(cell + offset, period)) * 2.0f - 1.0f + 1e-6f);
    return dot(g, f - float3(offset));
}

// Gradient noise that repeats every `period` units.
static float periodicGradientNoise(float3 p, int period) {
    float3 i = floor(p);
    float3 f = p - i;
    float3 u = f * f * f * (f * (f * 6.0f - 15.0f) + 10.0f);
    int3 c = int3(i);
    float x00 = mix(cornerDot(c, int3(0,0,0), f, period), cornerDot(c, int3(1,0,0), f, period), u.x);
    float x10 = mix(cornerDot(c, int3(0,1,0), f, period), cornerDot(c, int3(1,1,0), f, period), u.x);
    float x01 = mix(cornerDot(c, int3(0,0,1), f, period), cornerDot(c, int3(1,0,1), f, period), u.x);
    float x11 = mix(cornerDot(c, int3(0,1,1), f, period), cornerDot(c, int3(1,1,1), f, period), u.x);
    return mix(mix(x00, x10, u.y), mix(x01, x11, u.y), u.z);
}

// Inverted cellular (Worley) noise: 1 at feature points, falling off between them.
// Gives the round, billowy look of cumulus clouds.
static float periodicWorley(float3 p, int period) {
    float3 i = floor(p);
    float3 f = p - i;
    int3 c = int3(i);
    float minDist = 1.0f;
    for (int z = -1; z <= 1; z++)
    for (int y = -1; y <= 1; y++)
    for (int x = -1; x <= 1; x++) {
        int3 o = int3(x, y, z);
        float3 feature = float3(o) + hash33(wrapCell(c + o, period));
        minDist = min(minDist, length(feature - f));
    }
    return 1.0f - minDist;
}

static float worleyFbm(float3 uvw, int period) {
    return periodicWorley(uvw * period, period) * 0.625f
         + periodicWorley(uvw * period * 2, period * 2) * 0.25f
         + periodicWorley(uvw * period * 4, period * 4) * 0.125f;
}

// R: "Perlin-Worley" base shape. G: higher-frequency Worley detail for eroding edges.
kernel void generate_cloud_noise(texture3d<float, access::write> out [[texture(0)]],
                                 uint3 gid [[thread_position_in_grid]]) {
    uint size = out.get_width();
    if (any(gid >= size)) return;
    float3 uvw = (float3(gid) + 0.5f) / float(size);

    float perlin = 0.0f, amp = 0.5f;
    int period = 4;
    for (int o = 0; o < 5; o++) {
        perlin += amp * periodicGradientNoise(uvw * period, period);
        amp *= 0.5f;
        period *= 2;
    }
    perlin = saturate(perlin * 1.2f + 0.5f);

    float worley = worleyFbm(uvw, 4);
    float shape = worley + perlin * (1.0f - worley);   // remap(perlin, 0, 1, worley, 1)
    float detail = worleyFbm(uvw, 8);

    out.write(float4(shape, detail, 0.0f, 1.0f), gid);
}

// ===========================================================================
// Ray marching
// ===========================================================================

constexpr sampler noiseSampler(filter::linear, address::repeat);
constexpr sampler shadowSampler(filter::linear, address::clamp_to_edge);

constant float cloudExtinction = 0.05f;   // per meter at density 1, before the weather scale

static float remapClamped(float x, float a, float b) {
    return saturate((x - a) / (b - a));
}

// `withDetail: false` skips the edge erosion; used for the light march, where fine detail barely shows.
static float cloudDensity(float3 p, constant CloudUniforms &u, texture3d<float> noise, bool withDetail = true) {
    float bottom = u.layer.x, top = u.layer.y, coverage = u.layer.z, time = u.layer.w;
    float h = saturate((p.y - bottom) / (top - bottom));

    // Flat-ish bases, rounded tops.
    float heightShape = smoothstep(0.0f, 0.1f, h) * (1.0f - smoothstep(0.35f, 1.0f, h));

    float3 q = p + float3(14.0f, 0.0f, 6.0f) * time;   // wind, in m/s
    float shape = noise.sample(noiseSampler, q * float3(1.0f / 2400.0f, 1.0f / 1200.0f, 1.0f / 2400.0f)).r;
    shape = remapClamped(shape, 0.62f, 0.95f);   // stretch the baked noise's typical range to 0...1
    float base = remapClamped(shape * heightShape, 1.0f - coverage, 1.0f);
    if (base <= 0.0f || !withDetail) return base;

    float detail = noise.sample(noiseSampler, q * (1.0f / 420.0f) + float3(0.31f, 0.17f, 0.73f)).g;
    float erosion = detail * 0.45f;
    return remapClamped(base, erosion, 1.0f);
}

static float henyeyGreenstein(float cosTheta, float g) {
    float g2 = g * g;
    return (1.0f - g2) / (4.0f * M_PI_F * pow(1.0f + g2 - 2.0f * g * cosTheta, 1.5f));
}

// Ray/horizontal-slab intersection. Returns false if the ray misses the slab.
static bool intersectSlab(float3 cam, float3 dir, float lo, float hi, thread float &tEnter, thread float &tExit) {
    if (abs(dir.y) < 1e-4f) {
        if (cam.y < lo || cam.y > hi) return false;
        tEnter = 0.0f; tExit = INFINITY;
        return true;
    }
    float t0 = (lo - cam.y) / dir.y;
    float t1 = (hi - cam.y) / dir.y;
    tEnter = max(min(t0, t1), 0.0f);
    tExit = max(t0, t1);
    return tExit > tEnter;
}

struct MarchResult {
    float3 light;          // in-scattered light
    float transmittance;   // how much of what is behind shows through
};

static MarchResult marchClouds(float3 cam, float3 dir, float tEnter, float tExit, float jitter,
                               constant CloudUniforms &u, texture3d<float> noise,
                               float3 skyUp, float3 skyHorizon) {
    const int steps = 44;           // TAA averages the noise from the per-frame offsets
    const int lightSteps = 5;
    const float3 flashColor = float3(0.75f, 0.80f, 1.0f);
    float extinction = cloudExtinction * u.weather.z;
    float brightness = u.weather.y;
    float bottom = u.layer.x, top = u.layer.y;

    float dt = (tExit - tEnter) / float(steps);
    float t = tEnter + dt * jitter;

    float3 L = normalize(u.sunDirection.xyz);
    float cosTheta = dot(dir, L);
    // Strong forward scattering (silver lining towards the sun) plus a little back scattering.
    float phase = mix(henyeyGreenstein(cosTheta, 0.6f), henyeyGreenstein(cosTheta, -0.25f), 0.35f);

    MarchResult r = { float3(0.0f), 1.0f };
    for (int i = 0; i < steps; i++) {
        float3 p = cam + dir * t;
        float density = cloudDensity(p, u, noise);
        if (density > 0.001f) {
            // March towards the sun to see how much light reaches this point.
            float opticalDepth = 0.0f;
            float stepLength = 20.0f;
            float3 lp = p;
            for (int j = 0; j < lightSteps; j++) {
                lp += L * stepLength;
                opticalDepth += cloudDensity(lp, u, noise, false) * stepLength;
                stepLength *= 1.75f;
            }
            // Beer's law, with a softer second term as a cheap stand-in for multiple scattering.
            float sunT = max(exp(-extinction * opticalDepth), 0.7f * exp(-extinction * opticalDepth * 0.25f));

            float h = saturate((p.y - bottom) / (top - bottom));
            // Sky light: darker underneath (lit by the horizon), brighter on top (lit by the sky above).
            float3 ambient = mix(skyHorizon * 0.5f, skyUp, h) * 1.2f;
            // Sunlight × phase, doubled as a stand-in for light scattered many times inside the cloud.
            float3 luminance = (u.sunColor.rgb * sunT * phase * 2.0f + ambient) * brightness;

            // Lightning glows through the cloud around the strike.
            luminance += flashColor * u.weather.w * 12.0f * exp(-distance(p, u.flashPosition.xyz) / 220.0f);

            float stepT = exp(-density * extinction * dt);
            r.light += r.transmittance * luminance * (1.0f - stepT);
            r.transmittance *= stepT;
            if (r.transmittance < 0.01f) break;
        }
        t += dt;
    }
    return r;
}

// The air below the clouds:
//  - Rain shafts: a thin grey haze wherever thick cloud is overhead (the cloud shadow map
//    already says how much cloud is above each spot).
//  - Light shafts: haze lit by the sun wherever neither clouds nor mountains block it, so
//    looking towards the sun shows beams through gaps in the clouds and past the peaks.
static MarchResult marchLowerAir(float3 cam, float3 dir, float tEnter, float tExit, float jitter,
                                 constant CloudUniforms &u, texture2d<float> cloudShadow,
                                 texture2d<float> terrainLighting, float3 skyHorizon) {
    float rain = u.weather.x;
    float halfExtent = u.sunColor.w;
    float3 L = normalize(u.sunDirection.xyz);
    float3 rainColor = skyHorizon * 0.7f * u.weather.y + float3(0.7f, 0.75f, 1.0f) * u.weather.w * 3.0f;
    // Haze scatters strongly forwards: the shafts show up mostly when looking towards the sun.
    float shaftPhase = henyeyGreenstein(dot(dir, L), 0.75f);
    // Beyond ~60° from the sun the forward-scattered light is negligible: skip it (a big saving,
    // since most of the screen usually looks away from the sun).
    float shaftWeight = smoothstep(0.03f, 0.06f, shaftPhase);
    bool shafts = shaftWeight > 0.0f;
    if (!shafts && rain <= 0.0f) return MarchResult{ float3(0.0f), 1.0f };
    float3 shaftLight = u.sunColor.rgb * shaftPhase * shaftWeight * u.terrain.z * u.weather.y;
    int steps = shafts ? 10 : 8;    // few steps: TAA averages the noise; rain alone needs fewer

    float dt = (tExit - tEnter) / float(steps);
    MarchResult r = { float3(0.0f), 1.0f };
    for (int i = 0; i < steps; i++) {
        float3 p = cam + dir * (tEnter + (float(i) + jitter) * dt);

        if (shafts) {
            // Sunlight at p: through the clouds (shadow map, following the sun ray to y = 0) and past the terrain.
            float2 sunUV = (p.xz - L.xz * (p.y / L.y)) / (2.0f * halfExtent) + 0.5f;
            float sun = cloudShadow.sample(shadowSampler, sunUV).r
                      * terrainSunVisibility(p, u.terrain.x, u.terrain.y, terrainLighting);
            float haze = exp(-max(p.y, 0.0f) / 400.0f);   // denser near the ground
            r.light += r.transmittance * shaftLight * sun * haze * dt;
        }

        if (rain > 0.0f) {
            // Shadow map lookup for the cloud-base point above p.
            float2 uv = (p.xz - L.xz * (u.layer.x / L.y)) / (2.0f * halfExtent) + 0.5f;
            if (all(uv >= 0.0f) && all(uv <= 1.0f)) {   // no rain outside the mapped area
                float cloudAbove = 1.0f - cloudShadow.sample(shadowSampler, uv).r;
                float density = rain * smoothstep(0.3f, 0.9f, cloudAbove);
                float stepT = exp(-density * 0.003f * dt);
                r.light += r.transmittance * rainColor * (1.0f - stepT);
                r.transmittance *= stepT;
            }
        }
    }
    return r;
}

struct FullscreenOut {
    float4 position [[position]];
    float2 uv;   // 0...1, top-left origin
};

// One triangle that covers the whole screen.
vertex FullscreenOut fullscreen_vertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    FullscreenOut out;
    out.position = float4(p * 2.0f - 1.0f, 0.0f, 1.0f);
    out.uv = float2(p.x, 1.0f - p.y);
    return out;
}

// Output: rgb = in-scattered light, a = transmittance (how much of the scene behind shows through).
fragment float4 clouds_fragment(FullscreenOut in [[stage_in]],
                                constant CloudUniforms &u [[buffer(0)]],
                                texture3d<float> noise [[texture(0)]],
                                depth2d<float, access::read> sceneDepth [[texture(1)]],
                                texture2d<float> cloudShadow [[texture(2)]],
                                texture2d<float> skyView [[texture(3)]],
                                texture2d<float> terrainLighting [[texture(4)]]) {
    const float maxMarch = 3500.0f;

    float2 pixel = in.position.xy;
    float2 uv = pixel / u.targetInfo.xy;
    float2 ndc = float2(uv.x * 2.0f - 1.0f, 1.0f - uv.y * 2.0f);
    float3 cam = u.cameraPosition.xyz;

    float4 farPoint = u.invViewProjection * float4(ndc, 1.0f, 1.0f);
    float3 dir = normalize(farPoint.xyz / farPoint.w - cam);

    // Distance to whatever opaque geometry is in this pixel, so terrain hides clouds behind it.
    uint2 dp = min(uint2(pixel * u.targetInfo.zw), uint2(sceneDepth.get_width() - 1, sceneDepth.get_height() - 1));
    float depth = sceneDepth.read(dp);
    float sceneDist = INFINITY;
    if (depth < 1.0f) {
        float4 w = u.invViewProjection * float4(ndc, depth, 1.0f);
        sceneDist = distance(w.xyz / w.w, cam);
    }

    // Per-pixel offset (interleaved gradient noise) turns banding into fine grain.
    // The offset also changes every frame (golden-ratio step), so TAA averages it out.
    float jitter = fract(52.9829189f * fract(dot(pixel, float2(0.06711056f, 0.00583715f))) + u.terrain.w * 0.618034f);
    float hazeDensity = u.flashPosition.w;
    float3 Lsun = normalize(u.sunDirection.xyz);
    float3 skyUp = sampleSky(float3(0, 1, 0), Lsun, skyView);
    float3 skyHorizon = sampleSky(normalize(float3(dir.x, 0.05f, dir.z) + 1e-4f), Lsun, skyView);
    float3 sky = sampleSky(normalize(float3(dir.x, max(dir.y, 0.03f), dir.z)), Lsun, skyView);

    MarchResult clouds = { float3(0.0f), 1.0f };
    float tEnter, tExit;
    if (intersectSlab(cam, dir, u.layer.x, u.layer.y, tEnter, tExit)) {
        tExit = min(min(tExit, sceneDist), tEnter + maxMarch);
        if (tExit > tEnter) {
            clouds = marchClouds(cam, dir, tEnter, tExit, jitter, u, noise, skyUp, skyHorizon);
            // Distant clouds fade into the sky, like the terrain does.
            float haze = 1.0f - exp(-tEnter * hazeDensity);
            clouds.light = mix(clouds.light, sky * (1.0f - clouds.transmittance), haze);
        }
    }

    MarchResult rain = { float3(0.0f), 1.0f };
    if (intersectSlab(cam, dir, 0.0f, u.layer.x, tEnter, tExit)) {
        tExit = min(min(tExit, sceneDist), tEnter + maxMarch);
        if (tExit > tEnter) rain = marchLowerAir(cam, dir, tEnter, tExit, jitter, u, cloudShadow, terrainLighting, skyHorizon);
    }

    // Combine front to back: from above, the ray passes through the clouds first; from below, the rain.
    bool cloudsFirst = cam.y >= u.layer.x;
    MarchResult front = cloudsFirst ? clouds : rain;
    MarchResult back = cloudsFirst ? rain : clouds;
    return float4(front.light + front.transmittance * back.light, front.transmittance * back.transmittance);
}

// ===========================================================================
// Cloud shadow map
// ===========================================================================
// Every point on the line towards the sun shares the same shadow, so the map is indexed by
// where that line crosses y = 0. Texel (u, v) covers world XZ = (uv * 2 - 1) * halfExtent.
// Stores sunlight transmittance: 1 = full sun, 0 = fully shadowed.
kernel void cloud_shadow_map(texture2d<float, access::write> out [[texture(0)]],
                             texture3d<float> noise [[texture(1)]],
                             constant CloudUniforms &u [[buffer(0)]],
                             uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= out.get_width() || gid.y >= out.get_height()) return;
    float halfExtent = u.sunColor.w;
    float2 uv = (float2(gid) + 0.5f) / float2(out.get_width(), out.get_height());
    float2 xz = (uv * 2.0f - 1.0f) * halfExtent;

    float3 L = normalize(u.sunDirection.xyz);
    float3 origin = float3(xz.x, 0.0f, xz.y);
    float tEnter = u.layer.x / L.y;
    float tExit = u.layer.y / L.y;

    const int steps = 16;
    float dt = (tExit - tEnter) / float(steps);
    float opticalDepth = 0.0f;
    for (int i = 0; i < steps; i++) {
        float3 p = origin + L * (tEnter + (float(i) + 0.5f) * dt);
        opticalDepth += cloudDensity(p, u, noise) * dt;
    }
    out.write(float4(exp(-cloudExtinction * u.weather.z * opticalDepth)), gid);
}

// Upsamples the half-resolution cloud image over the scene.
// Blending is set up as: result = cloud.rgb + scene.rgb * cloud.a
fragment float4 composite_fragment(FullscreenOut in [[stage_in]],
                                   texture2d<float> clouds [[texture(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    return clouds.sample(s, in.uv);
}
