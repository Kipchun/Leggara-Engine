#include <metal_stdlib>
using namespace metal;

// ===========================================================================
// Physically based sky: single scattering through a planet-sized atmosphere with
// Rayleigh (air molecules: blue sky), Mie (haze and aerosols: the glow around the sun)
// and ozone (absorbs some orange/red, keeps the zenith blue at low sun), plus a cheap
// isotropic term standing in for multiple scattering.
//
// Two lookup tables keep it cheap:
//  - transmittance (256×64): how much sunlight survives from any height and angle; built once.
//  - sky view (200×100): sky radiance in every direction from the camera; rebuilt every frame.
// Everything that needs "the sky's color" (background, haze, reflections, ambient light)
// samples the sky view table.
// Units: kilometers inside this file.
// ===========================================================================

struct SkyUniforms {
    float4x4 invViewProjection;
    float4 cameraPosition;   // xyz (m)
    float4 sunDirection;     // xyz: towards the sun, w: sun disk visibility 0...1
    float4 sunColor;         // rgb: sunlight reaching the ground (after the atmosphere)
    float4 weather;          // x: overcast 0...1, y: overcast sky radiance, z: lightning flash, w: sun intensity
    float4 moonDirection;    // xyz: towards the moon, w: moon intensity
    float4 night;            // x: star visibility, y: sky rotation (rad), z: moon disk visibility, w: time (s)
    float4 moonPhase;        // x: lit fraction of the moon (0 new ... 1 full)
};

constant float groundRadius = 6360.0f;
constant float atmosphereRadius = 6460.0f;
constant float3 rayleighScattering = float3(5.802f, 13.558f, 33.1f) * 1e-3f;   // per km
constant float rayleighHeight = 8.0f;
constant float mieScattering = 3.996e-3f;
constant float mieExtinction = 8.396e-3f;     // scattering + absorption
constant float mieHeight = 1.2f;
constant float mieG = 0.8f;
constant float3 ozoneAbsorption = float3(0.650f, 1.881f, 0.085f) * 1e-3f;

constexpr sampler lutSampler(filter::linear, address::clamp_to_edge);

// Distance along the ray to a sphere of radius R centered at the planet center (-1 if missed).
static float raySphere(float3 pos, float3 dir, float R, bool nearHit) {
    float b = dot(pos, dir);
    float c = dot(pos, pos) - R * R;
    float disc = b * b - c;
    if (disc < 0.0f) return -1.0f;
    float s = sqrt(disc);
    return nearHit ? -b - s : -b + s;
}

static void mediumAt(float height, thread float3 &scatterR, thread float &scatterM, thread float3 &extinction) {
    float dR = exp(-height / rayleighHeight);
    float dM = exp(-height / mieHeight);
    float dO = max(0.0f, 1.0f - abs(height - 25.0f) / 15.0f);
    scatterR = rayleighScattering * dR;
    scatterM = mieScattering * dM;
    extinction = rayleighScattering * dR + mieExtinction * dM + ozoneAbsorption * dO;
}

static float3 sunTransmittance(float r, float cosZenith, texture2d<float> lut) {
    float2 uv = float2(cosZenith * 0.5f + 0.5f, (r - groundRadius) / (atmosphereRadius - groundRadius));
    return lut.sample(lutSampler, uv).rgb;
}

kernel void transmittance_lut(texture2d<float, access::write> out [[texture(0)]],
                              uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= out.get_width() || gid.y >= out.get_height()) return;
    float2 uv = (float2(gid) + 0.5f) / float2(out.get_width(), out.get_height());
    float cosZ = uv.x * 2.0f - 1.0f;
    float r = groundRadius + uv.y * (atmosphereRadius - groundRadius);
    float3 pos = float3(0.0f, r, 0.0f);
    float3 dir = float3(sqrt(max(1.0f - cosZ * cosZ, 0.0f)), cosZ, 0.0f);

    float tGround = raySphere(pos, dir, groundRadius, true);
    if (tGround > 0.0f) { out.write(float4(0.0f), gid); return; }   // the sun is below the horizon
    float tTop = raySphere(pos, dir, atmosphereRadius, false);

    const int steps = 40;
    float dt = tTop / float(steps);
    float3 opticalDepth = float3(0.0f);
    for (int i = 0; i < steps; i++) {
        float3 p = pos + dir * ((float(i) + 0.5f) * dt);
        float3 sR, ext; float sM;
        mediumAt(length(p) - groundRadius, sR, sM, ext);
        opticalDepth += ext * dt;
    }
    out.write(float4(exp(-opticalDepth), 1.0f), gid);
}

