#pragma once

// Backend-internal pieces shared by the files in gpu/vulkan. Nothing outside gpu/vulkan includes this.

#include <vulkan/vulkan.h>

#include "../Gpu.h"

namespace gpu::vk {

/// What the ImGui glue needs from the device.
struct NativeDevice {
    VkInstance instance;
    VkPhysicalDevice physicalDevice;
    VkDevice device;
    uint32_t queueFamily;
    VkQueue queue;
    uint32_t apiVersion;
};

NativeDevice nativeDevice(Device& device);
VkFormat format(PixelFormat format);

}  // namespace gpu::vk
