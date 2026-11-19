import AVFoundation

/// Synthesized rain hiss and thunder. No sound files: everything is filtered noise.
final class WeatherAudio {
    private struct Thunder {
        var startSample: Int64
        var gain: Float
        var crack: Float   // sharp high-frequency crack at the start (close strikes)
    }

    /// State shared between the main thread and the audio thread.
    private final class Shared {
        let lock = NSLock()
        var rain: Float = 0
        var pending: [Thunder] = []
        var sampleTime: Int64 = 0
    }

    private let shared = Shared()
    private let engine = AVAudioEngine()
    private let sampleRate: Double = 44100

    init() {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else { return }
        let shared = self.shared
        let sr = Float(sampleRate)

        // Audio-thread-only state.
        var active: [Thunder] = []
        var time: Int64 = 0
        var seed: UInt32 = 12345
        var rainLevel: Float = 0, rainLow: Float = 0, rainVeryLow: Float = 0
        var brown: Float = 0, rumble: Float = 0

        let source = AVAudioSourceNode(format: format) { _, _, frameCount, bufferList -> OSStatus in
            shared.lock.lock()
            let targetRain = shared.rain
            active.append(contentsOf: shared.pending)
            shared.pending.removeAll(keepingCapacity: true)
            shared.sampleTime = time
            shared.lock.unlock()

            let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
            guard let out = buffers[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }

            for i in 0..<Int(frameCount) {
                seed = seed &* 1664525 &+ 1013904223
                let white = Float(seed) / Float(UInt32.max) * 2 - 1

                // Rain: band-limited white noise (cut the harsh top and the low rumble).
                rainLevel += (targetRain - rainLevel) * 0.0002
                rainLow += 0.45 * (white - rainLow)
                rainVeryLow += 0.02 * (rainLow - rainVeryLow)
                var sample = (rainLow - rainVeryLow) * rainLevel * 0.25

                // Thunder: heavily low-passed brown noise with a slow swell and long decay.
                brown = (brown + 0.02 * white) / 1.02
                rumble += 0.05 * (brown - rumble)
                for k in active.indices {
                    let t = Float(time - active[k].startSample) / sr
                    guard t >= 0 else { continue }
                    let envelope = (1 - exp(-t * 6)) * exp(-t / 2.2)
                    let crack = active[k].crack * exp(-t * 12) * white * 0.5
                    sample += (rumble * 5 * envelope + crack) * active[k].gain
                }

                out[i] = max(-1, min(1, sample))
                time += 1
            }
            active.removeAll { Float(time - $0.startSample) / sr > 10 }
            return noErr
        }

        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 0.8
        do { try engine.start() } catch { print("Audio unavailable: \(error)") }
    }

    func setRain(_ amount: Float) {
        shared.lock.lock(); shared.rain = amount; shared.lock.unlock()
    }

    /// Schedules thunder for a strike `distance` meters away; sound travels at ~343 m/s.
    func thunder(distance: Float) {
        let delay = Double(distance / 343)
        let gain = min(1, 500 / max(distance, 50)) * 0.7
        let crack: Float = distance < 600 ? 1 : 0.3
        shared.lock.lock()
        shared.pending.append(Thunder(startSample: shared.sampleTime + Int64(delay * sampleRate), gain: gain, crack: crack))
        shared.lock.unlock()
    }
}
