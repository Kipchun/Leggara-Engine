#include "Gpu.h"

namespace gpu {

uint32_t bytesPerPixel(PixelFormat format) {
    switch (format) {
        case PixelFormat::BGRA8Unorm:
        case PixelFormat::RGBA8Unorm:
        case PixelFormat::RG11B10Float:
        case PixelFormat::R32Float:
        case PixelFormat::RG16Float:
        case PixelFormat::Depth32Float: return 4;
        case PixelFormat::RGBA16Float:
        case PixelFormat::RG32Float: return 8;
        case PixelFormat::R16Float: return 2;
        case PixelFormat::Invalid: return 0;
    }
    return 0;
}

}  // namespace gpu
