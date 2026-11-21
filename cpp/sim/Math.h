#pragma once

// The small amount of vector and matrix math the engine needs, standing in for Swift's `simd`.
// Matrices are column-major (columns[0..3]), like simd and like the shaders expect, so a
// float4x4 can be copied into a uniform buffer as is. float4 and float4x4 are 16-byte aligned
// for the same reason; float3 is a plain 12-byte vector and never goes into a uniform struct.

#include <algorithm>
#include <cmath>

namespace leggara {

constexpr float kPi = 3.14159265358979f;

struct float2 {
    float x = 0, y = 0;
    constexpr float2() = default;
    constexpr float2(float x_, float y_) : x(x_), y(y_) {}
};

struct float3 {
    float x = 0, y = 0, z = 0;
    constexpr float3() = default;
    constexpr float3(float x_, float y_, float z_) : x(x_), y(y_), z(z_) {}
    static constexpr float3 repeating(float v) { return {v, v, v}; }
};

struct alignas(16) float4 {
    float x = 0, y = 0, z = 0, w = 0;
    constexpr float4() = default;
    constexpr float4(float x_, float y_, float z_, float w_) : x(x_), y(y_), z(z_), w(w_) {}
    constexpr float4(float3 v, float w_) : x(v.x), y(v.y), z(v.z), w(w_) {}
    constexpr float3 xyz() const { return {x, y, z}; }
    float& operator[](int i) { return (&x)[i]; }
    float operator[](int i) const { return (&x)[i]; }
};

// float3
constexpr float3 operator+(float3 a, float3 b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
constexpr float3 operator-(float3 a, float3 b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
constexpr float3 operator*(float3 a, float3 b) { return {a.x * b.x, a.y * b.y, a.z * b.z}; }
constexpr float3 operator*(float3 a, float s) { return {a.x * s, a.y * s, a.z * s}; }
constexpr float3 operator*(float s, float3 a) { return a * s; }
constexpr float3 operator/(float3 a, float s) { return {a.x / s, a.y / s, a.z / s}; }
constexpr float3 operator-(float3 a) { return {-a.x, -a.y, -a.z}; }
inline float3& operator+=(float3& a, float3 b) { a = a + b; return a; }
inline float3& operator-=(float3& a, float3 b) { a = a - b; return a; }
inline float3& operator*=(float3& a, float s) { a = a * s; return a; }

constexpr float dot(float3 a, float3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
constexpr float3 cross(float3 a, float3 b) {
    return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x};
}
inline float length(float3 v) { return std::sqrt(dot(v, v)); }
inline float3 normalize(float3 v) { return v * (1.0f / length(v)); }
inline float distance(float3 a, float3 b) { return length(a - b); }
constexpr float3 mix(float3 a, float3 b, float t) { return a + (b - a) * t; }
constexpr float reduceAdd(float3 v) { return v.x + v.y + v.z; }

// float4
constexpr float4 operator+(float4 a, float4 b) { return {a.x + b.x, a.y + b.y, a.z + b.z, a.w + b.w}; }
constexpr float4 operator-(float4 a, float4 b) { return {a.x - b.x, a.y - b.y, a.z - b.z, a.w - b.w}; }
constexpr float4 operator*(float4 a, float s) { return {a.x * s, a.y * s, a.z * s, a.w * s}; }
constexpr float dot(float4 a, float4 b) { return a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w; }

constexpr float clampf(float v, float lo, float hi) { return std::min(std::max(v, lo), hi); }

struct alignas(16) float4x4 {
    float4 columns[4] = {{1, 0, 0, 0}, {0, 1, 0, 0}, {0, 0, 1, 0}, {0, 0, 0, 1}};

    constexpr float4x4() = default;
    constexpr float4x4(float4 c0, float4 c1, float4 c2, float4 c3) : columns{c0, c1, c2, c3} {}

    static constexpr float4x4 identity() { return {}; }

    /// Element at (row, column).
    float operator()(int row, int column) const { return columns[column][row]; }

    float4x4 transposed() const {
        float4x4 t;
        for (int c = 0; c < 4; c++)
            for (int r = 0; r < 4; r++) t.columns[c][r] = columns[r][c];
        return t;
    }

    /// General inverse (cofactor expansion). Used for the inverse view-projection the sky and
    /// later passes turn screen positions back into world directions with.
    float4x4 inverse() const;

    /// Right-handed perspective projection mapping depth to Metal's 0...1 range.
    static float4x4 perspective(float fovyRadians, float aspect, float nearZ, float farZ) {
        float ys = 1 / std::tan(fovyRadians * 0.5f);
        float xs = ys / aspect;
        float zs = farZ / (nearZ - farZ);
        return {{xs, 0, 0, 0}, {0, ys, 0, 0}, {0, 0, zs, -1}, {0, 0, zs * nearZ, 0}};
    }

    static float4x4 translation(float3 t) {
        float4x4 m;
        m.columns[3] = {t.x, t.y, t.z, 1};
        return m;
    }

    /// Rotation around `axis`, built from a quaternion the way simd's float4x4(simd_quatf) is,
    /// so the C++ camera matches the Swift one to the last bit as far as possible.
    static float4x4 rotation(float angle, float3 axis) {
        float3 a = normalize(axis);
        float s = std::sin(angle * 0.5f);
        float x = a.x * s, y = a.y * s, z = a.z * s, w = std::cos(angle * 0.5f);
        return {{1 - 2 * (y * y + z * z), 2 * (x * y + z * w), 2 * (x * z - y * w), 0},
                {2 * (x * y - z * w), 1 - 2 * (x * x + z * z), 2 * (y * z + x * w), 0},
                {2 * (x * z + y * w), 2 * (y * z - x * w), 1 - 2 * (x * x + y * y), 0},
                {0, 0, 0, 1}};
    }

    static float4x4 scale(float s) { return {{s, 0, 0, 0}, {0, s, 0, 0}, {0, 0, s, 0}, {0, 0, 0, 1}}; }

    /// Right-handed view matrix looking from `eye` towards `target`.
    static float4x4 lookAt(float3 eye, float3 target, float3 up) {
        float3 f = normalize(target - eye);
        float3 s = normalize(cross(f, up));
        float3 u = cross(s, f);
        return {{s.x, u.x, -f.x, 0},
                {s.y, u.y, -f.y, 0},
                {s.z, u.z, -f.z, 0},
                {-dot(s, eye), -dot(u, eye), dot(f, eye), 1}};
    }

    /// Orthographic projection of a square of half-size `r`, depth mapped to Metal's 0...1.
    static float4x4 orthographic(float r, float n, float f) {
        return {{1 / r, 0, 0, 0}, {0, 1 / r, 0, 0}, {0, 0, -1 / (f - n), 0}, {0, 0, -n / (f - n), 1}};
    }
};

inline float4 operator*(const float4x4& m, float4 v) {
    return m.columns[0] * v.x + m.columns[1] * v.y + m.columns[2] * v.z + m.columns[3] * v.w;
}

inline float4x4 operator*(const float4x4& a, const float4x4& b) {
    return {a * b.columns[0], a * b.columns[1], a * b.columns[2], a * b.columns[3]};
}

inline float4x4 float4x4::inverse() const {
    // Cofactor expansion, computed in double precision: the inverse view-projection turns depth
    // back into positions for TAA's reprojection, where float rounding in the inverse shows up as
    // faint edge differences after 16 accumulated frames.
    double m[4][4];   // m[c][r] = column c, row r
    for (int c = 0; c < 4; c++)
        for (int r = 0; r < 4; r++) m[c][r] = columns[c][r];
    auto at = [&](int c, int r) { return m[c][r]; };
    double a0 = at(0, 0) * at(1, 1) - at(0, 1) * at(1, 0);
    double a1 = at(0, 0) * at(1, 2) - at(0, 2) * at(1, 0);
    double a2 = at(0, 0) * at(1, 3) - at(0, 3) * at(1, 0);
    double a3 = at(0, 1) * at(1, 2) - at(0, 2) * at(1, 1);
    double a4 = at(0, 1) * at(1, 3) - at(0, 3) * at(1, 1);
    double a5 = at(0, 2) * at(1, 3) - at(0, 3) * at(1, 2);
    double b0 = at(2, 0) * at(3, 1) - at(2, 1) * at(3, 0);
    double b1 = at(2, 0) * at(3, 2) - at(2, 2) * at(3, 0);
    double b2 = at(2, 0) * at(3, 3) - at(2, 3) * at(3, 0);
    double b3 = at(2, 1) * at(3, 2) - at(2, 2) * at(3, 1);
    double b4 = at(2, 1) * at(3, 3) - at(2, 3) * at(3, 1);
    double b5 = at(2, 2) * at(3, 3) - at(2, 3) * at(3, 2);
    double id = 1.0 / (a0 * b5 - a1 * b4 + a2 * b3 + a3 * b2 - a4 * b1 + a5 * b0);
    double inv[16] = {
        ( at(1, 1) * b5 - at(1, 2) * b4 + at(1, 3) * b3) * id,
        (-at(0, 1) * b5 + at(0, 2) * b4 - at(0, 3) * b3) * id,
        ( at(3, 1) * a5 - at(3, 2) * a4 + at(3, 3) * a3) * id,
        (-at(2, 1) * a5 + at(2, 2) * a4 - at(2, 3) * a3) * id,
        (-at(1, 0) * b5 + at(1, 2) * b2 - at(1, 3) * b1) * id,
        ( at(0, 0) * b5 - at(0, 2) * b2 + at(0, 3) * b1) * id,
        (-at(3, 0) * a5 + at(3, 2) * a2 - at(3, 3) * a1) * id,
        ( at(2, 0) * a5 - at(2, 2) * a2 + at(2, 3) * a1) * id,
        ( at(1, 0) * b4 - at(1, 1) * b2 + at(1, 3) * b0) * id,
        (-at(0, 0) * b4 + at(0, 1) * b2 - at(0, 3) * b0) * id,
        ( at(3, 0) * a4 - at(3, 1) * a2 + at(3, 3) * a0) * id,
        (-at(2, 0) * a4 + at(2, 1) * a2 - at(2, 3) * a0) * id,
        (-at(1, 0) * b3 + at(1, 1) * b1 - at(1, 2) * b0) * id,
        ( at(0, 0) * b3 - at(0, 1) * b1 + at(0, 2) * b0) * id,
        (-at(3, 0) * a3 + at(3, 1) * a1 - at(3, 2) * a0) * id,
        ( at(2, 0) * a3 - at(2, 1) * a1 + at(2, 2) * a0) * id,
    };
    float4x4 r;
    for (int c = 0; c < 4; c++)
        r.columns[c] = {float(inv[c * 4]), float(inv[c * 4 + 1]), float(inv[c * 4 + 2]), float(inv[c * 4 + 3])};
    return r;
}

}  // namespace leggara
