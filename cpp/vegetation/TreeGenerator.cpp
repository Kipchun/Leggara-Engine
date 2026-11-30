#include "TreeGenerator.h"

#include <algorithm>
#include <cmath>

namespace leggara {

namespace {

constexpr float pi = 3.14159265f;
constexpr float degrees = pi / 180;

// Deterministic random numbers (a PCG step): the same sequence on every platform and compiler,
// which <random>'s distributions don't promise, so a type looks the same everywhere.
struct Rng {
    uint32_t state;
    explicit Rng(uint32_t seed) : state(seed * 747796405u + 2891336453u) { nextU(); }
    uint32_t nextU() {
        state = state * 747796405u + 2891336453u;
        uint32_t w = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
        return (w >> 22u) ^ w;
    }
    float next() { return float(nextU() >> 8) * (1.0f / 16777216.0f); }   // 0 ≤ x < 1
    float range(float a, float b) { return a + (b - a) * next(); }
    float signedUnit() { return next() * 2 - 1; }
    float3 direction() {
        for (int i = 0; i < 8; i++) {
            float3 v{signedUnit(), signedUnit(), signedUnit()};
            float l = length(v);
            if (l > 0.1f && l <= 1) return v / l;
        }
        return {0, 1, 0};
    }
};

uint32_t hashMix(uint32_t a, uint32_t b) {
    uint32_t h = a * 0x9E3779B1u ^ (b + 0x7F4A7C15u + (a << 6) + (a >> 2));
    h ^= h >> 16;
    h *= 0x85EBCA6Bu;
    h ^= h >> 13;
    return h;
}

float lerpf(float a, float b, float t) { return a + (b - a) * t; }
float smoothstepf(float a, float b, float x) {
    float t = clampf((x - a) / (b - a), 0, 1);
    return t * t * (3 - 2 * t);
}

float3 anyPerpendicular(float3 t) {
    float3 ref = std::fabs(t.y) < 0.9f ? float3{0, 1, 0} : float3{1, 0, 0};
    return normalize(cross(t, ref));
}

/// Rodrigues' rotation of v around a unit axis.
float3 rotateAround(float3 v, float3 axis, float angle) {
    float c = std::cos(angle), s = std::sin(angle);
    return v * c + cross(axis, v) * s + axis * (dot(axis, v) * (1 - c));
}

// ---------------------------------------------------------------------------------------------
// Stems
// ---------------------------------------------------------------------------------------------

/// A curve with a radius at each point: the trunk, a bush stem or a branch.
struct Stem {
    std::vector<float3> points;
    std::vector<float> radii;
    std::vector<float> arc;   // distance from the start along the curve (m)
    int bark = 0;
    float length() const { return arc.empty() ? 0 : arc.back(); }

