// Leggara Engine, C++ version: the window app (SDL3 + Dear ImGui) and snapshot mode.

#include <SDL3/SDL.h>
#include <SDL3/SDL_main.h>
#if defined(LEGGARA_VULKAN)
#include <SDL3/SDL_vulkan.h>
#endif

#include <algorithm>
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <stdexcept>
#include <vector>

#include "../gpu/GpuImGui.h"
#include "../renderer/Renderer.h"
#include "Snapshot.h"
#include "TreeEditor.h"
#include "WeatherAudio.h"
#include "imgui.h"
#include "imgui_impl_sdl3.h"

using namespace leggara;

namespace {

/// Mouse and trackpad input → camera movement, as EngineView.swift does it:
///  - Left drag: orbit
///  - Right drag, or Shift + left drag: pan
///  - Scroll or pinch: zoom
///  - Double-click: reset camera
/// Deltas are in window points (SDL reports them that way on Retina displays too), the unit the
/// camera's speeds were tuned in.
void handleCameraInput(const SDL_Event& e, OrbitCamera& camera) {
    switch (e.type) {
        case SDL_EVENT_MOUSE_BUTTON_DOWN:
            if (e.button.button == SDL_BUTTON_LEFT && e.button.clicks == 2) camera.reset();
            break;
        case SDL_EVENT_MOUSE_MOTION: {
            bool shift = (SDL_GetModState() & SDL_KMOD_SHIFT) != 0;
            if (e.motion.state & SDL_BUTTON_LMASK) {
                if (shift) camera.pan(e.motion.xrel, e.motion.yrel);
                else camera.orbit(e.motion.xrel, e.motion.yrel);
            } else if (e.motion.state & SDL_BUTTON_RMASK) {
                camera.pan(e.motion.xrel, e.motion.yrel);
            }
            break;
        }
        case SDL_EVENT_MOUSE_WHEEL:
            // SDL already scales trackpad (pixel) deltas by 0.1 and leaves mouse wheels in lines,
            // so one factor gives the Swift app's speeds for both (pixels × 0.01, lines × 0.1).
            camera.zoom(std::exp(-e.wheel.y * 0.1f));
            break;
        case SDL_EVENT_PINCH_UPDATE:
            // `scale` is 1 + the trackpad's magnification, as in EngineView.magnify.
            if (e.pinch.scale > 0) camera.zoom(1 / e.pinch.scale);
            break;
        default:
            break;
    }
}

/// The overlay panel: weather, time of day and moon phase, as in main.swift.
void drawPanel(Renderer& renderer, WeatherAudio& audio, TreeEditor& treeEditor, double gpuMs) {
    // (The render scale is shown with the GPU time below: dynamic resolution moves it.)
    ImGui::SetNextWindowPos(ImVec2(12, 12), ImGuiCond_FirstUseEver);
    ImGui::SetNextWindowBgAlpha(0.75f);
    ImGui::Begin("Leggara Engine", nullptr, ImGuiWindowFlags_AlwaysAutoResize | ImGuiWindowFlags_NoTitleBar);

    ImGui::TextDisabled("Weather");
    char label[64];
    float weather = renderer.weather.intensity;
    std::snprintf(label, sizeof label, "%.2f  %s", weather, Weather::describe(weather));
    ImGui::SetNextItemWidth(200);
    if (ImGui::SliderFloat("##weather", &weather, 0, 1, label)) {
        renderer.weather.intensity = weather;
        audio.setRain(renderer.weather.rain());
    }

    ImGui::TextDisabled("Time of day");
    ImGui::SetNextItemWidth(200);
    ImGui::SliderFloat("##time", &renderer.timeOfDay.hours, 0, 24, TimeOfDay::describe(renderer.timeOfDay.hours).c_str());
    ImGui::SameLine();
    ImGui::Checkbox("Animate", &renderer.timeOfDay.animate);

    ImGui::TextDisabled("Moon phase");
    ImGui::SetNextItemWidth(200);
    ImGui::SliderFloat("##moon", &renderer.timeOfDay.moonPhase, 0, 1,
                       TimeOfDay::describePhase(renderer.timeOfDay.moonPhase));

    ImGui::Checkbox("Bloom & grading", &renderer.postEffects);
    ImGui::SameLine();
    ImGui::Checkbox("Tree editor", &treeEditor.open);
    ImGui::TextDisabled("Drag: orbit · Right/Shift-drag: pan\nScroll/pinch: zoom · Double-click: reset");
    ImGui::TextDisabled("GPU %.2f ms · scale %.0f%%", gpuMs, renderer.renderScale() * 100);
    ImGui::End();
    treeEditor.draw(renderer);
}

/// Waits until the GPU has finished every frame sent so far (command buffers on one queue
/// complete in order, so an empty one finishing means the frames before it have too).
void waitForGpu(gpu::Device& device) {
    gpu::FrameScope scope;
    auto cmd = device.commandBuffer();
    cmd->commit();
    cmd->waitUntilCompleted();
}

/// Which GPU backend to use. On macOS: Metal, unless `--vulkan` is given or LEGGARA_GPU=vulkan.
/// Elsewhere Vulkan is the only one.
bool wantsVulkan(const std::vector<std::string>& args) {
#if defined(__APPLE__)
    const char* env = std::getenv("LEGGARA_GPU");
    return std::find(args.begin(), args.end(), "--vulkan") != args.end() || (env && std::string(env) == "vulkan");
#else
    (void)args;
    return true;
#endif
}

/// Where the shaders come from: the Metal or SPIR-V the build generates from Shaders/*.slang
/// (build/shaders/metal, build/shaders/spirv). LEGGARA_SHADER_DIR overrides it.
std::string shaderDirectory(gpu::Backend backend) {
    if (const char* dir = std::getenv("LEGGARA_SHADER_DIR")) return dir;
    return backend == gpu::Backend::Vulkan ? LEGGARA_SPIRV_DIR : LEGGARA_METAL_SHADER_DIR;
}

std::unique_ptr<gpu::Device> makeDevice(bool vulkan, const std::vector<std::string>& instanceExtensions) {
    std::unique_ptr<gpu::Device> device;
    if (vulkan) {
#if defined(LEGGARA_VULKAN)
        device = gpu::createVulkanDevice(instanceExtensions);
#else
        throw std::runtime_error("This build has no Vulkan backend (configure with a Vulkan SDK)");
#endif
    } else {
#if defined(__APPLE__)
        device = gpu::createMetalDevice();
        if (!device) throw std::runtime_error("Metal is not supported on this machine");
#endif
    }
    device->setShaderDirectory(shaderDirectory(device->backend()));
    std::printf("GPU: %s\n", device->name().c_str());
    return device;
}

int runWindow(const std::vector<std::string>& args) {
    bool vulkan = wantsVulkan(args);
    if (!SDL_Init(SDL_INIT_VIDEO)) {
        std::fprintf(stderr, "SDL_Init failed: %s\n", SDL_GetError());
        return 1;
    }
    std::vector<std::string> instanceExtensions;
#if defined(LEGGARA_VULKAN)
    if (vulkan) {
        // The same Vulkan loader the program links against (on macOS, the SDK's in .tools).
#if defined(__APPLE__)
        const char* loader = LEGGARA_VULKAN_LOADER;
#else
        const char* loader = nullptr;
#endif
        gpu::configureVulkanLoader();
        if (!SDL_Vulkan_LoadLibrary(loader)) {
            std::fprintf(stderr, "SDL_Vulkan_LoadLibrary failed: %s\n", SDL_GetError());
            return 1;
        }
        Uint32 count = 0;
        const char* const* names = SDL_Vulkan_GetInstanceExtensions(&count);
        for (Uint32 i = 0; i < count; i++) instanceExtensions.emplace_back(names[i]);
    }
#endif
    SDL_WindowFlags api = vulkan ? SDL_WINDOW_VULKAN : SDL_WINDOW_METAL;
    SDL_Window* window = SDL_CreateWindow("Leggara Engine", 1100, 700,
                                          api | SDL_WINDOW_RESIZABLE | SDL_WINDOW_HIGH_PIXEL_DENSITY);
    if (!window) {
        std::fprintf(stderr, "SDL_CreateWindow failed: %s\n", SDL_GetError());
        return 1;
    }
    std::unique_ptr<gpu::Device> device = makeDevice(vulkan, instanceExtensions);
    SDL_MetalView view = nullptr;
    gpu::SurfaceSource source;
    if (vulkan) {
#if defined(LEGGARA_VULKAN)
        source.createVulkanSurface = [window](void* instance) -> uint64_t {
            VkSurfaceKHR surface = 0;
            if (!SDL_Vulkan_CreateSurface(window, static_cast<VkInstance>(instance), nullptr, &surface)) return 0;
            return uint64_t(surface);
        };
#endif
    } else {
#if defined(__APPLE__)
        view = SDL_Metal_CreateView(window);
        source.metalLayer = SDL_Metal_GetLayer(view);
#endif
    }
    auto surface = device->surface(source, gpu::PixelFormat::BGRA8Unorm);
    int w0 = 0, h0 = 0;
    SDL_GetWindowSizeInPixels(window, &w0, &h0);
    surface->resize(uint32_t(std::max(w0, 1)), uint32_t(std::max(h0, 1)));

    int result = 0;
    {
        gpu::FrameScope setupScope;
        Renderer renderer(*device, surface->format());
        applyViewArguments(renderer, args);
        WeatherAudio audio;
        // Thunder follows each strike after the time sound takes to reach the camera.
        renderer.weather.onStrike = [&](float3 position) {
            audio.thunder(distance(position, renderer.camera.position()));
        };
        audio.setRain(renderer.weather.rain());

        IMGUI_CHECKVERSION();
        ImGui::CreateContext();
        ImGui::GetIO().IniFilename = nullptr;   // don't leave imgui.ini files around
        ImGui::StyleColorsDark();
        if (vulkan) ImGui_ImplSDL3_InitForVulkan(window);
#if defined(__APPLE__)
        else ImGui_ImplSDL3_InitForMetal(window);
#endif
        gpu::imgui::init(*device, *surface);

        TreeEditor treeEditor;
        std::atomic<double> gpuMs{0};
        bool running = true;
        while (running) {
            gpu::FrameScope scope;
            SDL_Event e;
            while (SDL_PollEvent(&e)) {
                ImGui_ImplSDL3_ProcessEvent(&e);
                if (e.type == SDL_EVENT_QUIT || e.type == SDL_EVENT_WINDOW_CLOSE_REQUESTED) running = false;
                bool forUi = ImGui::GetIO().WantCaptureMouse;
                if (!forUi) handleCameraInput(e, renderer.camera);
            }

            int w = 0, h = 0;
            SDL_GetWindowSizeInPixels(window, &w, &h);
            if (w <= 0 || h <= 0) {
                SDL_Delay(16);
                continue;
            }
            surface->resize(uint32_t(w), uint32_t(h));
            auto drawable = surface->nextDrawable();
            if (!drawable) continue;

            // Tree editor changes replace buffers the frames in flight still read: wait for them.
            if (treeEditor.hasPendingChanges(renderer.now())) {
                waitForGpu(*device);
                treeEditor.apply(renderer, renderer.now());
            }

            auto cmd = device->commandBuffer();
            renderer.adjustRenderScale();   // dynamic resolution
            renderer.encodeFrame(*cmd, drawable->texture());

            // The overlay, drawn on top of the tone-mapped image.
            gpu::RenderPassDesc uiPass;
            uiPass.colors[0].texture = &drawable->texture();
            uiPass.colors[0].load = gpu::LoadAction::Load;
            uiPass.colors[0].store = gpu::StoreAction::Store;
            gpu::imgui::newFrame(uiPass);
            ImGui_ImplSDL3_NewFrame();
            ImGui::NewFrame();
            drawPanel(renderer, audio, treeEditor, gpuMs.load());
            ImGui::Render();
            {
                auto enc = cmd->renderEncoder(uiPass);
                gpu::imgui::render(ImGui::GetDrawData(), *cmd, *enc);
                enc->end();
            }

            cmd->onCompleted([&gpuMs, &renderer](double ms) {
                gpuMs.store(ms);
                renderer.reportGPUTime(ms);
            });
            cmd->present(*drawable);
            cmd->commit();
        }
        // Let the last frames finish before their resources go away.
        waitForGpu(*device);
        gpu::imgui::shutdown();
        ImGui_ImplSDL3_Shutdown();
        ImGui::DestroyContext();
    }
    surface.reset();
    if (view) SDL_Metal_DestroyView(view);
    SDL_DestroyWindow(window);
#if defined(LEGGARA_VULKAN)
    if (vulkan) {
        device.reset();
        SDL_Vulkan_UnloadLibrary();
    }
#endif
    SDL_Quit();
    return result;
}

}  // namespace

int main(int argc, char** argv) {
    std::setvbuf(stdout, nullptr, _IONBF, 0);   // print immediately, even when output goes to a pipe or file
    std::vector<std::string> args(argv, argv + argc);
    try {
        auto snapshot = std::find(args.begin(), args.end(), "--snapshot");
        if (snapshot != args.end() && snapshot + 1 != args.end()) {
            auto device = makeDevice(wantsVulkan(args), {});
            int result = runSnapshot(*device, args);
#if defined(LEGGARA_VULKAN)
            if (device->backend() == gpu::Backend::Vulkan)
                std::printf("Vulkan validation messages: %d\n", gpu::vulkanValidationMessages());
#endif
            return result;
        }
        return runWindow(args);
    } catch (const std::exception& e) {
        std::fprintf(stderr, "%s\n", e.what());
        return 1;
    }
}
