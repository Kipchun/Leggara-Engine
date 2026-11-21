// Sends the ImGui calls to the glue of the backend the UI was initialized with.

#include "GpuImGui.h"

namespace gpu::imgui {

#define LEGGARA_IMGUI_BACKEND_DECLS                                                      \
    bool init(Device& device, Surface& surface);                                           \
    void shutdown();                                                                       \
    void newFrame(const RenderPassDesc& pass);                                             \
    void render(ImDrawData* drawData, CommandBuffer& commandBuffer, RenderEncoder& encoder);
#if defined(__APPLE__)
namespace metal { LEGGARA_IMGUI_BACKEND_DECLS }
#endif
#if defined(LEGGARA_VULKAN)
namespace vulkan { LEGGARA_IMGUI_BACKEND_DECLS }
#endif

namespace {
Backend active = Backend::Metal;
}

#if defined(__APPLE__) && defined(LEGGARA_VULKAN)
#define LEGGARA_DISPATCH(call) (active == Backend::Metal ? metal::call : vulkan::call)
#elif defined(__APPLE__)
#define LEGGARA_DISPATCH(call) (metal::call)
#else
#define LEGGARA_DISPATCH(call) (vulkan::call)
#endif

bool init(Device& device, Surface& surface) {
    active = device.backend();
    return LEGGARA_DISPATCH(init(device, surface));
}
void shutdown() { LEGGARA_DISPATCH(shutdown()); }
void newFrame(const RenderPassDesc& pass) { LEGGARA_DISPATCH(newFrame(pass)); }
void render(ImDrawData* drawData, CommandBuffer& commandBuffer, RenderEncoder& encoder) {
    LEGGARA_DISPATCH(render(drawData, commandBuffer, encoder));
}

}  // namespace gpu::imgui
