#pragma once

#include <string>

namespace leggara {

/// The project folder that holds `relative` (e.g. "resources/mesh/grass/reeds.gltf"): the working
/// directory first, then the project this program was built from. Empty if neither has it.
/// The assets aren't copied next to the program, as the Swift app doesn't bundle them either.
std::string findResource(const std::string& relative);

}  // namespace leggara
