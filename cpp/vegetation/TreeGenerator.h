#pragma once

// Builds tree and bush meshes from their node graphs (TreeGraph.h), on the CPU, in the vertex
// layout of the mesh trees (`MeshVertex` in Vegetation.slang: position, normal, uv; 8 floats).
//
// Stems (trunk, bush stems, branches) become generalized cylinders along curves; leaves become
// cards cut out of the leaf atlas. Everything is textured from one atlas (TreeAtlas below),
// leaves in its left part (u < 0.65, which is how the shaders tell leaves from bark), bark
// strips in its right part. Colors come from the type (leafColor, barkColor), multiplied in the
// shader, so the atlas holds only shapes and brightness and every type can share it.

#include <cstdint>
#include <vector>

#include "TreeGraph.h"

namespace leggara {

struct TreeMeshData {
    std::vector<float> vertices;     // 8 floats per vertex: position (m), normal, uv
    std::vector<uint32_t> indices;   // triangle list
    float height = 0;          // top of the mesh (m)
    float crownCenter = 0;     // height of the middle of the leaves (m)
    float crownRadius = 1;     // typical distance of the leaves from it (m)
    float boundRadius = 1;     // bounding sphere around (0, height / 2, 0), with room for the sway (m)
    size_t triangles() const { return indices.size() / 3; }
};

/// Level of detail 0 is the full mesh. Level 1 (drawn from the type's lodDistance on) drops
/// the twigs, halves the rings and sides, and keeps a third of the leaf cards at 1.7× the size;
/// level 2 (from 3 × lodDistance) keeps only trunk and limbs and an eighth of the cards at 2.8×.
/// The leaf area stays about the same, so the crowns look as full, but far trees cost a fraction:
/// thousands of distant trees made of small cards were the most expensive thing in the frame.
constexpr int treeLodLevels = 3;
TreeMeshData generateTreeMesh(const TreeGraph& graph, int lod);

namespace TreeAtlas {
constexpr int width = 1024, height = 1024;
constexpr int leafStyles = 6, barkStyles = 4;
/// RGBA8 pixels (sRGB brightness, alpha = cut-out), rows top to bottom.
std::vector<uint8_t> generate();
/// uv rectangle of a leaf style's cell: u0, v0 (top), u1, v1 (bottom).
void leafCell(int style, float& u0, float& v0, float& u1, float& v1);
/// u range of a bark style's strip (v repeats: the strips tile vertically).
void barkStrip(int style, float& u0, float& u1);
}  // namespace TreeAtlas

}  // namespace leggara
