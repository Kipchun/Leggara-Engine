#pragma once

// Dear ImGui drawing through the GPU layer. ImGui's renderer backends are per API, so the glue
// lives with each GPU backend (MetalImGui.cpp, VulkanImGui.cpp) and the app only sees these calls,
// which go to the backend of the device passed to `init`.

#include "Gpu.h"

struct ImDrawData;

namespace gpu::imgui {

bool init(Device& device, Surface& surface);
void shutdown();
/// Call before ImGui::NewFrame, with the pass the UI will be drawn in (for its target formats).
void newFrame(const RenderPassDesc& pass);
/// Draws ImGui's output into an open render pass.
void render(ImDrawData* drawData, CommandBuffer& commandBuffer, RenderEncoder& encoder);

}  // namespace gpu::imgui