    /// Point, direction and radius at fraction t of the length.
    void sample(float t, float3& p, float3& tangent, float& r) const {
        float target = clampf(t, 0, 1) * length();
        size_t i = 0;
        while (i + 2 < points.size() && arc[i + 1] < target) i++;
        float span = std::max(arc[i + 1] - arc[i], 1e-6f);
        float f = clampf((target - arc[i]) / span, 0, 1);
        p = points[i] + (points[i + 1] - points[i]) * f;
        float3 d = points[i + 1] - points[i];
        tangent = length3(d) > 1e-6f ? normalize(d) : float3{0, 1, 0};
        r = lerpf(radii[i], radii[i + 1], f);
    }
    static float length3(float3 v) { return leggara::length(v); }
};

/// How a curve bends as it grows (from the node's own parameters and its Noise/Twist children).
struct Bend {
    float gravity = 0, upward = 0, wobble = 0;
    float arch = 0;
    float3 archDirection{0, 0, 0};
    float noiseAmplitude = 0, noiseFrequency = 2;
    float twist = 0;   // radians over the whole length
    float flare = 0;
};

/// Grows a curve from `start` in `direction`, bending a little at each ring.
Stem growStem(float3 start, float3 direction, float len, float r0, float rTip, int segments, const Bend& b, Rng& rng,
              int bark) {
    Stem s;
    s.bark = bark;
    float3 axis0 = normalize(direction);
    float3 n0 = anyPerpendicular(axis0), b0 = cross(axis0, n0);
    float phase1 = rng.range(0, 2 * pi), phase2 = rng.range(0, 2 * pi);
    // A flared trunk needs rings close together at its foot, where the radius changes fastest.
    float spacing = b.flare > 0 ? 1.6f : 1.0f;
    float3 p = start, d = axis0;
    float prevT = 0;
    for (int i = 0; i <= segments; i++) {
        float t = std::pow(float(i) / float(segments), spacing);
        float dt = t - prevT;
        if (i > 0) {
            // Bend the direction for the step just taken, then step along it.
            float horizontal = std::sqrt(d.x * d.x + d.z * d.z);
            // Gravity pulls hardest on a branch that sticks out sideways (longest lever).
            d += float3{0, -1, 0} * (b.gravity * dt * 1.5f * (0.25f + 0.75f * horizontal));
            d += float3{0, 1, 0} * (b.upward * dt * 1.5f * horizontal);
            d += b.archDirection * (b.arch * dt * 1.5f);
            d += rng.direction() * (b.wobble * 0.5f * std::sqrt(dt));
            if (b.twist != 0) d = rotateAround(d, axis0, b.twist * dt);
            float l = length(d);
            d = l > 1e-5f ? d / l : axis0;
            p += d * (len * dt);
        }
        float3 q = p;
        if (b.noiseAmplitude > 0) {
            float w = 2 * pi * b.noiseFrequency * t;
            q += (n0 * std::sin(w + phase1) + b0 * std::sin(w * 1.37f + phase2)) * (b.noiseAmplitude * len * t);
        }
        float r = lerpf(r0, rTip, t);
        if (b.flare > 0) {
            float f = std::max(0.0f, 1 - t * len / std::max(4 * r0, 0.3f));
            r *= 1 + b.flare * f * f;
        }
        s.arc.push_back(s.points.empty() ? 0 : s.arc.back() + length(q - s.points.back()));
        s.points.push_back(q);
        s.radii.push_back(std::max(r, 0.001f));
        prevT = t;
    }
    return s;
}

/// Crown shapes for branch lengths along the parent (u: 0 at the first branch, 1 at the last),
/// after the shapes of Weber and Penn's "Creation and Rendering of Realistic Trees".
float profile(int shape, float u) {
    switch (shape) {
        case 0: return 1 - 0.8f * u;                                       // conical
        case 1: return 0.2f + 0.8f * std::sin(pi * clampf(u, 0, 1));       // spherical
        case 2: return 0.2f + 0.8f * std::sqrt(std::max(0.0f, 1 - u * u)); // hemispherical
        case 3: return 1;                                                  // cylindrical
        case 4: return std::max(0.2f, u < 0.3f ? u / 0.3f : (1 - u) / 0.7f);   // flame
        default: return 0.2f + 0.8f * u;                                   // inverse cone
    }
}

// ---------------------------------------------------------------------------------------------
// Mesh building
// ---------------------------------------------------------------------------------------------

/// Generous limits, so a slider pushed to the end makes a heavy mesh rather than a frozen app.
constexpr size_t maxVertices = 600'000;
constexpr size_t maxStemsPerNode = 40'000;

struct Builder {
    std::vector<float> vertices;
    std::vector<uint32_t> indices;
    std::vector<float3> leafPoints;
    int lod = 0;
    bool full() const { return vertices.size() / 8 >= maxVertices; }
    uint32_t vertex(float3 p, float3 n, float u, float v) {
        vertices.insert(vertices.end(), {p.x, p.y, p.z, n.x, n.y, n.z, u, v});
        return uint32_t(vertices.size() / 8 - 1);
    }
};

/// The cylinder around a stem: a ring of `sides` + 1 vertices per point (the last one repeats
/// the first with u at the strip's end, so the bark texture wraps once around without a smear).
void emitStem(Builder& out, const Stem& s, int sides) {
    if (out.full() || s.points.size() < 2) return;
    float u0, u1;
    TreeAtlas::barkStrip(s.bark, u0, u1);
    // Square texels: the strip's width is the circumference, so the strip's height covers
    // (texture height / strip width) circumferences.
    float circumference = 2 * pi * std::max(s.radii[0], 0.01f);
    float stripPixels = (u1 - u0) * TreeAtlas::width;
    float vScale = 1 / (circumference * float(TreeAtlas::height) / stripPixels);
    uint32_t first = uint32_t(out.vertices.size() / 8);
    size_t n = s.points.size();
    // Parallel transport keeps the rings from twisting where the curve bends.
    float3 t0 = normalize(s.points[1] - s.points[0]);
    float3 normal = anyPerpendicular(t0);
    for (size_t i = 0; i < n; i++) {
        float3 a = s.points[i > 0 ? i - 1 : 0], b = s.points[i + 1 < n ? i + 1 : n - 1];
        float3 t = b - a;
        t = length(t) > 1e-6f ? normalize(t) : t0;
        normal = normal - t * dot(normal, t);
        normal = length(normal) > 1e-5f ? normalize(normal) : anyPerpendicular(t);
        float3 binormal = cross(t, normal);
        for (int k = 0; k <= sides; k++) {
            float angle = 2 * pi * float(k) / float(sides);
            float3 dir = normal * std::cos(angle) + binormal * std::sin(angle);
            out.vertex(s.points[i] + dir * s.radii[i], dir, lerpf(u0, u1, float(k) / float(sides)), s.arc[i] * vScale);
        }
    }
    uint32_t ring = uint32_t(sides + 1);
    for (uint32_t i = 0; i + 1 < n; i++) {
        for (uint32_t k = 0; k < uint32_t(sides); k++) {
            uint32_t a = first + i * ring + k, b = a + 1, c = a + ring, d = c + 1;
            out.indices.insert(out.indices.end(), {a, b, c, b, d, c});
        }
    }
}

/// Sides and rings for a stem of radius r: thin twigs get fewer (they're a few pixels wide).
int stemSides(int sides, float r, int lod) {
    int s = r < 0.012f ? 3 : (r < 0.035f ? std::min(sides, 4) : sides);
    if (lod == 1) s = std::max(3, (s + 1) / 2);
    if (lod >= 2) s = 3;
    return s;
}

/// Bend parameters of a stem-growing node, including its enabled Noise and Twist children.
Bend nodeBend(const TreeGraph& g, const TreeNode& node) {
    Bend b;
    if (node.kind == TreeNodeKind::Trunk) {
        b.gravity = node.get("gravity");
        b.flare = node.get("flare");
    } else if (node.kind == TreeNodeKind::Branches) {
        b.gravity = node.get("gravity");
        b.upward = node.get("upward");
        b.wobble = node.get("randomness");
    } else if (node.kind == TreeNodeKind::Stems) {
        b.arch = node.get("curve");
        b.wobble = 0.15f;
    }
    for (int id : g.children(node.id)) {
        const TreeNode* c = g.node(id);
        if (!c || !c->enabled) continue;
        if (c->kind == TreeNodeKind::Noise) {
            b.noiseAmplitude += c->get("amplitude");
            b.noiseFrequency = c->get("frequency");
        } else if (c->kind == TreeNodeKind::Twist) {
            b.twist += c->get("angle") * degrees;
        }
    }
    return b;
}

std::vector<Stem> growRoot(const TreeNode& node, const Bend& bend, Rng& rng, int lod) {
    std::vector<Stem> stems;
    int segmentsParam = int(node.get("segments"));
    if (node.kind == TreeNodeKind::Trunk) {
        float lean = node.get("lean") * degrees;
        float az = rng.range(0, 2 * pi);
        float3 dir = normalize(float3{std::cos(az) * std::sin(lean), std::cos(lean), std::sin(az) * std::sin(lean)});
        float r0 = node.get("radius");
        int segments = lod > 0 ? std::max(2, segmentsParam / 2) : segmentsParam;
        stems.push_back(growStem({0, 0, 0}, dir, node.get("height"), r0, r0 * node.get("taper"), segments, bend, rng,
                                 int(node.get("bark"))));
    } else {   // Stems: a bush's many stems from a patch of ground
        int count = int(node.get("count"));
        float height = node.get("height"), variation = node.get("heightVariation");
        float spread = node.get("spread") * degrees, footprint = node.get("footprint");
        for (int i = 0; i < count; i++) {
            float az = rng.range(0, 2 * pi), dist = footprint * std::sqrt(rng.next());
            float3 outward{std::cos(az), 0, std::sin(az)};
            float tilt = spread * (0.25f + 0.75f * std::sqrt(rng.next()));
            float3 dir = normalize(float3{0, 1, 0} * std::cos(tilt) + outward * std::sin(tilt));
            float len = height * (1 - variation * rng.next());
            float r0 = node.get("radius") * (0.6f + 0.4f * len / std::max(height, 0.01f));
            int segments = std::max(2, std::min(segmentsParam, int(std::ceil(len / 0.15f))));
            if (lod > 0) segments = std::max(2, segments / 2);
            Bend b = bend;
            b.archDirection = outward;
            stems.push_back(growStem(outward * dist, dir, len, r0, r0 * node.get("taper"), segments, b, rng,
                                     int(node.get("bark"))));
        }
    }
    return stems;
}

std::vector<Stem> growBranches(const TreeNode& node, const std::vector<Stem>& parents, const Bend& bend, Rng& rng,
                               int lod) {
    std::vector<Stem> stems;
    int count = int(node.get("count")), whorl = std::max(1, int(node.get("whorl")));
    int levels = (count + whorl - 1) / whorl;
    float start = node.get("start"), end = std::max(node.get("start"), node.get("end"));
    float randomness = node.get("randomness");
    float rotation = node.get("rotation") * degrees;
    int shape = int(node.get("profile"));
    int segmentsParam = int(node.get("segments"));
    for (const Stem& parent : parents) {
        if (stems.size() >= maxStemsPerNode) break;
        float phase = rng.range(0, 2 * pi);
        int made = 0;
        for (int level = 0; level < levels && made < count; level++) {
            float u = levels > 1 ? (float(level) + 0.5f + rng.signedUnit() * 0.45f * randomness) / float(levels) : 0.5f;
            u = clampf(u, 0, 1);
            float t = lerpf(start, end, u);
            float3 p, tangent;
            float pr;
            parent.sample(t, p, tangent, pr);
            float3 n = anyPerpendicular(tangent), bn = cross(tangent, n);
            phase += rotation;
            for (int w = 0; w < whorl && made < count; w++, made++) {
                float az = phase + 2 * pi * float(w) / float(whorl) + rng.signedUnit() * randomness * 0.35f;
                float3 radial = n * std::cos(az) + bn * std::sin(az);
                float angle = node.get("angle") + node.get("angleFalloff") * 45 * (2 * u - 1) +
                              rng.signedUnit() * node.get("angleVariation");
                angle = clampf(angle, 0, 170) * degrees;
                float3 dir = normalize(tangent * std::cos(angle) + radial * std::sin(angle));
                float shapeFactor = profile(shape, u);
                float len = parent.length() * node.get("length") * shapeFactor * (1 + randomness * 0.5f * rng.signedUnit());
                if (len < 0.03f) continue;
                float r0 = std::min(pr * node.get("radius") * (0.6f + 0.4f * shapeFactor), pr * 0.9f);
                int segments = std::max(2, std::min(segmentsParam, int(std::ceil(len / 0.2f))));
                if (lod > 0) segments = std::max(2, (segments + 1) / 2);
                stems.push_back(growStem(p, dir, len, r0, std::max(r0 * node.get("taper"), 0.0015f), segments, bend, rng,
                                         parent.bark));
            }
        }
    }
    return stems;
}

void emitLeaves(Builder& out, const TreeNode& node, const std::vector<Stem>& parents, Rng& rng) {
    int count = int(node.get("count"));
    float size = node.get("size");
    // The simpler meshes keep one card in `keepEvery`, each larger by its square root: about the
    // same leaf area with a fraction of the triangles. Which cards stay is random (not every n-th
    // along a twig), so the crown thins out evenly.
    const float keepEvery = out.lod == 0 ? 1.0f : (out.lod == 1 ? 3.0f : 8.0f);
    size *= std::sqrt(keepEvery);
    Rng keep(hashMix(uint32_t(node.id), 977u));
    float start = node.get("start"), end = std::max(node.get("start"), node.get("end"));
    float variation = node.get("sizeVariation"), facing = node.get("facing");
    float tipCluster = node.get("tipCluster");
    int cards = std::max(1, int(node.get("cross")));
    float u0, v0, u1, v1;
    TreeAtlas::leafCell(int(node.get("style")), u0, v0, u1, v1);
    float aspect = (u1 - u0) * TreeAtlas::width / ((v1 - v0) * TreeAtlas::height);
    for (const Stem& parent : parents) {
        for (int i = 0; i < count; i++) {
            if (out.full()) return;
            // Drawn either way, so every level of detail places its cards where the full mesh does.
            bool kept = keep.next() * keepEvery < 1.0f;
            bool tip = rng.next() < tipCluster;
            float t = tip ? rng.range(0.85f, 1.0f) : lerpf(start, end, (float(i) + rng.next()) / float(std::max(count, 1)));
            float3 p, tangent;
            float pr;
            parent.sample(t, p, tangent, pr);
            float3 n = anyPerpendicular(tangent), bn = cross(tangent, n);
            float az = rng.range(0, 2 * pi);
            float3 radial = n * std::cos(az) + bn * std::sin(az);
            float angle = clampf(node.get("angle") + rng.signedUnit() * 15, 0, 170) * degrees;
            float3 d = normalize(tangent * std::cos(angle) + radial * std::sin(angle));
            float len = size * (1 - variation * rng.next());
            float width = len * aspect;
            float3 base = p + radial * (pr * 0.7f);
            if (!kept) {
                // Keep the random sequence the same as when the card is made (orientation draws).
                rng.direction();
                continue;
            }

            // Card orientation: a random plane through the leaf direction, turned towards the
            // sky by `facing` (leaves present their face to the light).
            float3 random = normalize(cross(d, rng.direction()) + anyPerpendicular(d) * 0.01f);
            float3 up = float3{0, 1, 0} - d * d.y;
            float3 face = random;
            if (length(up) > 0.05f) {
                up = normalize(up);
                if (dot(random, up) < 0) random = -random;
                face = normalize(random * (1 - facing) + up * facing + float3{0, 1e-4f, 0});
            }
            for (int c = 0; c < cards; c++) {
                float3 fn = c == 0 ? face : rotateAround(face, d, pi * float(c) / float(cards));
                float3 side = normalize(cross(fn, d)) * (width * 0.5f);
                float3 top = base + d * len;
                uint32_t a = out.vertex(base - side, fn, u0, v1);
                uint32_t b = out.vertex(base + side, fn, u1, v1);
                uint32_t e = out.vertex(top + side, fn, u1, v0);
                uint32_t f = out.vertex(top - side, fn, u0, v0);
                out.indices.insert(out.indices.end(), {a, b, e, a, e, f});
            }
            out.leafPoints.push_back(base + d * (len * 0.5f));
        }
    }
}

void growNode(const TreeGraph& g, const TreeNode& node, const std::vector<Stem>* parents, Builder& out) {
    Rng rng(hashMix(g.seed, uint32_t(node.id)));
    Bend bend = nodeBend(g, node);
    std::vector<Stem> stems = parents ? growBranches(node, *parents, bend, rng, out.lod) : growRoot(node, bend, rng, out.lod);
    int sides = int(node.get("sides"));
    for (const Stem& s : stems) {
        float r = s.radii[0];
        // Far away the twigs are thinner than a pixel: the simpler mesh leaves them out (their
        // leaves stay, hanging where the twigs would be).
        if (node.kind == TreeNodeKind::Branches && r < (out.lod == 0 ? 0.0f : out.lod == 1 ? 0.02f : 0.05f)) continue;
        if (r < 0.002f) continue;
        emitStem(out, s, stemSides(sides, r, out.lod));
    }
    for (int id : g.children(node.id)) {
        const TreeNode* child = g.node(id);
        if (!child || !child->enabled) continue;
        if (child->kind == TreeNodeKind::Leaves) emitLeaves(out, *child, stems, rng);
        else if (child->kind == TreeNodeKind::Branches) growNode(g, *child, &stems, out);
    }
}

}  // namespace

TreeMeshData generateTreeMesh(const TreeGraph& graph, int lod) {
    Builder out;
    out.lod = lod;
    for (const TreeNode& n : graph.nodes) {
        if (n.parent != 0 || !n.enabled) continue;
        if (n.kind == TreeNodeKind::Trunk || n.kind == TreeNodeKind::Stems) growNode(graph, n, nullptr, out);
    }
    TreeMeshData mesh;
    // Bounds, for culling and for the shaders (sway and crown shading scale with them).
    float top = 0.5f;
    for (size_t i = 0; i < out.vertices.size(); i += 8) top = std::max(top, out.vertices[i + 1]);
    float3 middle{0, top * 0.5f, 0};
    float reach = 0;
    for (size_t i = 0; i < out.vertices.size(); i += 8)
        reach = std::max(reach, length(float3{out.vertices[i], out.vertices[i + 1], out.vertices[i + 2]} - middle));
    mesh.height = top;
    mesh.boundRadius = reach * 1.05f + top * 0.04f;   // the top sways by a few percent of the height
    if (!out.leafPoints.empty()) {
        float sum = 0;
        for (float3 p : out.leafPoints) sum += p.y;
        mesh.crownCenter = sum / float(out.leafPoints.size());
        float spread = 0;
        for (float3 p : out.leafPoints) {
            float3 d = p - float3{0, mesh.crownCenter, 0};
            spread += dot(d, d);
        }
        mesh.crownRadius = std::max(0.3f, std::sqrt(spread / float(out.leafPoints.size())) * 1.3f);
    } else {
        mesh.crownCenter = top * 0.6f;
        mesh.crownRadius = std::max(0.3f, top * 0.4f);
    }
    mesh.vertices = std::move(out.vertices);
    mesh.indices = std::move(out.indices);
    return mesh;
}

// ---------------------------------------------------------------------------------------------
// The leaf and bark atlas
// ---------------------------------------------------------------------------------------------

namespace TreeAtlas {

namespace {

// Layout: leaf cells in a 2 × 3 grid over x < 640 (u < 0.625, below the shaders' 0.65 leaf/bark
// split); bark strips of 84 pixels from x = 688. Cells are inset a couple of pixels so the
// mipmaps of one cell don't reach into the next.
constexpr int leafRegion = 640, cellWidth = 320, cellRows = 3;
constexpr int barkStart = 688, stripWidth = 84;
constexpr int inset = 2;

int cellTop(int row) { return row * height / cellRows; }

struct Image {
    std::vector<float> rgb = std::vector<float>(size_t(width) * height * 3, 0.0f);
    std::vector<float> alpha = std::vector<float>(size_t(width) * height, 0.0f);
    /// Blends a color over a pixel with the given coverage (painter's order).
    void blend(int x, int y, float3 c, float coverage) {
        if (coverage <= 0) return;
        size_t i = size_t(y) * width + size_t(x);
        for (int k = 0; k < 3; k++) rgb[i * 3 + k] = lerpf(rgb[i * 3 + k], (&c.x)[k], coverage);
        alpha[i] = alpha[i] + coverage * (1 - alpha[i]);
    }
};

/// Leaves differ a little in shade: some yellower, some bluer (hue -1...1). Small, since the
/// type's leaf color is multiplied in on top.
float3 leafHue(float l, float hue) { return float3{l * (1 + 0.05f * hue), l, l * (1 - 0.07f * hue)}; }

/// Draws in one cell: coordinates in pixels from the cell's bottom middle, y up (the direction
/// the card grows in, from its base at the twig).
struct Cell {
    Image& image;
    int x0, y0, x1, y1;   // pixel bounds (y0 top)
    float cx() const { return 0.5f * float(x0 + x1); }

