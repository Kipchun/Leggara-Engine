#pragma once

// Backend-internal helpers shared by the files in gpu/metal. Nothing outside gpu/metal includes this.

#include "../Gpu.h"

namespace MTL { class RenderPassDescriptor; }

namespace gpu {

/// A Metal render pass descriptor with the attachments' textures (autoreleased).
MTL::RenderPassDescriptor* metalRenderPass(const RenderPassDesc& pass);

}  // namespace gpu
