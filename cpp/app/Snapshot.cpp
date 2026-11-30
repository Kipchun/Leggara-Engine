#include "Snapshot.h"

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <sstream>

#include "../gpu/GpuImGui.h"
#include "../renderer/Renderer.h"
#include "TreeEditor.h"
#include "imgui.h"
#include "stb_image_write.h"

namespace leggara {

namespace {

/// The value after `flag`, if the flag is present and followed by something.
const std::string* argument(const std::vector<std::string>& args, const char* flag) {
    auto it = std::find(args.begin(), args.end(), flag);
    if (it == args.end() || it + 1 == args.end()) return nullptr;
    return &*(it + 1);
}

bool hasFlag(const std::vector<std::string>& args, const char* flag) {
    return std::find(args.begin(), args.end(), flag) != args.end();
}

bool parseFloat(const std::string& s, float& out) {
    char* end = nullptr;
    out = std::strtof(s.c_str(), &end);
    return end != s.c_str() && *end == '\0';
}

/// Stands in for a window's swap chain so the ImGui backend can be set up without a window
/// (it only asks for the format and the image count).
class SnapshotSurface : public gpu::Surface {
public:
    uint32_t imageCount() const override { return 2; }
    void resize(uint32_t, uint32_t) override {}
    gpu::PixelFormat format() const override { return gpu::PixelFormat::BGRA8Unorm; }
    std::unique_ptr<gpu::Drawable> nextDrawable() override { return nullptr; }
};

}  // namespace

void applyViewArguments(Renderer& renderer, const std::vector<std::string>& args) {
    float value;
    if (const std::string* t = argument(args, "--time"); t && parseFloat(*t, value)) renderer.timeOfDay.hours = value;
    if (hasFlag(args, "--no-post")) renderer.postEffects = false;
    if (const std::string* m = argument(args, "--moon"); m && parseFloat(*m, value)) renderer.timeOfDay.moonPhase = value;
    // --animate: a 10-second day, so the sun moves every frame (worst case for the shadow re-bake).
    if (hasFlag(args, "--animate")) {
        renderer.timeOfDay.animate = true;
        renderer.timeOfDay.dayLengthSeconds = 10;
    }
    if (const std::string* w = argument(args, "--weather"); w && parseFloat(*w, value)) renderer.weather.intensity = value;
    // --camera yaw,pitch,distance,targetY[,targetX,targetZ]  (radians, radians, meters, meters...)
    if (const std::string* c = argument(args, "--camera")) {
        std::vector<float> v;
        std::stringstream ss(*c);
        std::string part;
        while (std::getline(ss, part, ','))
            if (parseFloat(part, value)) v.push_back(value);
        if (v.size() == 4 || v.size() == 6) {
            renderer.camera.yaw = v[0];
            renderer.camera.pitch = v[1];
            renderer.camera.distance = v[2];
            renderer.camera.target.y = v[3];
        }
        if (v.size() == 6) {
            renderer.camera.target.x = v[4];
            renderer.camera.target.z = v[5];
        }
    }
    // --lineup: one of each tree and bush type in a row through the camera's target (previews).
    if (hasFlag(args, "--lineup")) renderer.plantLineup();
}

int runSnapshot(gpu::Device& device, const std::vector<std::string>& args) {
    auto it = std::find(args.begin(), args.end(), "--snapshot");
    const std::string& path = *(it + 1);
    std::string sizeArg = (it + 2 != args.end() && (it + 2)->rfind("--", 0) != 0) ? *(it + 2) : "1280x800";
    unsigned width = 0, height = 0;
    if (std::sscanf(sizeArg.c_str(), "%ux%u", &width, &height) != 2 || width == 0 || height == 0) {
        std::fprintf(stderr, "Snapshot setup failed: bad size %s\n", sizeArg.c_str());
        return 1;
    }

    gpu::FrameScope setupScope;
    Renderer renderer(device, gpu::PixelFormat::BGRA8Unorm);
    applyViewArguments(renderer, args);
    renderer.adaptExposureInstantly = true;
    // With lightning-level weather, a strike is forced so it shows up in the image.
    if (renderer.weather.lightningRate() > 0) renderer.weather.strike(renderer.now());

    auto color = device.texture({width, height, gpu::PixelFormat::BGRA8Unorm, gpu::RenderTarget, gpu::Memory::Shared,
                                 "snapshot"});

    // Render several frames and report the median, so the timing reflects a warmed-up GPU
    // rather than first-use costs or clock-speed changes.
    std::vector<double> times;
    // `LEGGARA_SNAPSHOT_SPIN=radians` turns the camera a little every frame (to check TAA ghosting).
    const char* spinEnv = std::getenv("LEGGARA_SNAPSHOT_SPIN");
    float spin = spinEnv ? std::strtof(spinEnv, nullptr) : 0;
    const char* fixedEnv = std::getenv("LEGGARA_FIXED_CLOCK");
    if (fixedEnv && std::string(fixedEnv) == "1") renderer.startFixedClock();

    // --editor: draws the tree editor window over the image (to check its layout; the window
    // app can't be screen-captured on the Mac this is developed on). Not timed meaningfully.
    bool editorOverlay = hasFlag(args, "--editor");
    SnapshotSurface uiSurface;
    TreeEditor editor;
    editor.open = true;
    if (editorOverlay) {
        ImGui::CreateContext();
        ImGui::GetIO().IniFilename = nullptr;
        ImGui::StyleColorsDark();
        gpu::imgui::init(device, uiSurface);
    }

    for (int i = 0; i < 16; i++) {
        gpu::FrameScope scope;
        renderer.camera.yaw += spin;
        renderer.advanceFixedClock();
        auto cmd = device.commandBuffer();
        renderer.encodeFrame(*cmd, *color);
        if (editorOverlay) {
            gpu::RenderPassDesc uiPass;
            uiPass.colors[0].texture = color.get();
            uiPass.colors[0].load = gpu::LoadAction::Load;
            uiPass.colors[0].store = gpu::StoreAction::Store;
            gpu::imgui::newFrame(uiPass);
            ImGuiIO& io = ImGui::GetIO();
            io.DisplaySize = ImVec2(float(width), float(height));
            io.DeltaTime = 1.0f / 60.0f;
            ImGui::NewFrame();
            editor.draw(renderer);
            ImGui::Render();
            auto enc = cmd->renderEncoder(uiPass);
            gpu::imgui::render(ImGui::GetDrawData(), *cmd, *enc);
            enc->end();
        }
        cmd->commit();
        cmd->waitUntilCompleted();
        times.push_back(cmd->gpuMilliseconds());
    }
    std::vector<double> sorted = times;
    if (editorOverlay) {
        gpu::imgui::shutdown();
        ImGui::DestroyContext();
    }
    std::sort(sorted.begin(), sorted.end());
    std::printf("GPU frame time: %.2f ms median of %zu (%ux%u)\n", sorted[sorted.size() / 2], sorted.size(), width, height);
    std::printf("Average luminance: %.6f, exposure: %.4f\n", renderer.averageLuminance(), renderer.exposure());

    // BGRA in memory; PNG wants RGBA.
    std::vector<uint8_t> pixels(size_t(width) * height * 4);
    color->read(pixels.data(), width * 4);
    for (size_t i = 0; i < pixels.size(); i += 4) {
        std::swap(pixels[i], pixels[i + 2]);
        pixels[i + 3] = 255;
    }
    if (!stbi_write_png(path.c_str(), int(width), int(height), 4, pixels.data(), int(width * 4))) {
        std::fprintf(stderr, "Snapshot failed: could not write %s\n", path.c_str());
        return 1;
    }
    return 0;
}

}  // namespace leggara
