import simd

/// A camera that orbits around a target point.
final class OrbitCamera {
    // Starting view: looking at the middle of the terrain from above one corner.
    private let defaultTarget: SIMD3<Float> = [0, 30, 0]
    private let defaultDistance: Float = 1400
    private let defaultYaw: Float = 0.6
    private let defaultPitch: Float = 0.6

    var target: SIMD3<Float>
    var distance: Float
    var yaw: Float      // radians, around world Y
    var pitch: Float    // radians, up/down tilt

    let minDistance: Float = 5
    let maxDistance: Float = 4000
    private let maxPitch: Float = .pi / 2 - 0.01

    init() {
        target = defaultTarget; distance = defaultDistance; yaw = defaultYaw; pitch = defaultPitch
    }

    private var rotation: float4x4 {
        float4x4.rotation(radians: pitch, axis: [1, 0, 0])
            * float4x4.rotation(radians: yaw, axis: [0, 1, 0])
    }

    var viewMatrix: float4x4 {
        float4x4.translation([0, 0, -distance]) * rotation * float4x4.translation(-target)
    }

    /// Camera position in world space.
    var position: SIMD3<Float> {
        let back = rotation.transpose.columns.2   // camera's +Z axis in world space
        return target + SIMD3(back.x, back.y, back.z) * distance
    }

    /// Rotate around the target. Deltas are in screen points.
    func orbit(dx: Float, dy: Float) {
        yaw += dx * 0.01
        pitch = min(max(pitch + dy * 0.01, -maxPitch), maxPitch)
    }

    /// Slide the target in the camera's view plane. Deltas are in screen points.
    func pan(dx: Float, dy: Float) {
        let inv = rotation.transpose  // inverse of a pure rotation
        let right = SIMD3(inv.columns.0.x, inv.columns.0.y, inv.columns.0.z)
        let up = SIMD3(inv.columns.1.x, inv.columns.1.y, inv.columns.1.z)
        let scale = distance * 0.0015
        target += (-right * dx + up * dy) * scale
    }

    /// Multiply the distance by `factor` (< 1 moves closer).
    func zoom(by factor: Float) {
        distance = min(max(distance * factor, minDistance), maxDistance)
    }

    func reset() {
        target = defaultTarget; distance = defaultDistance; yaw = defaultYaw; pitch = defaultPitch
    }
}
