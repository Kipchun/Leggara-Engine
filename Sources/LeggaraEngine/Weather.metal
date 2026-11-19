#include <metal_stdlib>
using namespace metal;

struct WeatherUniforms {
    float4x4 viewProjection;
    float4 cameraPosition;   // xyz, w: time (s)
    float4 rain;             // x: intensity 0...1, y: half size of the box of drops around the camera, z: cloud base, w: water level
    float4 light;            // rgb: light color on drops, w: lightning flash
};

// Corners of a quad as two triangles: x runs along the line, y across it.
constant float2 quadCorners[6] = { {0, 0}, {1, 0}, {0, 1}, {1, 0}, {1, 1}, {0, 1} };

static float3 hash31(uint n) {
    uint3 v = uint3(n, n * 1664525u + 1013904223u, n ^ 0x9E3779B9u);
    v = v * 1664525u + 1013904223u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    v ^= v >> 16u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    return float3(v) * (1.0f / 4294967295.0f);
}

static float3 wrapPositive(float3 x, float m) {
    return x - floor(x / m) * m;
}

// ---------------------------------------------------------------------------
// Rain streaks: drops live in a box that follows the camera. Each drop has a fixed
// world position (plus falling over time) wrapped into the box, so they don't slide
// around as the camera moves.
// ---------------------------------------------------------------------------

struct RainOut {
    float4 position [[position]];
    float alpha;
    float along;
};

vertex RainOut rain_vertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                           constant WeatherUniforms &u [[buffer(0)]]) {
    const float3 velocity = float3(1.5f, -9.0f, 0.6f);   // m/s, a little wind
    float R = u.rain.y;
    float3 cam = u.cameraPosition.xyz;
    float time = u.cameraPosition.w;

    float3 seed = hash31(iid) * (2.0f * R);
    float3 rel = wrapPositive(seed + velocity * time - cam + R, 2.0f * R) - R;
    float3 head = cam + rel;
    float3 tail = head - normalize(velocity) * 0.8f;     // motion-blurred streak

    float2 c = quadCorners[vid];
    float3 side = normalize(cross(head - tail, cam - head)) * 0.012f;
    float3 p = mix(tail, head, c.x) + side * (c.y * 2.0f - 1.0f);

    RainOut out;
    out.position = u.viewProjection * float4(p, 1.0f);
    float fade = 1.0f - smoothstep(0.6f * R, R, length(rel));   // hide the edges of the box
    if (head.y > u.rain.z || head.y < u.rain.w) fade = 0.0f;    // only between the water/ground and the cloud base
    out.alpha = fade * 0.35f * u.rain.x;
    out.along = c.x;
    return out;
}

fragment float4 rain_fragment(RainOut in [[stage_in]], constant WeatherUniforms &u [[buffer(0)]]) {
    float a = in.alpha * sin(in.along * M_PI_F);   // taper both ends
    float3 color = u.light.rgb + u.light.w;
    return float4(color * a, a);                   // premultiplied alpha
}

// ---------------------------------------------------------------------------
// Lightning bolt: one camera-facing quad per segment, drawn additively.
// ---------------------------------------------------------------------------

struct BoltSegment {
    float4 a;   // xyz: start, w: width (m)
    float4 b;   // xyz: end, w: brightness
};

struct BoltOut {
    float4 position [[position]];
    float across;       // -1...1 across the quad
    float brightness;
};

vertex BoltOut bolt_vertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                           constant WeatherUniforms &u [[buffer(0)]],
                           constant BoltSegment *segments [[buffer(1)]]) {
    BoltSegment s = segments[iid];
    float3 cam = u.cameraPosition.xyz;
    float2 c = quadCorners[vid];
    // Widen the quad well beyond the core so there's room for a glow.
    float3 side = normalize(cross(s.b.xyz - s.a.xyz, cam - s.a.xyz)) * s.a.w * 3.0f;
    float3 p = mix(s.a.xyz, s.b.xyz, c.x) + side * (c.y * 2.0f - 1.0f);

    BoltOut out;
    out.position = u.viewProjection * float4(p, 1.0f);
    out.across = c.y * 2.0f - 1.0f;
    out.brightness = s.b.w * min(u.light.w, 1.0f);
    return out;
}

fragment float4 bolt_fragment(BoltOut in [[stage_in]]) {
    float x = 1.0f - abs(in.across);
    float core = pow(x, 8.0f) * 1.5f;   // thin white-hot core
    float glow = x * x * 0.35f;         // soft blue halo
    float3 color = float3(1.0f) * core + float3(0.55f, 0.65f, 1.0f) * glow;
    return float4(color * in.brightness * 12.0f, 0.0f);   // additive, HDR: much brighter than the sky
}
