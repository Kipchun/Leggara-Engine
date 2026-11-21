#pragma once

#include <string>
#include <vector>

#include "../gpu/Gpu.h"

namespace leggara {

/// `LeggaraEngine --snapshot out.png [WIDTHxHEIGHT] [--weather 0.5] [--time 18.5] [--moon 0.25]
///  [--camera yaw,pitch,distance,targetY[,targetX,targetZ]] [--animate] [--no-post]`
/// renders offscreen and exits (no window), with the same arguments as the Swift app.
/// Returns the process exit code.
int runSnapshot(gpu::Device& device, const std::vector<std::string>& args);

/// Arguments the window app also understands (so a view can be opened at the same settings).
class Renderer;
void applyViewArguments(Renderer& renderer, const std::vector<std::string>& args);

}  // namespace leggara
