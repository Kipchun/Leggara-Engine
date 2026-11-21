#pragma once

namespace leggara {

/// Synthesized rain and thunder (WeatherAudio.swift). Not ported yet: SDL3 audio replaces
/// AVAudioEngine in a later phase. The calls are in place so the app wires it up already.
class WeatherAudio {
public:
    /// Rain loudness, 0...1 (Weather::rain()).
    void setRain(float /*amount*/) {}
    /// A thunder clap from a strike `distance` meters away (it arrives after the sound's travel time).
    void thunder(float /*distance*/) {}
};

}  // namespace leggara