// Rayleigh and Mie in-scattering of one light (sun or moon) at a point of the march.
static float3 scatterLight(float3 p, float r, float3 dir, float3 lightDir, float intensity,
                           float3 sR, float sM, texture2d<float> transmittance) {
    if (intensity <= 0.0f) return float3(0.0f);
    float cosTheta = dot(dir, lightDir);
    float phaseR = 3.0f / (16.0f * M_PI_F) * (1.0f + cosTheta * cosTheta);
    float g2 = mieG * mieG;
    float phaseM = 3.0f / (8.0f * M_PI_F) * ((1.0f - g2) * (1.0f + cosTheta * cosTheta))
                 / ((2.0f + g2) * pow(1.0f + g2 - 2.0f * mieG * cosTheta, 1.5f));   // Cornette-Shanks
    float3 lightT = sunTransmittance(r, dot(p / r, lightDir), transmittance);
    // Single scattering, plus an isotropic fill for light that scattered more than once.
    return ((sR * phaseR + sM * phaseM) + (sR + sM) * (0.6f / (4.0f * M_PI_F))) * lightT * intensity;
}

kernel void sky_view_lut(texture2d<float, access::write> out [[texture(0)]],
                         texture2d<float> transmittance [[texture(1)]],
                         constant SkyUniforms &u [[buffer(0)]],
                         uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= out.get_width() || gid.y >= out.get_height()) return;
    float2 uv = (float2(gid) + 0.5f) / float2(out.get_width(), out.get_height());

    // Rows are packed tighter near the horizon, where the sky changes fastest.
    float vc = uv.y - 0.5f;
    float lat = sign(vc) * (2.0f * vc) * (2.0f * vc) * (0.5f * M_PI_F);
    float az = uv.x * 2.0f * M_PI_F;   // absolute compass direction
    float3 dir = float3(cos(lat) * cos(az), sin(lat), cos(lat) * sin(az));
    float3 sun = normalize(u.sunDirection.xyz);
    float3 moon = normalize(u.moonDirection.xyz);
    float sunI = u.weather.w, moonI = u.moonDirection.w;

    float camHeight = max(u.cameraPosition.y * 0.001f, 0.0f) + 0.002f;
    float3 pos = float3(0.0f, groundRadius + camHeight, 0.0f);
    float tGround = raySphere(pos, dir, groundRadius, true);
    float tMax = tGround > 0.0f ? tGround : raySphere(pos, dir, atmosphereRadius, false);

    const int steps = 32;
    float3 radiance = float3(0.0f);
    float3 throughput = float3(1.0f);
    float tPrev = 0.0f;
    for (int i = 0; i < steps; i++) {
        // Quadratic spacing: more samples close to the camera.
        float f = (float(i) + 1.0f) / float(steps);
        float t = tMax * f * f;
        float dt = t - tPrev;
        float3 p = pos + dir * (tPrev + 0.5f * dt);
        tPrev = t;

        float r = length(p);
        float3 sR, ext; float sM;
        mediumAt(r - groundRadius, sR, sM, ext);
        // The sun keeps lighting the upper air after it has set at the ground: that's twilight.
        float3 scattering = scatterLight(p, r, dir, sun, sunI, sR, sM, transmittance)
                          + scatterLight(p, r, dir, moon, moonI, sR, sM, transmittance);
        float3 stepT = exp(-ext * dt);
        radiance += throughput * scattering * (1.0f - stepT) / max(ext, float3(1e-6f));
        throughput *= stepT;
    }

    // Rays that hit the planet see distant sunlit (or moonlit) land through the haze.
    if (tGround > 0.0f) {
        const float3 groundAlbedo = float3(0.07f, 0.085f, 0.05f);   // fields and forest, far away
        float3 up = normalize(pos + dir * tGround);
        float3 light = float3(0.0f);
        float cs = dot(up, sun), cm = dot(up, moon);
        light += sunTransmittance(groundRadius, cs, transmittance) * (saturate(cs) + 0.15f * saturate(cs + 0.2f)) * sunI;
        light += sunTransmittance(groundRadius, cm, transmittance) * (saturate(cm) + 0.15f) * moonI;
        radiance += throughput * groundAlbedo / M_PI_F * light;
    }

    // Faint glow of the night sky itself (airglow and starlight), so night is never pure black.
    radiance += float3(0.0010f, 0.0014f, 0.0028f) * saturate(dir.y * 3.0f + 0.3f);

    // Weather: an overcast sky is an almost colorless grey, a little brighter overhead.
    // Below the horizon the distant land just gets darker under the cloud.
    float aboveHorizon = smoothstep(-0.08f, 0.02f, dir.y);
    float3 overcast = float3(0.93f, 0.96f, 1.0f) * u.weather.y * (0.7f + 0.3f * saturate(dir.y * 2.0f + 0.4f));
    radiance = mix(radiance, overcast, u.weather.x * aboveHorizon);
    radiance *= 1.0f - u.weather.x * (1.0f - aboveHorizon) * 0.7f;
    // Lightning briefly lights the whole sky.
    radiance += float3(0.7f, 0.75f, 1.0f) * u.weather.z * u.weather.w * 0.04f;

    out.write(float4(radiance, 1.0f), gid);
}