    /// `shade(x, y)` returns the signed distance (pixels, < 0 inside) and the color at a point
    /// in cell coordinates; it's evaluated over the given bounding box.
    template <typename F>
    void shape(float minX, float minY, float maxX, float maxY, F shade) {
        int px0 = std::max(x0 + inset + 2, int(std::floor(cx() + minX - 2)));
        int px1 = std::min(x1 - inset - 3, int(std::ceil(cx() + maxX + 2)));
        int py0 = std::max(y0 + inset + 2, int(std::floor(float(y1) - maxY - 2)));
        int py1 = std::min(y1 - inset - 3, int(std::ceil(float(y1) - minY + 2)));
        for (int py = py0; py <= py1; py++) {
            for (int px = px0; px <= px1; px++) {
                float x = float(px) + 0.5f - cx(), y = float(y1) - (float(py) + 0.5f);
                float3 color;
                float d = shade(x, y, color);
                image.blend(px, py, color, clampf(0.5f - d, 0, 1));
            }
        }
    }

    /// A tapered line (twig, stem or needle).
    void twig(float ax, float ay, float bx, float by, float ra, float rb, float3 color) {
        float r = std::max(ra, rb);
        shape(std::min(ax, bx) - r, std::min(ay, by) - r, std::max(ax, bx) + r, std::max(ay, by) + r,
              [&](float x, float y, float3& c) {
                  float dx = bx - ax, dy = by - ay;
                  float h = clampf(((x - ax) * dx + (y - ay) * dy) / std::max(dx * dx + dy * dy, 1e-6f), 0, 1);
                  float ex = x - ax - dx * h, ey = y - ay - dy * h;
                  c = color * (0.85f + 0.15f * h);
                  return std::sqrt(ex * ex + ey * ey) - lerpf(ra, rb, h);
              });
    }

