import simd

extension float4x4 {
    /// Right-handed perspective projection mapping depth to Metal's 0...1 range.
    static func perspective(fovYRadians fovy: Float, aspect: Float, near: Float, far: Float) -> float4x4 {
        let ys = 1 / tan(fovy * 0.5)
        let xs = ys / aspect
        let zs = far / (near - far)
        return float4x4(columns: (
            [xs, 0, 0, 0],
            [0, ys, 0, 0],
            [0, 0, zs, -1],
            [0, 0, zs * near, 0]
        ))
    }

    static func translation(_ t: SIMD3<Float>) -> float4x4 {
        var m = matrix_identity_float4x4
        m.columns.3 = [t.x, t.y, t.z, 1]
        return m
    }

    static func rotation(radians angle: Float, axis: SIMD3<Float>) -> float4x4 {
        float4x4(simd_quatf(angle: angle, axis: simd_normalize(axis)))
    }
}

extension float4x4 {
    static func scale(_ s: Float) -> float4x4 {
        float4x4(diagonal: [s, s, s, 1])
    }
}

extension float4x4 {
    /// Right-handed view matrix looking from `eye` towards `target`.
    static func lookAt(eye: SIMD3<Float>, target: SIMD3<Float>, up: SIMD3<Float>) -> float4x4 {
        let f = simd_normalize(target - eye)
        let s = simd_normalize(simd_cross(f, up))
        let u = simd_cross(s, f)
        return float4x4(columns: (
            [s.x, u.x, -f.x, 0],
            [s.y, u.y, -f.y, 0],
            [s.z, u.z, -f.z, 0],
            [-simd_dot(s, eye), -simd_dot(u, eye), simd_dot(f, eye), 1]
        ))
    }

    /// Orthographic projection of a square of half-size `radius`, depth mapped to Metal's 0...1.
    static func orthographic(radius r: Float, near n: Float, far f: Float) -> float4x4 {
        float4x4(columns: (
            [1 / r, 0, 0, 0],
            [0, 1 / r, 0, 0],
            [0, 0, -1 / (f - n), 0],
            [0, 0, -n / (f - n), 1]
        ))
    }
}
