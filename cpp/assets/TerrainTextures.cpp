#include "TerrainTextures.h"

#include <array>
#include <cmath>
#include <cstdio>
#include <map>
#include <optional>
#include <string>

#include "../sim/Math.h"
#include "Assets.h"
#include "stb_image.h"

namespace leggara::TerrainTextures {

namespace {

struct Set {
    int layer;
    const char* folder;
    const char* prefix;
};

/// Array layer → folder and file prefix of its texture set.
constexpr std::array<Set, 5> sets{{
    {0, "Grass", "Grass001_1K-JPG"},
    {1, "Cliff", "Rock030_1K-JPG"},
    {2, "DrySand", "Ground097_1K-JPG"},
    {4, "Snow", "Snow010A_1K-JPG"},
    {5, "WetSand", "Ground094C_1K-JPG"},
}};

/// Layers recolored so their average color matches another layer's, times a brightness factor
/// (in linear light). The wet sand photo is a greyer sand than the dry one; matching it to the
/// dry sand, a bit darker, makes the waterline read as the same beach getting wet.
/// (Sets are loaded in order, so the source layer must come earlier in `sets`.)
struct ColorMatch {
    int source;
    float brightness;
};
const std::map<int, ColorMatch> colorMatch{{5, {2, 0.6f}}};

/// Layers recolored to a chosen average color (linear), so the photographed sets fit the rest of
/// the scene. The grass photo is a cold, dark green that read as grey putty next to the yellower
/// grass clumps growing on it (grass_mesh_fragment tints those to this same meadow color), and
/// the rock photo is dark enough (albedo ~0.075) that sunlit cliffs looked black from a distance;
/// weathered rock is nearer 0.12.
const std::map<int, float3> colorTarget{
    {0, {0.085f, 0.12f, 0.042f}},
    {1, {0.125f, 0.118f, 0.102f}},
};

float toLinear(uint8_t v) {
    float c = float(v) / 255;
    return c <= 0.04045f ? c / 12.92f : std::pow((c + 0.055f) / 1.055f, 2.4f);
}

uint8_t toSRGB(float c) {
    c = clampf(c, 0, 1);
    float s = c <= 0.0031308f ? c * 12.92f : 1.055f * std::pow(c, 1 / 2.4f) - 0.055f;
    return uint8_t(std::lround(s * 255));
}

const std::array<float, 256>& linearTable() {
    static const std::array<float, 256> table = [] {
        std::array<float, 256> t{};
        for (int i = 0; i < 256; i++) t[i] = toLinear(uint8_t(i));
        return t;
    }();
    return table;
}

float3 averageLinear(const std::vector<uint8_t>& rgba, size_t texels) {
    const auto& lut = linearTable();
    double sum[3] = {0, 0, 0};
    for (size_t i = 0; i < texels; i++)
        for (int c = 0; c < 3; c++) sum[c] += lut[rgba[i * 4 + c]];
    return {float(sum[0] / double(texels)), float(sum[1] / double(texels)), float(sum[2] / double(texels))};
}

/// Multiplies each channel (in linear light) by `scale`, keeping the texture's own detail.
void recolor(std::vector<uint8_t>& rgba, size_t texels, float3 scale) {
    const auto& lut = linearTable();
    const float s[3] = {scale.x, scale.y, scale.z};
    for (size_t i = 0; i < texels; i++)
        for (int c = 0; c < 3; c++) rgba[i * 4 + c] = toSRGB(lut[rgba[i * 4 + c]] * s[c]);
}

/// The file's pixels with `channels` channels (4: RGBA, alpha 255 for JPEGs; 1: grey), if it is
/// `size` × `size`. The files are 1K, the arrays' size; the Swift app would rescale others, this
/// one keeps the procedural layer instead (no resampler yet).
std::optional<std::vector<uint8_t>> image(const std::string& path, int size, int channels) {
    int w = 0, h = 0, n = 0;
    uint8_t* data = stbi_load(path.c_str(), &w, &h, &n, channels);
    if (!data) return std::nullopt;
    std::optional<std::vector<uint8_t>> result;
    if (w == size && h == size) result.emplace(data, data + size_t(w) * h * channels);
    else std::printf("%s is %dx%d, not %dx%d\n", path.c_str(), w, h, size, size);
    stbi_image_free(data);
    return result;
}

}  // namespace

std::vector<Layer> load(int size) {
    std::string dir = findResource("resources/textures/landscape");
    if (dir.empty()) {
        std::printf("Terrain textures not found, using procedural materials\n");
        return {};
    }
    std::vector<Layer> layers;
    std::map<int, float3> means;   // average linear color of each loaded layer
    std::string loaded;
    for (const Set& set : sets) {
        auto file = [&](const char* map) {
            return dir + "/" + set.folder + "/" + set.prefix + "_" + map + ".jpg";
        };
        auto color = image(file("Color"), size, 4);
        auto normal = image(file("NormalDX"), size, 4);
        auto rough = image(file("Roughness"), size, 1);
        auto height = image(file("Displacement"), size, 1);
        if (!color || !normal || !rough || !height) {
            std::printf("Terrain texture set %s incomplete, keeping the procedural one\n", set.folder);
            continue;
        }
        auto ao = image(file("AmbientOcclusion"), size, 1);   // optional
        size_t texels = size_t(size) * size;
        float3 mean = averageLinear(*color, texels);
        means[set.layer] = mean;
        if (auto match = colorMatch.find(set.layer); match != colorMatch.end()) {
            if (auto target = means.find(match->second.source); target != means.end()) {
                float3 t = target->second * match->second.brightness;
                float3 scale{t.x / std::max(mean.x, 1e-4f), t.y / std::max(mean.y, 1e-4f), t.z / std::max(mean.z, 1e-4f)};
                recolor(*color, texels, scale);
            }
        }
        if (auto target = colorTarget.find(set.layer); target != colorTarget.end()) {
            float3 t = target->second;
            recolor(*color, texels, {t.x / std::max(mean.x, 1e-4f), t.y / std::max(mean.y, 1e-4f), t.z / std::max(mean.z, 1e-4f)});
            means[set.layer] = t;
        }
        Layer layer{set.layer, std::vector<uint8_t>(texels * 4, 255), std::vector<uint8_t>(texels * 4, 0)};
        for (size_t i = 0; i < texels; i++) {
            layer.albedo[i * 4 + 0] = (*color)[i * 4 + 0];
            layer.albedo[i * 4 + 1] = (*color)[i * 4 + 1];
            layer.albedo[i * 4 + 2] = (*color)[i * 4 + 2];
            layer.albedo[i * 4 + 3] = ao ? (*ao)[i] : 255;
            layer.surface[i * 4 + 0] = (*normal)[i * 4 + 0];
            layer.surface[i * 4 + 1] = (*normal)[i * 4 + 1];
            layer.surface[i * 4 + 2] = (*rough)[i];
            layer.surface[i * 4 + 3] = (*height)[i];
        }
        layers.push_back(std::move(layer));
        loaded += (loaded.empty() ? "" : ", ") + std::string(set.folder);
    }
    std::printf("Terrain textures loaded: %s\n", loaded.c_str());
    return layers;
}

}  // namespace leggara::TerrainTextures