    /// A leaf blade from (bx, by) pointing at `angle` (radians from up, clockwise), `len` long and
    /// `wide` across at its widest. `peak`: where along it the widest point is (0...1).
    void leaf(float bx, float by, float angle, float len, float wide, float peak, float brightness, float hue) {
        float dx = std::sin(angle), dy = std::cos(angle);
        float k = std::log(0.5f) / std::log(std::clamp(peak, 0.05f, 0.95f));   // sin(pi * xn^k) peaks at xn = peak
        float reach = len + wide;
        shape(bx - reach, by - reach, bx + reach, by + reach, [&](float x, float y, float3& c) {
            float lx = (x - bx) * dx + (y - by) * dy;        // along the leaf
            float ly = -(x - bx) * dy + (y - by) * dx;       // across
            float xn = lx / len;
            float half = xn > 0 && xn < 1 ? 0.5f * wide * std::pow(std::sin(pi * std::pow(xn, k)), 0.75f) : 0;
            float d = std::fabs(ly) - half;
            if (xn < 0) d = std::max(d, -lx);
            if (xn > 1) d = std::max(d, lx - len);
            // Darker near the stalk and along the midrib and edge, a few faint side veins.
            float l = brightness * (0.82f + 0.18f * clampf(xn, 0, 1));
            if (std::fabs(ly) < 1.1f + wide * 0.015f) l *= 0.8f;
            float vein = std::fabs(std::sin((lx - std::fabs(ly) * 0.8f) * 0.22f));
            l *= 0.97f + 0.03f * vein;
            if (d > -2.0f) l *= 0.92f;
            c = leafHue(l, hue);
            return d;
        });
    }

