import Foundation
import simd

/// Must match `BoltSegment` in Weather.metal.
struct BoltSegment {
    var a: SIMD4<Float>   // xyz: start, w: width (m)
    var b: SIMD4<Float>   // xyz: end, w: brightness
}

/// Turns one weather intensity (0 = clear, 0.5 = rain, 1 = thunderstorm) into everything the
/// renderer and audio need, and runs the lightning simulation.
final class Weather {
    var intensity: Float = 0.25

    /// Height lightning starts from; set by the renderer to the cloud base.
    var cloudBase: Float = 320
    /// Called when lightning strikes, with the position of the flash.
    var onStrike: ((SIMD3<Float>) -> Void)?

    static func describe(_ w: Float) -> String {
        switch w {
        case ..<0.1: return "Clear"
        case ..<0.35: return "Fair"
        case ..<0.65: return "Rain"
        case ..<0.8: return "Heavy rain"
        default: return "Thunderstorm"
        }
    }

    // MARK: - Derived settings
    // Each is a piecewise-linear curve over intensity: [(intensity, value), ...]

    private func curve(_ keys: [(Float, Float)]) -> Float {
        let w = min(max(intensity, 0), 1)
        for i in 1..<keys.count where w <= keys[i].0 {
            let (x0, y0) = keys[i - 1], (x1, y1) = keys[i]
            return y0 + (y1 - y0) * (w - x0) / (x1 - x0)
        }
        return keys[keys.count - 1].1
    }

    var cloudCoverage: Float   { curve([(0, 0), (0.25, 0.5), (0.5, 0.72), (1, 0.82)]) }
    var cloudBrightness: Float { curve([(0, 1), (0.25, 1), (0.5, 0.55), (1, 0.3)]) }
    var cloudExtinction: Float { curve([(0, 1), (0.25, 1), (0.5, 1.5), (1, 2.2)]) }   // denser, darker clouds
    var cloudTop: Float        { curve([(0, 620), (0.5, 620), (1, 720)]) }            // storm clouds tower up
    var rain: Float            { curve([(0, 0), (0.3, 0), (0.5, 0.6), (1, 1)]) }
    var lightningRate: Float   { curve([(0, 0), (0.75, 0), (1, 0.6)]) }               // strikes per second
    var sunScale: Float        { curve([(0, 1), (0.25, 1), (0.5, 0.6), (1, 0.35)]) }
    var ambientScale: Float    { curve([(0, 1), (0.25, 1), (0.5, 0.85), (1, 0.6)]) }
    var waveEnergy: Float      { curve([(0, 0.6), (0.25, 0.7), (0.5, 1.0), (1, 1.7)]) }
    /// How much the sky itself turns from blue to an overcast grey (0...1).
    var overcast: Float        { curve([(0, 0), (0.25, 0.05), (0.5, 0.85), (1, 1)]) }
    /// Brightness of an overcast sky, as a fraction of the sun's intensity.
    var overcastRadiance: Float { curve([(0, 0.02), (0.5, 0.015), (1, 0.005)]) }
    /// How much of the sun disk shows through the haze of an overcast sky.
    var sunDiskVisibility: Float { 1 - overcast }
    /// Light falling on rain drops (HDR, linear).
    var rainLight: SIMD3<Float> { SIMD3<Float>(0.25, 0.27, 0.30) * ambientScale }
    /// How strongly the low haze scatters sunlight into light shafts (per meter).
    var shaftHaze: Float       { curve([(0, 0.00006), (0.25, 0.00008), (0.5, 0.00012), (1, 0.00012)]) }
    var windStrength: Float    { curve([(0, 0.4), (0.5, 0.8), (1, 1.6)]) }
    var hazeDensity: Float     { curve([(0, 0.0002), (0.25, 0.0002), (0.5, 0.0006), (1, 0.001)]) }

    var skyColor: SIMD3<Float> {
        let clear = SIMD3<Float>(0.55, 0.70, 0.88)
        let grey = SIMD3<Float>(0.45, 0.48, 0.53)
        let storm = SIMD3<Float>(0.20, 0.22, 0.26)
        let toGrey = curve([(0, 0), (0.25, 0), (0.5, 1), (1, 1)])
        let toStorm = curve([(0, 0), (0.5, 0), (1, 1)])
        let base = simd_mix(simd_mix(clear, grey, SIMD3(repeating: toGrey)), storm, SIMD3(repeating: toStorm))
        return base + SIMD3(repeating: min(flash, 1) * 0.3)
    }

    // MARK: - Lightning

    static let maxBoltSegments = 64

    /// Current brightness of the lightning flash (0 when there is none).
    private(set) var flash: Float = 0
    private(set) var flashPosition: SIMD3<Float> = .zero
    private(set) var bolt: [BoltSegment] = []
    var boltVisible: Bool { !bolt.isEmpty && flash > 0.02 }

    private var strikeTime: Double = -100
    private var pulses: [(delay: Double, strength: Float)] = []

    func update(now: Double, dt: Float) {
        if Float.random(in: 0..<1) < lightningRate * dt { strike(now: now) }

        // A strike is a few quick flickers, each fading out fast.
        let t = now - strikeTime
        var f: Float = 0
        for p in pulses where t >= p.delay {
            f += p.strength * exp(-Float(t - p.delay) / 0.06)
        }
        flash = min(f, 1.5)
        if t > 1 { bolt.removeAll() }
    }

    func strike(now: Double) {
        strikeTime = now
        pulses = [(0, 1)] + (0..<Int.random(in: 1...3)).map { _ in
            (Double.random(in: 0.05...0.35), Float.random(in: 0.4...0.9))
        }
        let top = SIMD3<Float>(.random(in: -450...450), cloudBase + 80, .random(in: -450...450))
        flashPosition = top
        bolt = Weather.makeBolt(from: top, groundY: -10)
        onStrike?(top)
    }

    /// A jagged random walk down to the ground, with a few forks.
    /// It ends below the surface; the depth buffer hides the part under the terrain.
    private static func makeBolt(from top: SIMD3<Float>, groundY: Float) -> [BoltSegment] {
        var segments: [BoltSegment] = []
        let steps = 40
        let drop = (top.y - groundY) / Float(28)

        func walk(from start: SIMD3<Float>, steps: Int, drop: Float, width: Float, brightness: Float,
                  drift: SIMD2<Float>, isBranch: Bool) {
            var p = start
            for i in 0..<steps {
                guard segments.count < maxBoltSegments, p.y > groundY else { return }
                var next = p
                next.y = max(p.y - drop * .random(in: 0.6...1.4), groundY)
                next.x += drift.x * drop + .random(in: -9...9)
                next.z += drift.y * drop + .random(in: -9...9)
                segments.append(BoltSegment(a: SIMD4(p, width), b: SIMD4(next, brightness)))
                // Fork occasionally, leaving room in the segment budget for the main channel.
                if !isBranch && i > 2 && segments.count < 40 && Float.random(in: 0..<1) < 0.18 {
                    walk(from: next, steps: .random(in: 4...8), drop: drop * 0.7, width: width * 0.5,
                         brightness: brightness * 0.6,
                         drift: SIMD2(.random(in: -0.8...0.8), .random(in: -0.8...0.8)), isBranch: true)
                }
                p = next
            }
        }
        walk(from: top, steps: steps, drop: drop, width: 2.5, brightness: 1,
             drift: SIMD2(.random(in: -0.2...0.2), .random(in: -0.2...0.2)), isBranch: false)
        return segments
    }
}
