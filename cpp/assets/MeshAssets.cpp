#include "MeshAssets.h"

#include <algorithm>
#include <cstdio>
#include <filesystem>
#include <string>

#define CGLTF_IMPLEMENTATION
#include "cgltf.h"

#include "../sim/Math.h"
#include "Assets.h"
#include "stb_image.h"

namespace leggara {

std::vector<uint32_t> MeshSet::drawArguments() const {
    std::vector<uint32_t> args;
    for (const Part& p : parts) {
        args.insert(args.end(), {p.indexCount, 0, p.indexStart, uint32_t(p.baseVertex), 0});
    }
    return args;
}

namespace MeshAssets {

std::unique_ptr<gpu::Texture> uploadTexture(gpu::Device& device, const uint8_t* rgba, uint32_t w, uint32_t h,
                                            const char* label) {
    uint32_t mips = gpu::fullMipCount(std::max(w, h));
    auto texture = device.texture({w, h, gpu::PixelFormat::RGBA8Unorm, gpu::Sampled, gpu::Memory::Private, label,
                                   gpu::TextureType::Tex2D, 1, mips});
    auto staging = device.buffer(size_t(w) * h * 4, gpu::Memory::Shared, rgba);
    gpu::FrameScope scope;
    auto cmd = device.commandBuffer();
    {
        auto blit = cmd->copyEncoder();
        blit->copy(*staging, 0, size_t(w) * 4, *texture, 0, 0);
        blit->generateMipmaps(*texture);
        blit->end();
    }
    cmd->commit();
    cmd->waitUntilCompleted();
    return texture;
}

MeshSet makeMeshSet(gpu::Device& device, const std::vector<const std::vector<float>*>& vertexLists,
                    const std::vector<const std::vector<uint32_t>*>& indexLists) {
    MeshSet set;
    std::vector<float> vertices;
    std::vector<uint32_t> indices;
    for (size_t m = 0; m < vertexLists.size(); m++) {
        // Base vertex 0 with indices into the merged buffer, as in `load` below.
        uint32_t baseVertex = uint32_t(vertices.size() / 8);
        set.parts.push_back({uint32_t(indexLists[m]->size()), uint32_t(indices.size()), 0, 0});
        vertices.insert(vertices.end(), vertexLists[m]->begin(), vertexLists[m]->end());
        for (uint32_t index : *indexLists[m]) indices.push_back(index + baseVertex);
    }
    // Empty parts (a type with every node switched off) still need valid buffers.
    if (vertices.empty()) vertices.assign(8, 0.0f);
    if (indices.empty()) indices.push_back(0);
    set.vertices = device.buffer(vertices.size() * 4, gpu::Memory::Shared, vertices.data());
    set.indices = device.buffer(indices.size() * 4, gpu::Memory::Shared, indices.data());
    return set;
}

namespace {

struct Mesh {
    std::vector<float> vertices;   // position (3), normal (3), uv (2)
    std::vector<uint32_t> indices;
    std::string texture;           // path of the base color image
};

/// A node's own transform. Only an explicit `matrix` counts, as in the Swift reader (the models
/// store their transforms that way); translation/rotation/scale would be ignored there too.
float4x4 localMatrix(const cgltf_node& node) {
    if (!node.has_matrix) return float4x4::identity();
    const float* f = node.matrix;
    return {{f[0], f[1], f[2], f[3]}, {f[4], f[5], f[6], f[7]}, {f[8], f[9], f[10], f[11]}, {f[12], f[13], f[14], f[15]}};
}

/// The first node holding a mesh (depth first from the scene's roots), with its accumulated transform.
bool findMesh(const cgltf_node& node, const float4x4& parent, const cgltf_node*& found, float4x4& world) {
    float4x4 m = parent * localMatrix(node);
    if (node.mesh) {
        found = &node;
        world = m;
        return true;
    }
    for (cgltf_size i = 0; i < node.children_count; i++)
        if (findMesh(*node.children[i], m, found, world)) return true;
    return false;
}

const cgltf_accessor* attribute(const cgltf_primitive& prim, cgltf_attribute_type type) {
    for (cgltf_size i = 0; i < prim.attributes_count; i++)
        if (prim.attributes[i].type == type && prim.attributes[i].index == 0) return prim.attributes[i].data;
    return nullptr;
}

/// Inverse transpose of the upper 3×3 (normals stay perpendicular under non-uniform scale).
void normalMatrix(const float4x4& m, float out[3][3]) {
    // a[r][c] = element at row r, column c of the upper 3×3.
    float a[3][3];
    for (int r = 0; r < 3; r++)
        for (int c = 0; c < 3; c++) a[r][c] = m(r, c);
    float det = a[0][0] * (a[1][1] * a[2][2] - a[1][2] * a[2][1]) - a[0][1] * (a[1][0] * a[2][2] - a[1][2] * a[2][0])
              + a[0][2] * (a[1][0] * a[2][1] - a[1][1] * a[2][0]);
    // The inverse transpose is the cofactor matrix divided by the determinant.
    out[0][0] = (a[1][1] * a[2][2] - a[1][2] * a[2][1]) / det;
    out[0][1] = -(a[1][0] * a[2][2] - a[1][2] * a[2][0]) / det;
    out[0][2] = (a[1][0] * a[2][1] - a[1][1] * a[2][0]) / det;
    out[1][0] = -(a[0][1] * a[2][2] - a[0][2] * a[2][1]) / det;
    out[1][1] = (a[0][0] * a[2][2] - a[0][2] * a[2][0]) / det;
    out[1][2] = -(a[0][0] * a[2][1] - a[0][1] * a[2][0]) / det;
    out[2][0] = (a[0][1] * a[1][2] - a[0][2] * a[1][1]) / det;
    out[2][1] = -(a[0][0] * a[1][2] - a[0][2] * a[1][0]) / det;
    out[2][2] = (a[0][0] * a[1][1] - a[0][1] * a[1][0]) / det;
}

/// The first mesh primitive of a glTF file, transformed by its node chain into meters (Y up).
std::optional<Mesh> readGLTF(const std::string& path) {
    cgltf_options options{};
    cgltf_data* data = nullptr;
    if (cgltf_parse_file(&options, path.c_str(), &data) != cgltf_result_success) return std::nullopt;
    struct Free { cgltf_data* d; ~Free() { cgltf_free(d); } } guard{data};
    if (cgltf_load_buffers(&options, data, path.c_str()) != cgltf_result_success) return std::nullopt;

    const cgltf_scene* scene = data->scenes_count ? &data->scenes[0] : nullptr;
    if (!scene) return std::nullopt;
    const cgltf_node* node = nullptr;
    float4x4 world;
    for (cgltf_size i = 0; i < scene->nodes_count && !node; i++) findMesh(*scene->nodes[i], float4x4::identity(), node, world);
    if (!node || node->mesh->primitives_count == 0) return std::nullopt;
    const cgltf_primitive& prim = node->mesh->primitives[0];
    const cgltf_accessor* pos = attribute(prim, cgltf_attribute_type_position);
    const cgltf_accessor* nrm = attribute(prim, cgltf_attribute_type_normal);
    const cgltf_accessor* uv = attribute(prim, cgltf_attribute_type_texcoord);
    if (!pos || !nrm || !uv || !prim.indices) return std::nullopt;

    Mesh mesh;
    float nm[3][3];
    normalMatrix(world, nm);
    cgltf_size count = pos->count;
    mesh.vertices.reserve(count * 8);
    for (cgltf_size i = 0; i < count; i++) {
        float p[3], n[3], t[2];
        cgltf_accessor_read_float(pos, i, p, 3);
        cgltf_accessor_read_float(nrm, i, n, 3);
        cgltf_accessor_read_float(uv, i, t, 2);
        float4 wp = world * float4(p[0], p[1], p[2], 1);
        float3 wn = normalize({nm[0][0] * n[0] + nm[0][1] * n[1] + nm[0][2] * n[2],
                               nm[1][0] * n[0] + nm[1][1] * n[1] + nm[1][2] * n[2],
                               nm[2][0] * n[0] + nm[2][1] * n[1] + nm[2][2] * n[2]});
        mesh.vertices.insert(mesh.vertices.end(), {wp.x, wp.y, wp.z, wn.x, wn.y, wn.z, t[0], t[1]});
    }
    mesh.indices.resize(prim.indices->count);
    for (cgltf_size i = 0; i < prim.indices->count; i++) mesh.indices[i] = uint32_t(cgltf_accessor_read_index(prim.indices, i));

    // Color texture of the primitive's material.
    if (prim.material && prim.material->has_pbr_metallic_roughness) {
        const cgltf_texture* tex = prim.material->pbr_metallic_roughness.base_color_texture.texture;
        if (tex && tex->image && tex->image->uri) {
            std::filesystem::path dir = std::filesystem::path(path).parent_path();
            mesh.texture = std::filesystem::weakly_canonical(dir / tex->image->uri).string();
        }
    }
    return mesh;
}

/// RGBA8 (sRGB values) with mipmaps. Colors under the transparent parts are replaced by the
/// average color of the solid texels in the same cell of the atlas grid, so mipmaps don't blend
/// dark, white or another cell's colors into the cut-out edges.
std::unique_ptr<gpu::Texture> loadTexture(gpu::Device& device, const std::string& path, int columns, int rows) {
    int w = 0, h = 0, n = 0;
    uint8_t* data = stbi_load(path.c_str(), &w, &h, &n, 4);
    if (!data) return nullptr;
    std::vector<uint8_t> px(data, data + size_t(w) * h * 4);
    stbi_image_free(data);

    // The Swift app draws the image into a premultiplied CoreGraphics context and divides the
    // alpha back out, which rounds the color of partly transparent texels. Done the same way here
    // so the cut-out edges come out the same.
    auto cell = [&](size_t i) {
        int x = int(i % size_t(w)), y = int(i / size_t(w));
        return std::min(x * columns / w, columns - 1) + std::min(y * rows / h, rows - 1) * columns;
    };
    int cells = columns * rows;
    std::vector<double> sums(size_t(cells) * 3, 0.0), counts(size_t(cells), 0.0);
    size_t texels = size_t(w) * h;
    for (size_t i = 0; i < texels; i++) {
        int a = px[i * 4 + 3];
        if (a == 0) {
            px[i * 4] = px[i * 4 + 1] = px[i * 4 + 2] = 0;   // premultiplied by zero
            continue;
        }
        for (int c = 0; c < 3; c++) {
            int premultiplied = (px[i * 4 + c] * a + 127) / 255;
            px[i * 4 + c] = uint8_t(std::min(255, premultiplied * 255 / a));
        }
        if (a > 200) {
            int k = cell(i);
            for (int c = 0; c < 3; c++) sums[size_t(k) * 3 + c] += px[i * 4 + c];
            counts[size_t(k)] += 1;
        }
    }
    for (size_t i = 0; i < texels; i++) {
        if (px[i * 4 + 3] >= 128) continue;
        int k = cell(i);
        for (int c = 0; c < 3; c++) {
            double fill = counts[size_t(k)] > 0 ? sums[size_t(k) * 3 + c] / counts[size_t(k)] : (c == 0 ? 60 : c == 1 ? 80 : 40);
            px[i * 4 + c] = uint8_t(fill);
        }
    }

    return uploadTexture(device, px.data(), uint32_t(w), uint32_t(h), "mesh texture");
}

std::optional<MeshSet> load(gpu::Device& device, const std::string& folder, const std::vector<std::string>& files,
                            int columns, int rows, const char* what, const char* fallback) {
    std::string first = findResource(folder + "/" + files[0]);
    if (first.empty()) {
        std::printf("%s not found, using %s\n", what, fallback);
        return std::nullopt;
    }
    std::string dir = std::filesystem::path(first).parent_path().string();
    std::vector<float> vertices;
    std::vector<uint32_t> indices;
    MeshSet set;
    std::vector<std::string> texturePaths;
    for (const std::string& file : files) {
        auto mesh = readGLTF(dir + "/" + file);
        if (!mesh || mesh->texture.empty()) {
            std::printf("Could not read %s, using %s\n", file.c_str(), fallback);
            return std::nullopt;
        }
        auto it = std::find(texturePaths.begin(), texturePaths.end(), mesh->texture);
        if (it == texturePaths.end()) it = texturePaths.insert(texturePaths.end(), mesh->texture);
        // Indices point into the merged vertex buffer directly (base vertex 0). The Swift app
        // draws with a base vertex instead, which Metal's vertex id includes but the shaders'
        // SV_VertexID on Vulkan doesn't (Slang subtracts it, as Direct3D defines it).
        uint32_t baseVertex = uint32_t(vertices.size() / 8);
        set.parts.push_back({uint32_t(mesh->indices.size()), uint32_t(indices.size()), 0, int(it - texturePaths.begin())});
        vertices.insert(vertices.end(), mesh->vertices.begin(), mesh->vertices.end());
        for (uint32_t index : mesh->indices) indices.push_back(index + baseVertex);
    }
    for (const std::string& path : texturePaths) {
        auto texture = loadTexture(device, path, columns, rows);
        if (!texture) {
            std::printf("Could not load the textures of %s, using %s\n", folder.c_str(), fallback);
            return std::nullopt;
        }
        set.textures.push_back(std::move(texture));
    }
    set.vertices = device.buffer(vertices.size() * 4, gpu::Memory::Shared, vertices.data());
    set.indices = device.buffer(indices.size() * 4, gpu::Memory::Shared, indices.data());
    std::printf("%s loaded: %zu models, %zu triangles\n", what, files.size(), indices.size() / 3);
    return set;
}

}  // namespace

std::optional<MeshSet> loadTrees(gpu::Device& device) {
    return load(device, "resources/mesh/trees/tree", {"tree_1.gltf", "tree_2.gltf"}, 3, 1, "Tree meshes",
                "procedural trees");
}

std::optional<MeshSet> loadGrass(gpu::Device& device) {
    // The order is the type index used by `grass_mesh_generate` in Vegetation.slang.
    static const std::vector<std::string> files = {"grass_green_a.gltf", "grass_green_b.gltf", "grass_tall.gltf",
                                                   "grass_dry.gltf",     "grass_seeds.gltf",   "flowers_yellow.gltf",
                                                   "flowers_blue.gltf",  "flowers_orange.gltf", "reeds.gltf"};
    return load(device, "resources/mesh/grass", files, 2, 4, "Grass meshes", "procedural grass blades");
}

}  // namespace MeshAssets
}  // namespace leggara