// ---------------------------------------------------------------------------
// Background sky, drawn first in the scene pass (terrain covers it where present)
// ---------------------------------------------------------------------------

constexpr sampler skySampler(filter::linear, s_address::repeat, t_address::clamp_to_edge);

static float3 sampleSky(float3 dir, float3 sunDir, texture2d<float> skyView) {
    float lat = asin(clamp(dir.y, -1.0f, 1.0f));
    float az = atan2(dir.z, dir.x);   // absolute compass direction (sun and moon both light the table)
    float v = 0.5f + 0.5f * sign(lat) * sqrt(abs(lat) / (0.5f * M_PI_F));
    return skyView.sample(skySampler, float2(az / (2.0f * M_PI_F), v)).rgb;
}

struct SkyOut {
    float4 position [[position]];
    float2 ndc;
};

vertex SkyOut sky_vertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2) * 2.0f - 1.0f;
    SkyOut out;
    out.position = float4(p, 1.0f, 1.0f);
    out.ndc = p;
    return out;
}

static float4 hash4(int3 c) {
    uint4 v = uint4(as_type<uint3>(c), 0x68E31DA4u);
    v = v * 1664525u + 1013904223u;
    v.x += v.y * v.w; v.y += v.z * v.x; v.z += v.x * v.y; v.w += v.y * v.z;
    v ^= v >> 16u;
    v.x += v.y * v.w; v.y += v.z * v.x; v.z += v.x * v.y; v.w += v.y * v.z;
    return float4(v) * (1.0f / 4294967295.0f);
}

// Smooth 3D value noise and a few octaves of it, for the Milky Way's structure.
static float valueNoise(float3 p) {
    float3 i = floor(p), f = p - i;
    float3 u = f * f * (3.0f - 2.0f * f);
    int3 c = int3(i);
    float n000 = hash4(c).x,               n100 = hash4(c + int3(1, 0, 0)).x;
    float n010 = hash4(c + int3(0, 1, 0)).x, n110 = hash4(c + int3(1, 1, 0)).x;
    float n001 = hash4(c + int3(0, 0, 1)).x, n101 = hash4(c + int3(1, 0, 1)).x;
    float n011 = hash4(c + int3(0, 1, 1)).x, n111 = hash4(c + int3(1, 1, 1)).x;
    return mix(mix(mix(n000, n100, u.x), mix(n010, n110, u.x), u.y),
               mix(mix(n001, n101, u.x), mix(n011, n111, u.x), u.y), u.z);
}

static float fbm3(float3 p, int octaves) {
    float sum = 0.0f, amp = 0.5f;
    for (int i = 0; i < octaves; i++) { sum += amp * valueNoise(p); p *= 2.03f; amp *= 0.5f; }
    return sum;
}

// The galactic plane, as seen in the star frame: its normal, and the direction of the galactic
// center (the brighter, warmer bulge).
constant float3 galacticNormal = float3(0.36f, 0.48f, -0.80f);
constant float3 galacticCenter = float3(0.80f, 0.26f, 0.54f);

// 0...1: how close a direction is to the Milky Way band.
static float milkyWayBand(float3 d) {
    float lat = dot(d, normalize(galacticNormal));
    return exp(-lat * lat / 0.018f);
}

// Light of the Milky Way itself: a soft band, broken up by clumpy star clouds and dark dust lanes.
static float3 milkyWay(float3 d) {
    float band = milkyWayBand(d);
    if (band < 0.01f) return float3(0.0f);
    float lat = dot(d, normalize(galacticNormal));
    float core = pow(saturate(dot(d, normalize(galacticCenter)) * 0.5f + 0.5f), 4.0f);
    float clouds = fbm3(d * 11.0f, 5);
    // Dust lanes: a dark rift running along the middle, wandering and patchy.
    float rift = smoothstep(0.42f, 0.62f, fbm3(d * 5.0f + 3.1f, 4)) * exp(-pow((lat - 0.02f) / 0.045f, 2.0f));
    float dust = smoothstep(0.4f, 0.65f, fbm3(d * 18.0f + 7.7f, 4));
    float light = band * (0.2f + 1.6f * clouds * clouds) * (1.0f - 0.85f * rift) * (1.0f - 0.55f * dust);
    light *= 0.5f + 1.6f * core;
    float3 tint = mix(float3(0.70f, 0.78f, 1.0f), float3(1.0f, 0.88f, 0.70f), core);
    return tint * light * 0.009f;
}

