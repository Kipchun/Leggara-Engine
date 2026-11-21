// ImGui drawing on the Metal backend: forwards to ImGui's own Metal renderer (built with its
// metal-cpp interface, IMGUI_IMPL_METAL_CPP).

#include <Metal/Metal.hpp>

#include "../GpuImGui.h"
#include "MetalBackend.h"
#include "imgui.h"
#include "imgui_impl_metal.h"

namespace gpu::imgui::metal {

bool init(Device& device, Surface&) { return ImGui_ImplMetal_Init(static_cast<MTL::Device*>(device.native())); }

void shutdown() { ImGui_ImplMetal_Shutdown(); }

void newFrame(const RenderPassDesc& pass) { ImGui_ImplMetal_NewFrame(metalRenderPass(pass)); }

void render(ImDrawData* drawData, CommandBuffer& commandBuffer, RenderEncoder& encoder) {
    ImGui_ImplMetal_RenderDrawData(drawData, static_cast<MTL::CommandBuffer*>(commandBuffer.native()),
                                   static_cast<MTL::RenderCommandEncoder*>(encoder.native()));
}

}  // namespace gpu::imgui::metal
