// Leggara Engine, C++ version: the window app (SDL3 + Dear ImGui) and snapshot mode.

#include <SDL3/SDL.h>
#include <SDL3/SDL_main.h>

#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

#include "../gpu/GpuImGui.h"
#include "../renderer/Renderer.h"
#include "Snapshot.h"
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
void drawPanel(Renderer& renderer, WeatherAudio& audio, double gpuMs) {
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
    ImGui::TextDisabled("Drag: orbit · Right/Shift-drag: pan\nScroll/pinch: zoom · Double-click: reset");
    ImGui::TextDisabled("GPU %.2f ms · scale %.0f%%", gpuMs, renderer.renderScale() * 100);
    ImGui::End();
}

std::string shaderDirectory() {
    if (const char* dir = std::getenv("LEGGARA_SHADER_DIR")) return dir;
    return LEGGARA_SHADER_DIR;   // set by CMake: the generated .metal files in Sources/LeggaraEngine
}

int runWindow(gpu::Device& device, const std::vector<std::string>& args) {
    if (!SDL_Init(SDL_INIT_VIDEO)) {
        std::fprintf(stderr, "SDL_Init failed: %s\n", SDL_GetError());
        return 1;
    }
    SDL_Window* window = SDL_CreateWindow("Leggara Engine", 1100, 700,
                                          SDL_WINDOW_METAL | SDL_WINDOW_RESIZABLE | SDL_WINDOW_HIGH_PIXEL_DENSITY);
    if (!window) {
        std::fprintf(stderr, "SDL_CreateWindow failed: %s\n", SDL_GetError());
        return 1;
    }
    SDL_MetalView view = SDL_Metal_CreateView(window);
    auto surface = device.surface(SDL_Metal_GetLayer(view), gpu::PixelFormat::BGRA8Unorm);

    int result = 0;
    {
        gpu::FrameScope setupScope;
        Renderer renderer(device, surface->format());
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
        ImGui_ImplSDL3_InitForMetal(window);
        gpu::imgui::init(device);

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

            auto cmd = device.commandBuffer();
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
            drawPanel(renderer, audio, gpuMs.load());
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
        {
            gpu::FrameScope scope;
            auto cmd = device.commandBuffer();
            cmd->commit();
            cmd->waitUntilCompleted();
        }
        gpu::imgui::shutdown();
        ImGui_ImplSDL3_Shutdown();
        ImGui::DestroyContext();
    }
    surface.reset();
    SDL_Metal_DestroyView(view);
    SDL_DestroyWindow(window);
    SDL_Quit();
    return result;
}

}  // namespace

int main(int argc, char** argv) {
    std::setvbuf(stdout, nullptr, _IONBF, 0);   // print immediately, even when output goes to a pipe or file
    std::vector<std::string> args(argv, argv + argc);

    std::unique_ptr<gpu::Device> device = gpu::createMetalDevice();
    if (!device) {
        std::fprintf(stderr, "Metal is not supported on this machine\n");
        return 1;
    }
    device->setShaderDirectory(shaderDirectory());

    try {
        auto snapshot = std::find(args.begin(), args.end(), "--snapshot");
        if (snapshot != args.end() && snapshot + 1 != args.end()) return runSnapshot(*device, args);
        return runWindow(*device, args);
    } catch (const std::exception& e) {
        std::fprintf(stderr, "%s\n", e.what());
        return 1;
    }
}
