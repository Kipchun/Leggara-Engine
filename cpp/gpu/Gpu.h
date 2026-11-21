#pragma once

// The thin GPU layer the renderer is written against. It is only as wide as the renderer needs
// (see PORT_PLAN.md), and it follows Metal's binding model, because that is what the shaders
// were written for: every resource has a slot number per stage (Slang's registers, see
// CLAUDE.md), set on the encoder before a draw or dispatch. The Vulkan backend (phase 4) maps
// those slots onto descriptor sets and push constants.
//
// No backend types appear here: the Metal backend lives in gpu/metal and the Vulkan one in
// gpu/vulkan, and nothing outside them includes Metal or Vulkan headers.

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

namespace gpu {

enum class Backend { Metal, Vulkan };

enum class PixelFormat {
    Invalid,
    BGRA8Unorm,     // the window and snapshots (the tone mapping shader writes sRGB values itself)
    RGBA8Unorm,
    RGBA16Float,
    RG11B10Float,   // HDR scene targets: HDR range at half the bandwidth of RGBA16Float
    R16Float,
    R32Float,
    RG16Float,
    RG32Float,
    Depth32Float,
};

enum class TextureType { Tex2D, Tex2DArray, Tex3D };

/// How draws connect their vertices.
enum class Primitive { Triangles, TriangleStrip };

/// What a texture is used for (combine with |).
enum TextureUsage : uint32_t {
    Sampled = 1,        // read in shaders
    Storage = 2,        // written by compute shaders
    RenderTarget = 4,   // color or depth attachment
};

enum class Memory {
    Private,   // GPU only
    Shared,    // CPU can read and write it (snapshots, small readback buffers)
};

struct TextureDesc {
    uint32_t width = 1, height = 1;
    PixelFormat format = PixelFormat::RGBA16Float;
    uint32_t usage = Sampled;
    Memory memory = Memory::Private;
    const char* label = nullptr;
    TextureType type = TextureType::Tex2D;
    /// Depth of a 3D texture, or the number of layers of an array.
    uint32_t depth = 1;
    uint32_t mipLevels = 1;
};

/// Number of mip levels down to 1×1 for a square of the given size.
inline uint32_t fullMipCount(uint32_t size) {
    uint32_t levels = 1;
    while (size > 1) { size /= 2; levels++; }
    return levels;
}

class Texture {
public:
    virtual ~Texture() = default;
    uint32_t width() const { return desc_.width; }
    uint32_t height() const { return desc_.height; }
    uint32_t depth() const { return desc_.depth; }
    uint32_t mipLevels() const { return desc_.mipLevels; }
    PixelFormat format() const { return desc_.format; }
    /// Copies the pixels to CPU memory. Only for Memory::Shared textures, after the GPU is done.
    virtual void read(void* destination, size_t bytesPerRow) const = 0;
    /// Uploads pixels (mip level 0 of a 2D texture; Memory::Shared only. For GPU-only textures,
    /// copy from a buffer with a CopyEncoder).
    virtual void write(const void* source, size_t bytesPerRow) = 0;

protected:
    explicit Texture(const TextureDesc& desc) : desc_(desc) {}
    TextureDesc desc_;
};

class Buffer {
public:
    virtual ~Buffer() = default;
    size_t size() const { return size_; }
    /// CPU pointer to the contents (Memory::Shared buffers only, nullptr otherwise).
    virtual void* contents() = 0;

protected:
    explicit Buffer(size_t size) : size_(size) {}
    size_t size_;
};

/// The compiled shaders of one source file (`Shaders/<name>.slang`). On Metal: the generated
/// `.metal` file, compiled from source when it's loaded.
class Library {
public:
    virtual ~Library() = default;
};

class ComputePipeline {
public:
    virtual ~ComputePipeline() = default;
};

class RenderPipeline {
public:
    virtual ~RenderPipeline() = default;
};

enum class BlendFactor { Zero, One, SourceAlpha, OneMinusSourceAlpha };
enum class CompareFunction { Never, Less, LessEqual, Equal, Greater, GreaterEqual, Always };

/// Color blending for one target. Alpha always keeps the destination (source × 0 + destination × 1),
/// as every blended pass in the renderer does.
struct BlendDesc {
    bool enabled = false;
    BlendFactor source = BlendFactor::One;
    BlendFactor destination = BlendFactor::Zero;
};

/// Depth test and write are part of the pipeline (as in Vulkan); the Metal backend keeps a depth
/// state object next to each pipeline and sets both together.
struct RenderPipelineDesc {
    const Library* library = nullptr;
    std::string vertex, fragment;
    static constexpr int maxColorTargets = 2;
    PixelFormat colors[maxColorTargets] = {PixelFormat::Invalid, PixelFormat::Invalid};
    BlendDesc blend[maxColorTargets];
    PixelFormat depth = PixelFormat::Invalid;
    CompareFunction depthCompare = CompareFunction::Always;
    bool depthWrite = false;
    const char* label = nullptr;
};

enum class LoadAction { DontCare, Load, Clear };
enum class StoreAction { DontCare, Store };

struct ColorAttachment {
    Texture* texture = nullptr;
    uint32_t slice = 0;   // array layer
    LoadAction load = LoadAction::DontCare;
    StoreAction store = StoreAction::Store;
    float clear[4] = {0, 0, 0, 1};
};

struct DepthAttachment {
    Texture* texture = nullptr;
    uint32_t slice = 0;   // array layer (shadow cascades)
    LoadAction load = LoadAction::Clear;
    StoreAction store = StoreAction::DontCare;
    float clear = 1;
};

struct RenderPassDesc {
    ColorAttachment colors[RenderPipelineDesc::maxColorTargets];
    DepthAttachment depth;
};

enum class Stage { Vertex, Fragment };

/// Records compute dispatches. The sampler table is already bound.
class ComputeEncoder {
public:
    virtual ~ComputeEncoder() = default;
    virtual void setPipeline(const ComputePipeline& pipeline) = 0;
    virtual void setTexture(uint32_t slot, const Texture* texture) = 0;
    virtual void setBuffer(uint32_t slot, const Buffer* buffer, size_t offset = 0) = 0;
    /// Small uniforms copied into the command stream (Metal setBytes; Vulkan: push constants or
    /// a per-frame ring buffer). Up to 4 KB.
    virtual void setBytes(uint32_t slot, const void* data, size_t size) = 0;
    template <typename T> void setBytes(uint32_t slot, const T& value) { setBytes(slot, &value, sizeof(T)); }
    /// Runs width × height × depth threads in groups of the given size (edges handled by the shader).
    virtual void dispatchThreads(uint32_t width, uint32_t height, uint32_t depth,
                                 uint32_t groupWidth, uint32_t groupHeight, uint32_t groupDepth) = 0;
    virtual void dispatchGroups(uint32_t groupsX, uint32_t groupsY, uint32_t groupsZ,
                                uint32_t groupWidth, uint32_t groupHeight, uint32_t groupDepth) = 0;
    /// Ends recording. Called by the destructor if not called before.
    virtual void end() = 0;
};

/// Records draws into one render pass. The sampler table is already bound in both stages.
class RenderEncoder {
public:
    virtual ~RenderEncoder() = default;
    virtual void setPipeline(const RenderPipeline& pipeline) = 0;
    virtual void setTexture(Stage stage, uint32_t slot, const Texture* texture) = 0;
    virtual void setBuffer(Stage stage, uint32_t slot, const Buffer* buffer, size_t offset = 0) = 0;
    virtual void setBytes(Stage stage, uint32_t slot, const void* data, size_t size) = 0;
    template <typename T> void setBytes(Stage stage, uint32_t slot, const T& value) {
        setBytes(stage, slot, &value, sizeof(T));
    }
    /// Depth bias for the following draws (shadow maps: keeps surfaces from shadowing themselves).
    virtual void setDepthBias(float bias, float slopeScale, float clamp) = 0;
    virtual void draw(uint32_t vertexCount, uint32_t instanceCount = 1, uint32_t firstVertex = 0,
                      Primitive primitive = Primitive::Triangles) = 0;
    /// Indexed triangles with 32-bit indices.
    virtual void drawIndexed(const Buffer& indices, uint32_t indexCount, uint32_t instanceCount = 1) = 0;
    /// A draw whose arguments the GPU wrote: 4 words (vertex count, instance count, first vertex,
    /// base instance) at `offset`.
    virtual void drawIndirect(const Buffer& arguments, size_t offset, Primitive primitive = Primitive::Triangles) = 0;
    /// An indexed draw whose arguments the GPU wrote: 5 words (index count, instance count, first
    /// index, base vertex, base instance) at `offset`. The same layout in Metal and Vulkan.
    virtual void drawIndexedIndirect(const Buffer& indices, const Buffer& arguments, size_t offset) = 0;
    virtual void end() = 0;
    /// The backend's own encoder object (for the ImGui glue inside the backend only).
    virtual void* native() = 0;
    /// Records commands with the backend's own API at this point of the pass (ImGui glue only).
    /// Metal: called with the MTLRenderCommandEncoder; Vulkan: with the VkCommandBuffer, inside
    /// the pass's rendering scope.
    virtual void nativeCommands(std::function<void(void* native)> record) = 0;
};

/// Copies, fills and mipmap generation (Metal: a blit encoder; Vulkan: transfer commands).
class CopyEncoder {
public:
    virtual ~CopyEncoder() = default;
    virtual void fill(Buffer& buffer, size_t offset, size_t size, uint8_t value) = 0;
    virtual void copy(const Buffer& source, size_t sourceOffset, Buffer& destination, size_t destinationOffset,
                      size_t size) = 0;
    /// Copies tightly packed rows from a buffer into one layer and mip level of a texture.
    virtual void copy(const Buffer& source, size_t sourceOffset, size_t bytesPerRow, Texture& destination,
                      uint32_t slice, uint32_t level) = 0;
    /// Fills every mip level below the first from the one above (box filter).
    virtual void generateMipmaps(Texture& texture) = 0;
    virtual void end() = 0;
};

/// A window image to draw into this frame.
class Drawable {
public:
    virtual ~Drawable() = default;
    virtual Texture& texture() = 0;
};

/// Where a window's surface comes from: the CAMetalLayer for Metal; for Vulkan, a function that
/// creates a VkSurfaceKHR for the given VkInstance (SDL does that) and returns it.
struct SurfaceSource {
    void* metalLayer = nullptr;
    std::function<uint64_t(void* vkInstance)> createVulkanSurface;
};

/// The window's swap chain. On Metal: a CAMetalLayer; on Vulkan: a VkSwapchainKHR.
class Surface {
public:
    virtual ~Surface() = default;
    /// Number of images in the swap chain (the ImGui backend wants to know).
    virtual uint32_t imageCount() const = 0;
    virtual void resize(uint32_t width, uint32_t height) = 0;
    virtual PixelFormat format() const = 0;
    /// The next image to draw into (nullptr when none is available, e.g. a minimized window).
    virtual std::unique_ptr<Drawable> nextDrawable() = 0;
};

class CommandBuffer {
public:
    virtual ~CommandBuffer() = default;
    virtual std::unique_ptr<ComputeEncoder> computeEncoder() = 0;
    virtual std::unique_ptr<RenderEncoder> renderEncoder(const RenderPassDesc& pass) = 0;
    virtual std::unique_ptr<CopyEncoder> copyEncoder() = 0;
    virtual void present(Drawable& drawable) = 0;
    /// Called on another thread once the GPU has finished, with the GPU time in milliseconds.
    virtual void onCompleted(std::function<void(double gpuMilliseconds)> handler) = 0;
    virtual void commit() = 0;
    virtual void waitUntilCompleted() = 0;
    /// GPU time from the first to the last command, in milliseconds (after completion).
    virtual double gpuMilliseconds() const = 0;
    virtual void* native() = 0;
};

class Device {
public:
    virtual ~Device() = default;
    virtual Backend backend() const = 0;
    virtual std::string name() const = 0;