// Stars: at most one per cell of a 3D grid around the viewer, with a spread of brightness and
// color (cool blue-white to warm orange). Many more (fainter) stars inside the Milky Way.
static float3 starField(float3 d, float time) {
    float3 p = d * 260.0f;
    int3 cell = int3(floor(p));
    float3 f = p - floor(p);
    float4 h = hash4(cell);
    float density = 0.04f + 0.16f * milkyWayBand(d);
    if (h.x > density) return float3(0.0f);
    float3 center = 0.25f + h.yzw * 0.5f;
    float dist2 = length_squared(f - center);
    float brightness = 0.2f + pow(h.y, 8.0f) * 6.0f;
    if (h.x > 0.04f) brightness *= 0.35f;   // the extra Milky Way stars are faint
    float twinkle = 0.75f + 0.25f * sin(time * (3.0f + h.z * 5.0f) + h.w * 40.0f);
    float3 tint = mix(float3(1.0f, 0.82f, 0.62f), float3(0.72f, 0.84f, 1.0f), h.z);
    return tint * brightness * twinkle * exp(-dist2 * 18.0f) * 0.02f;
}

fragment float4 sky_fragment(SkyOut in [[stage_in]],
                             constant SkyUniforms &u [[buffer(0)]],
                             texture2d<float> skyView [[texture(0)]]) {
    float4 farPoint = u.invViewProjection * float4(in.ndc, 1.0f, 1.0f);
    float3 dir = normalize(farPoint.xyz / farPoint.w - u.cameraPosition.xyz);
    float3 L = normalize(u.sunDirection.xyz);
    float3 color = sampleSky(dir, L, skyView);
    // Thinner air overhead: stars and the moon dim towards the horizon.
    float airmass = exp(-0.25f / max(dir.y, 0.02f));

    // Stars, slowly turning around the celestial pole (tilted 45° towards the north).
    if (u.night.x > 0.0f && dir.y > 0.0f) {
        float3 axis = normalize(float3(0.0f, 0.707f, 0.707f));
        float a = u.night.y;
        float3 rotated = dir * cos(a) + cross(axis, dir) * sin(a) + axis * dot(axis, dir) * (1.0f - cos(a));
        // Moonlight brightens the whole sky and washes out the faint Milky Way (best at new moon).
        float moonUp = saturate(u.moonDirection.y * 4.0f);
        float washout = 1.0f - 0.85f * u.moonPhase.x * u.moonPhase.x * moonUp;
        color += (starField(rotated, u.night.w) + milkyWay(rotated) * washout) * u.night.x * airmass;
    }

    // Moon disk: shaded as a sphere lit by the actual sun, which gives the phase. The unlit part
    // keeps a faint glow from sunlight reflected off the Earth (earthshine).
    float3 M = normalize(u.moonDirection.xyz);
    const float moonRadius = 0.012f;    // radians: ~1.4° across, 2.5× the real moon (as games usually draw it)
    float cm = dot(dir, M);
    if (cm > cos(moonRadius) && dir.y > 0.0f) {
        float3 q = (dir - M * cm) / sin(moonRadius);            // position on the disk, |q| <= 1
        float r2 = saturate(dot(q, q));
        float3 n = normalize(q - M * sqrt(1.0f - r2));         // sphere normal (facing us = -M)
        float lit = smoothstep(-0.03f, 0.05f, dot(n, L));
        float3 local = q * 6.0f;
        float maria = 0.72f + 0.28f * smoothstep(0.35f, 0.65f, valueNoise(local + 11.0f));
        float rim = smoothstep(1.0f, 0.93f, sqrt(r2));
        float brightness = (lit * 0.16f + 0.0012f) * maria * rim;
        color += float3(0.9f, 0.92f, 1.0f) * brightness * airmass * u.night.z;
    }

    // Sun disk (0.53° across) with limb darkening. Clouds drawn later cover it.
    const float sunCos = cos(0.00465f);
    float c = dot(dir, L);
    if (c > sunCos && dir.y > 0.0f) {
        float edge = saturate((c - sunCos) / (1.0f - sunCos));
        float limb = pow(sqrt(edge), 0.45f);
        color += u.sunColor.rgb * 60.0f * limb * u.sunDirection.w;
    }
    return float4(color, 1.0f);
}
