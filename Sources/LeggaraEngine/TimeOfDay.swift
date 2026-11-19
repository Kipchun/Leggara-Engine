import Foundation
import simd

/// The clock, and where the sun and moon are at a given hour.
final class TimeOfDay {
    /// Hour of the day, 0...24.
    var hours: Float = 16
    /// When on, the clock advances by itself.
    var animate = false
    /// Real seconds for a full 24-hour day while animating.
    var dayLengthSeconds: Float = 240
    /// Moon phase, 0...1: 0 new, 0.25 first quarter, 0.5 full, 0.75 last quarter.
    var moonPhase: Float = 0.5
    static let lunarMonthDays: Float = 29.53

    // Summer at mid-northern latitude: noon sun about 60° up, sunrise ~5:00, sunset ~19:00.
    private static let latitude: Float = 45 * .pi / 180
    private static let declination: Float = 15 * .pi / 180
    /// Turns the compass so 4 pm matches the engine's earlier fixed afternoon sun.
    private static let azimuthOffset: Float = 3.4749
    /// Moonlight compared with sunlight (the real ratio is ~1:400,000; this is a game-friendly moon).
    static let moonIntensity: Float = 0.12

    func update(dt: Float) {
        guard animate else { return }
        let days = dt / dayLengthSeconds
        hours = (hours + days * 24).truncatingRemainder(dividingBy: 24)
        moonPhase = (moonPhase + days / TimeOfDay.lunarMonthDays).truncatingRemainder(dividingBy: 1)
    }

    static func describe(_ hours: Float) -> String {
        let h = Int(hours) % 24, m = Int((hours - Float(Int(hours))) * 60)
        return String(format: "%02d:%02d", h, m)
    }

    /// Direction towards a body at the given hour angle and declination (standard spherical astronomy).
    private static func direction(hours: Float, declination dec: Float) -> SIMD3<Float> {
        let H = (hours - 12) / 24 * 2 * .pi   // 0 at noon, positive in the afternoon (sun in the west)
        let east = -cos(dec) * sin(H)
        let up = sin(latitude) * sin(dec) + cos(latitude) * cos(dec) * cos(H)
        let north = cos(latitude) * sin(dec) - sin(latitude) * cos(dec) * cos(H)
        let c = cos(azimuthOffset), s = sin(azimuthOffset)
        return simd_normalize(SIMD3(c * east - s * north, up, s * east + c * north))
    }

    var sunDirection: SIMD3<Float> { TimeOfDay.direction(hours: hours, declination: TimeOfDay.declination) }
    /// The moon trails the sun by phase × 24 hours: with the sun at new moon, opposite it at full.
    /// Its declination swings the other way from the sun's as it goes round.
    var moonDirection: SIMD3<Float> {
        TimeOfDay.direction(hours: hours - moonPhase * 24,
                            declination: TimeOfDay.declination * 0.9 * cos(moonPhase * 2 * .pi))
    }
    /// Fraction of the moon's disk that's lit, 0 (new) ... 1 (full).
    var moonIllumination: Float { (1 - cos(moonPhase * 2 * .pi)) / 2 }
    /// Moonlight relative to a full moon. Falls faster than the lit fraction: a half moon gives
    /// only about a tenth of full moonlight, because of the shadows on its rough surface.
    var moonBrightness: Float { pow(moonIllumination, 3) }

    static func describePhase(_ p: Float) -> String {
        switch p {
        case ..<0.03, 0.97...: return "New moon"
        case ..<0.22: return "Waxing crescent"
        case ..<0.28: return "First quarter"
        case ..<0.47: return "Waxing gibbous"
        case ..<0.53: return "Full moon"
        case ..<0.72: return "Waning gibbous"
        case ..<0.78: return "Last quarter"
        default: return "Waning crescent"
        }
    }

    /// 0 in daylight, 1 once the sun is well below the horizon.
    var nightAmount: Float {
        let y = sunDirection.y
        return min(max((0.02 - y) / 0.14, 0), 1)
    }
    /// How much the sky has darkened for stars to show (0 by day, 1 at full night).
    var starVisibility: Float {
        let y = sunDirection.y
        return min(max((-0.05 - y) / 0.15, 0), 1)
    }
}