    /// Loads `<shader directory>/<name>.metal` and compiles it (Metal), or the SPIR-V of its entry
    /// points and `<name>.layout` (Vulkan). Throws std::runtime_error on failure.
    virtual std::unique_ptr<Library> loadLibrary(const std::string& name) = 0;
    /// Pipelines look entry points up as `name` or `name::name` (Slang puts each in a namespace).
    virtual std::unique_ptr<ComputePipeline> computePipeline(const Library& library, const std::string& entry) = 0;
    virtual std::unique_ptr<RenderPipeline> renderPipeline(const RenderPipelineDesc& desc) = 0;

    virtual std::unique_ptr<Texture> texture(const TextureDesc& desc) = 0;
    virtual std::unique_ptr<Buffer> buffer(size_t size, Memory memory, const void* initial = nullptr) = 0;

    virtual std::unique_ptr<CommandBuffer> commandBuffer() = 0;
    /// The swap chain of a window.
    virtual std::unique_ptr<Surface> surface(const SurfaceSource& source, PixelFormat format) = 0;

    /// Directory the shader sources are loaded from.
    virtual void setShaderDirectory(const std::string& directory) = 0;

    virtual void* native() = 0;
};

#if defined(__APPLE__)
/// The Metal device (macOS). Returns nullptr if there is no GPU.
std::unique_ptr<Device> createMetalDevice();
#endif

/// The Vulkan device (1.3 or newer). `instanceExtensions` are what the window system needs
/// (SDL_Vulkan_GetInstanceExtensions; empty for snapshots). Validation layers are on unless
/// LEGGARA_VALIDATION=0. Throws std::runtime_error if Vulkan can't be set up.
std::unique_ptr<Device> createVulkanDevice(const std::vector<std::string>& instanceExtensions);

/// Validation messages reported so far (errors and warnings), for snapshot mode to print.
int vulkanValidationMessages();

/// Points the Vulkan loader at the SDK's drivers and layers when they aren't installed
/// system-wide (macOS). Call before anything else loads Vulkan (SDL_Vulkan_LoadLibrary);
/// createVulkanDevice calls it too.
void configureVulkanLoader();

/// Frees temporary objects the backend created during a frame (Metal: an autorelease pool).
/// Keep one alive around each frame's work.
class FrameScope {
public:
    FrameScope();
    ~FrameScope();
    FrameScope(const FrameScope&) = delete;
    FrameScope& operator=(const FrameScope&) = delete;

private:
    void* pool_;
};

/// Bytes per pixel of the formats the CPU reads or writes.
uint32_t bytesPerPixel(PixelFormat format);

}  // namespace gpu