    /// A palmate (maple-like) leaf with five lobes around (x, y).
    void palmate(float x0c, float y0c, float radius, float rotation, float brightness, float hue) {
        shape(x0c - radius * 1.1f, y0c - radius * 1.1f, x0c + radius * 1.1f, y0c + radius * 1.1f, [&](float x, float y, float3& c) {
            float ax = x - x0c, ay = y - y0c;
            float r = std::sqrt(ax * ax + ay * ay);
            float theta = std::atan2(ax, ay) - rotation;
            float lobes = std::pow(std::fabs(std::cos(theta * 2.5f)), 2.0f);
            // The notch between the two lower lobes, where the stalk joins.
            float bottom = smoothstepf(2.3f, 3.1f, std::fabs(theta));
            float edge = radius * (0.5f + 0.5f * lobes) * (1 - 0.45f * bottom);
            float l = brightness * (0.85f + 0.15f * clampf(r / radius, 0, 1));
            float vein = std::fabs(std::sin(theta * 2.5f));
            if (vein < 0.06f) l *= 0.88f;
            c = leafHue(l, hue);
            return (r - edge) * 0.8f;
        });
    }
};

const float3 twigColor{0.55f, 0.47f, 0.36f};

void drawLeafCell(Image& image, int style) {
    int col = style % 2, row = style / 2;
    Cell cell{image, col * cellWidth, cellTop(row), (col + 1) * cellWidth, cellTop(row + 1)};
    float h = float(cell.y1 - cell.y0);
    Rng rng(hashMix(1234u, uint32_t(style)));
    auto bright = [&] { return rng.range(0.78f, 1.04f); };
    switch (style) {
        case 0: {   // broadleaf spray: a twig with two side shoots, set with alternate ovate leaves
            float shoots[3][4] = {{0, 4, 0, h * 0.7f}, {0, 70, -95, 215}, {0, 110, 95, 245}};
            for (auto& sh : shoots) cell.twig(sh[0], sh[1], sh[2], sh[3], sh[1] < 10 ? 3.5f : 2.4f, 1.3f, twigColor);
            for (int k = 0; k < 3; k++) {
                float ax = shoots[k][0], ay = shoots[k][1], bx = shoots[k][2], by = shoots[k][3];
                float dir = std::atan2(bx - ax, by - ay);
                int leaves = k == 0 ? 6 : 4;
                for (int j = 0; j < leaves; j++) {
                    float t = (float(j) + 0.6f) / float(leaves);
                    float side = j % 2 ? 1.0f : -1.0f;
                    float len = (k == 0 ? 96 : 78) * rng.range(0.85f, 1.05f);
                    cell.leaf(lerpf(ax, bx, t), lerpf(ay, by, t), dir + side * rng.range(0.7f, 1.0f), len, len * 0.6f, 0.42f,
                              bright(), rng.signedUnit());
                }
                cell.leaf(bx, by, dir + rng.signedUnit() * 0.1f, k == 0 ? 92 : 70, k == 0 ? 56 : 44, 0.42f, bright(),
                          rng.signedUnit());
            }
            break;
        }
        case 1: {   // needle spray: a twig with side twigs, densely set with needles
            auto needles = [&](float ax, float ay, float bx, float by, float len) {
                float dx = bx - ax, dy = by - ay, l = std::sqrt(dx * dx + dy * dy);
                float base = std::atan2(dx, dy);
                for (float s = 6; s < l - 2; s += 2.6f) {
                    float px = ax + dx * s / l, py = ay + dy * s / l;
                    for (int side = -1; side <= 1; side += 2) {
                        float a = base + float(side) * (0.8f + rng.signedUnit() * 0.25f);
                        float nl = len * rng.range(0.75f, 1.1f) * (0.6f + 0.4f * std::min(1.0f, s / 30));
                        // Older needles towards the twig's base are darker.
                        float3 c = float3{1, 1, 1} * bright() * (0.75f + 0.25f * s / l);
                        cell.twig(px, py, px + std::sin(a) * nl, py + std::cos(a) * nl, 2.1f, 1.2f, c);
                    }
                }
                cell.twig(ax, ay, bx, by, 2.6f, 1.2f, twigColor);
            };
            needles(0, 60, -95, h * 0.55f, 34);
            needles(0, 110, 95, h * 0.68f, 34);
            needles(0, 180, -70, h * 0.88f, 30);
            needles(0, 4, 0, h - 12, 46);
            break;
        }
        case 2: {   // small round leaves (birch, aspen): a slender twig with side shoots
            cell.twig(0, 4, 10, h * 0.85f, 2.4f, 1.0f, twigColor);
            float shoots[3][4] = {{3, 70, -95, 190}, {6, 140, 100, 250}, {8, 210, -60, 300}};
            for (auto& s : shoots) cell.twig(s[0], s[1], s[2], s[3], 1.6f, 0.9f, twigColor);
            for (int j = 0; j < 34; j++) {
                int shoot = j % 4;
                float t = rng.range(0.25f, 1.0f);
                float ax, ay, bx, by;
                if (shoot == 3) { ax = 0; ay = 4; bx = 10; by = h * 0.85f; }
                else { ax = shoots[shoot][0]; ay = shoots[shoot][1]; bx = shoots[shoot][2]; by = shoots[shoot][3]; }
                float x = lerpf(ax, bx, t), y = lerpf(ay, by, t);
                float dir = std::atan2(bx - ax, by - ay) + rng.signedUnit() * 1.3f;
                cell.leaf(x, y, dir, rng.range(44, 58), rng.range(34, 42), 0.35f, bright(), rng.signedUnit());
            }
            break;
        }
        case 3: {   // dense shrub: a ball of small leaves
            float cy = h * 0.5f;
            for (int j = 0; j < 5; j++) cell.twig(0, 4, rng.signedUnit() * 90, cy + rng.signedUnit() * 70, 2.2f, 1.0f, twigColor);
            for (int j = 0; j < 110; j++) {
                float a = rng.range(0, 2 * pi), r = 112 * std::sqrt(rng.next());
                float x = std::sin(a) * r, y = cy + std::cos(a) * r;
                float dir = a + rng.signedUnit() * 0.9f;
                cell.leaf(x, y, dir, rng.range(38, 50), rng.range(22, 28), 0.45f, bright(), rng.signedUnit());
            }
            break;
        }
        case 4: {   // willow: long narrow leaves along a hanging twig
            cell.twig(0, 4, 0, h - 10, 2.4f, 1.0f, twigColor);
            for (int j = 0; j < 18; j++) {
                float side = j % 2 ? 1.0f : -1.0f;
                float y = 14 + float(j) * 14;
                cell.leaf(side * 1.5f, y, side * rng.range(0.15f, 0.45f), std::min(140.0f, h - y - 8), 20, 0.5f, bright(),
                          rng.signedUnit());
            }
            break;
        }
        default: {   // maple: three palmate leaves on long stalks
            float leaves[3][3] = {{-68, 120, 74}, {72, 150, 70}, {0, 236, 84}};
            for (auto& l : leaves) cell.twig(0, 4, l[0], l[1] - l[2] * 0.35f, 2.0f, 1.4f, twigColor);
            for (auto& l : leaves) cell.palmate(l[0], l[1], l[2], std::atan2(l[0], l[1]) * 0.6f, bright(), rng.signedUnit());
            break;
        }
    }
}

// Periodic value noise (wraps every `px` × `py` lattice cells), so bark tiles around the stem
// and along it without seams.
float lattice(int x, int y, int px, int py, uint32_t seed) {
    x = ((x % px) + px) % px;
    y = ((y % py) + py) % py;
    return float(hashMix(hashMix(seed, uint32_t(x)), uint32_t(y)) >> 8) * (1.0f / 16777216.0f);
}

float periodicNoise(float x, float y, int px, int py, uint32_t seed) {
    int ix = int(std::floor(x)), iy = int(std::floor(y));
    float fx = x - float(ix), fy = y - float(iy);
    fx = fx * fx * (3 - 2 * fx);
    fy = fy * fy * (3 - 2 * fy);
    float a = lattice(ix, iy, px, py, seed), b = lattice(ix + 1, iy, px, py, seed);
    float c = lattice(ix, iy + 1, px, py, seed), d = lattice(ix + 1, iy + 1, px, py, seed);
    return lerpf(lerpf(a, b, fx), lerpf(c, d, fx), fy);
}

/// Fractal noise over fx, fy in 0...1 (one strip), `px` × `py` cells in the first octave.
float periodicFbm(float fx, float fy, int px, int py, uint32_t seed, int octaves) {
    float sum = 0, weight = 0, amp = 1;
    for (int o = 0; o < octaves; o++) {
        int sx = px << o, sy = py << o;
        sum += periodicNoise(fx * float(sx), fy * float(sy), sx, sy, seed + uint32_t(o) * 101u) * amp;
        weight += amp;
        amp *= 0.5f;
    }
    return sum / weight;
}

/// Brightness of a bark style at (fx, fy) in 0...1 over its strip (x: around the stem).
float barkBrightness(int style, float fx, float fy) {
    switch (style) {
        case 0: {   // furrowed: long ridges with dark grooves between them (oak, elm)
            // Ridged noise (1 - |2n - 1|) stretched along the stem: narrow dark grooves where the
            // noise crosses its middle, broad ridges in between.
            float n = periodicFbm(fx, fy, 9, 5, 11u, 4);
            float ridge = 1 - std::fabs(2 * n - 1);
            float fine = periodicFbm(fx, fy, 18, 90, 12u, 2);
            return (0.3f + 0.7f * smoothstepf(0.55f, 0.85f, ridge)) * (0.82f + 0.18f * fine);
        }
        case 1: {   // birch: white, with dark horizontal lenticels and a few black patches
            float base = 0.88f + 0.1f * periodicFbm(fx, fy, 4, 40, 21u, 3);
            float dashes = periodicNoise(fx * 3, fy * 140, 3, 140, 22u);
            float patches = periodicFbm(fx, fy, 3, 12, 23u, 3);
            float dark = std::max(smoothstepf(0.72f, 0.8f, dashes), smoothstepf(0.66f, 0.72f, patches));
            return lerpf(base, 0.18f, dark);
        }
        case 2: {   // plated: flat plates split by dark cracks (pine)
            const int cx = 4, cy = 26;
            float x = fx * cx, y = fy * cy;
            int ix = int(std::floor(x)), iy = int(std::floor(y));
            float f1 = 1e9f, f2 = 1e9f;
            float shade = 0;
            for (int j = -1; j <= 1; j++) {
                for (int i = -1; i <= 1; i++) {
                    float ox = lattice(ix + i, iy + j, cx, cy, 31u), oy = lattice(ix + i, iy + j, cx, cy, 32u);
                    // Plates are wider than tall: measure in pixels of the strip.
                    float dx = (float(ix + i) + ox - x) * (float(stripWidth) / cx);
                    float dy = (float(iy + j) + oy - y) * (float(height) / cy);
                    float d = std::sqrt(dx * dx + dy * dy);
                    if (d < f1) {
                        f2 = f1;
                        f1 = d;
                        shade = lattice(ix + i, iy + j, cx, cy, 33u);
                    } else if (d < f2) {
                        f2 = d;
                    }
                }
            }
            float crack = smoothstepf(0.5f, 3.5f, f2 - f1);
            float grain = periodicFbm(fx, fy, 8, 60, 34u, 2);
            return (0.55f + 0.4f * shade) * lerpf(0.2f, 1.0f, crack) * (0.88f + 0.12f * grain);
        }
        default:    // smooth (beech, young shoots)
            return 0.72f + 0.22f * periodicFbm(fx, fy, 4, 30, 41u, 4);
    }
}

}  // namespace

void leafCell(int style, float& u0, float& v0, float& u1, float& v1) {
    style = std::clamp(style, 0, leafStyles - 1);
    int col = style % 2, row = style / 2;
    u0 = float(col * cellWidth + inset) / width;
    u1 = float((col + 1) * cellWidth - inset) / width;
    v0 = float(cellTop(row) + inset) / height;
    v1 = float(cellTop(row + 1) - inset) / height;
}

void barkStrip(int style, float& u0, float& u1) {
    style = std::clamp(style, 0, barkStyles - 1);
    u0 = float(barkStart + style * stripWidth + inset) / width;
    u1 = float(barkStart + (style + 1) * stripWidth - inset) / width;
}

std::vector<uint8_t> generate() {
    Image image;
    for (int s = 0; s < leafStyles; s++) drawLeafCell(image, s);

    // Under the transparent parts of each cell, the cell's average leaf color: mipmaps then
    // blend the cut-out edges with leaf color rather than black.
    for (int s = 0; s < leafStyles; s++) {
        int col = s % 2, row = s / 2;
        int x0 = col * cellWidth, x1 = x0 + cellWidth, y0 = cellTop(row), y1 = cellTop(row + 1);
        double sum[3] = {0, 0, 0}, n = 0;
        for (int y = y0; y < y1; y++)
            for (int x = x0; x < x1; x++) {
                size_t i = size_t(y) * width + size_t(x);
                if (image.alpha[i] < 0.8f) continue;
                for (int k = 0; k < 3; k++) sum[k] += image.rgb[i * 3 + k];
                n++;
            }
        for (int y = y0; y < y1; y++)
            for (int x = x0; x < x1; x++) {
                size_t i = size_t(y) * width + size_t(x);
                float a = image.alpha[i];
                if (a >= 0.5f) {
                    // Partly covered edge pixels were blended with black: undo that.
                    for (int k = 0; k < 3; k++) image.rgb[i * 3 + k] /= std::max(a, 1e-3f);
                    continue;
                }
                for (int k = 0; k < 3; k++) image.rgb[i * 3 + k] = n > 0 ? float(sum[k] / n) : 0.8f;
            }
    }
    // The gap between leaves and bark, and the bark strips.
    for (int y = 0; y < height; y++) {
        for (int x = leafRegion; x < width; x++) {
            size_t i = size_t(y) * width + size_t(x);
            float l;
            if (x < barkStart) {
                l = 0.6f;
            } else {
                int style = std::min((x - barkStart) / stripWidth, barkStyles - 1);
                float fx = (float(x - barkStart - style * stripWidth) + 0.5f) / stripWidth;
                float fy = (float(y) + 0.5f) / height;
                l = barkBrightness(style, fx, fy);
            }
            image.rgb[i * 3] = image.rgb[i * 3 + 1] = image.rgb[i * 3 + 2] = l;
            image.alpha[i] = 1;
        }
    }

    std::vector<uint8_t> px(size_t(width) * height * 4);
    for (size_t i = 0; i < size_t(width) * height; i++) {
        for (int k = 0; k < 3; k++) px[i * 4 + k] = uint8_t(clampf(image.rgb[i * 3 + k], 0, 1) * 255 + 0.5f);
        px[i * 4 + 3] = uint8_t(clampf(image.alpha[i], 0, 1) * 255 + 0.5f);
    }
    return px;
}

}  // namespace TreeAtlas

}  // namespace leggara
