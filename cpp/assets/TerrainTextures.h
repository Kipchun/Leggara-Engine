#pragma once

#include <cstdint>
#include <vector>

namespace leggara {

/// Photographed terrain materials from `resources/textures/landscape`, for the same texture
/// arrays the procedural generator fills (see Materials.slang for the layout):
///   albedo  rgb = color (sRGB), a = ambient occlusion
///   surface xy  = normal (DirectX convention: green points down the image, which matches the
///                 shader's texture axes), z = roughness, w = height (displacement)
/// Layers without a texture here (dirt) keep their procedural version, and if the folder is
/// missing the whole terrain falls back to procedural materials.
namespace TerrainTextures {

struct Layer {
    int layer;                      // array layer it replaces
    std::vector<uint8_t> albedo;    // RGBA8, size × size
    std::vector<uint8_t> surface;   // RGBA8, size × size
};

/// Every texture set found, in layer order, ready to copy into mip level 0 of the arrays.
std::vector<Layer> load(int size);

}  // namespace TerrainTextures
}  // namespace leggara
