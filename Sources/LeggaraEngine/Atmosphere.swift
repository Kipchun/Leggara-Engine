import simd

/// CPU copy of the atmosphere model in Sky.metal, for the few values the CPU needs:
/// the color and strength of sunlight after it has passed through the air.
enum Atmosphere {
    /// Sunlight at the top of the atmosphere, in the renderer's light units.
    static let sunIntensity: Float = 10

    private static let groundRadius: Float = 6360        // km
    private static let atmosphereRadius: Float = 6460
    private static let rayleigh = SIMD3<Float>(5.802, 13.558, 33.1) * 1e-3   // per km
    private static let mieExtinction: Float = 8.396e-3
    private static let ozone = SIMD3<Float>(0.650, 1.881, 0.085) * 1e-3

    /// Fraction of sunlight (per RGB channel) that reaches a point `heightKm` above the ground
    /// from direction `d`. Low sun goes through more air, so it comes out warmer and dimmer.
    static func transmittance(toward d: SIMD3<Float>, heightKm: Float = 0.1) -> SIMD3<Float> {
        let pos = SIMD3<Float>(0, groundRadius + heightKm, 0)
        let b = simd_dot(pos, d)
        let groundC = simd_dot(pos, pos) - groundRadius * groundRadius
        if b < 0 && b * b - groundC > 0 { return .zero }   // the planet blocks the sun
        let c = simd_dot(pos, pos) - atmosphereRadius * atmosphereRadius
        let tTop = -b + (b * b - c).squareRoot()

        let steps = 64
        let dt = tTop / Float(steps)
        var opticalDepth = SIMD3<Float>.zero
        for i in 0..<steps {
            let p = pos + d * ((Float(i) + 0.5) * dt)
            let h = simd_length(p) - groundRadius
            let mie = mieExtinction * exp(-h / 1.2)
            opticalDepth += (rayleigh * exp(-h / 8) + SIMD3(repeating: mie) + ozone * max(0, 1 - abs(h - 25) / 15)) * dt
        }
        return SIMD3(exp(-opticalDepth.x), exp(-opticalDepth.y), exp(-opticalDepth.z))
    }

    /// Sunlight reaching the ground (HDR, linear RGB).
    static func sunColor(toward d: SIMD3<Float>) -> SIMD3<Float> {
        transmittance(toward: d) * sunIntensity
    }
}
