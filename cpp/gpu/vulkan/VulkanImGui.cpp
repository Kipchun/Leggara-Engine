// ImGui drawing on the Vulkan backend: forwards to ImGui's own Vulkan renderer (dynamic rendering).

#include "../GpuImGui.h"
#include "VulkanBackend.h"
#include "imgui.h"
#include "imgui_impl_vulkan.h"

namespace gpu::imgui::vulkan {

namespace {
VkFormat colorFormat = VK_FORMAT_UNDEFINED;
}

bool init(Device& device, Surface& surface) {
    gpu::vk::NativeDevice n = gpu::vk::nativeDevice(device);
    colorFormat = gpu::vk::format(surface.format());
    ImGui_ImplVulkan_InitInfo info{};
    info.ApiVersion = n.apiVersion;
    info.Instance = n.instance;
    info.PhysicalDevice = n.physicalDevice;
    info.Device = n.device;
    info.QueueFamily = n.queueFamily;
    info.Queue = n.queue;
    info.DescriptorPoolSize = 16;   // ImGui creates its own small pool (font atlas and a few more)
    info.MinImageCount = 2;
    info.ImageCount = surface.imageCount();
    info.UseDynamicRendering = true;
    info.PipelineInfoMain.PipelineRenderingCreateInfo = {};
    info.PipelineInfoMain.PipelineRenderingCreateInfo.sType = VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO;
    info.PipelineInfoMain.PipelineRenderingCreateInfo.colorAttachmentCount = 1;
    info.PipelineInfoMain.PipelineRenderingCreateInfo.pColorAttachmentFormats = &colorFormat;
    return ImGui_ImplVulkan_Init(&info);
}

void shutdown() { ImGui_ImplVulkan_Shutdown(); }

void newFrame(const RenderPassDesc&) { ImGui_ImplVulkan_NewFrame(); }

void render(ImDrawData* drawData, CommandBuffer&, RenderEncoder& encoder) {
    // Recorded into the pass; the render encoder replays it inside the rendering scope.
    encoder.nativeCommands([drawData](void* cmd) { ImGui_ImplVulkan_RenderDrawData(drawData, static_cast<VkCommandBuffer>(cmd)); });
}

}  // namespace gpu::imgui::vulkan
