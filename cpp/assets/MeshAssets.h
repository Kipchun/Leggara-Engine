#pragma once

#include <cstdint>
#include <memory>
#include <optional>
#include <vector>

#include "../gpu/Gpu.h"

namespace leggara {

/// Models loaded from glTF files, merged into one vertex and one index buffer. Each file is one
/// entry in `parts`; the renderer draws every part as its own instanced draw over its share of
/// the placed instances.
struct MeshSet {
    struct Part {
        uint32_t indexCount;
        uint32_t indexStart;
        int32_t baseVertex;
        int texture;   // index into `textures`
    };
    /// Must match `MeshVertex` in Vegetation.slang: packed position, packed normal, uv (32 bytes).
    std::unique_ptr<gpu::Buffer> vertices;
    std::unique_ptr<gpu::Buffer> indices;   // uint32
    std::vector<Part> parts;
    /// Color textures (sRGB values, alpha = cut-out), shared between parts that use the same image.
    std::vector<std::unique_ptr<gpu::Texture>> textures;

    /// Indirect draw arguments for each part (index count, instance count 0, first index, base
    /// vertex, base instance): the layout of an indexed draw, 5 words per part.
    std::vector<uint32_t> drawArguments() const;
};

namespace MeshAssets {

/// Trees: "Tree low poly lowpoly" by 00amza (CC-BY-4.0), split into its two trees.
/// The texture is a leaf card (left two thirds) and a bark strip (right third).
std::optional<MeshSet> loadTrees(gpu::Device& device);

/// Grass clumps: "grass" by Georgeous (Sketchfab Standard license), split into one file per clump.
/// The texture is an atlas of 2 × 4 cells, one per clump.
std::optional<MeshSet> loadGrass(gpu::Device& device);

}  // namespace MeshAssets
}  // namespace leggara
