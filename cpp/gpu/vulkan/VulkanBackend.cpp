// The Vulkan backend of the GPU layer (gpu/Gpu.h), for Vulkan 1.3 and newer.
//
// The renderer was written for Metal, which tracks resource hazards by itself. Here every texture
// and buffer remembers how it was last used (layout, pipeline stage, access), and each command
// that uses it first gets the barrier that use needs: in compute and copy encoders right before
// the command (Metal runs those in order), in render passes before the pass begins. A render
// encoder therefore records its commands and replays them in `end()`, once all of its resources
// are known.
//
// Bindings: the renderer binds by Metal slot. Scripts/build_shaders.py --spirv gives every
// resource the binding  stage base (vertex/compute 0, fragment 128) + kind base (buffers 0,
// textures 32, samplers 64) + slot, in one push-descriptor set, and lists them in <Name>.layout.
// Small uniforms (`setBytes`) are copied into a per-frame upload buffer.

#include "VulkanBackend.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <fstream>
#include <map>
#include <mutex>
#include <sstream>
#include <stdexcept>
#include <unordered_map>

#include "VkBootstrap.h"
#include "vk_mem_alloc.h"

namespace gpu {

namespace vk {
namespace {

std::atomic<int> validationMessages{0};

void check(VkResult result, const char* what) {
    if (result != VK_SUCCESS) throw std::runtime_error(std::string(what) + " failed (VkResult " + std::to_string(result) + ")");
}

bool isDepth(PixelFormat f) { return f == PixelFormat::Depth32Float; }

PFN_vkCmdPushDescriptorSetKHR cmdPushDescriptorSet = nullptr;

// ---------------------------------------------------------------------------
// Resource state tracking
// ---------------------------------------------------------------------------

/// How a resource was last used. Reads since the last write are remembered so a later write waits
/// for them; `visible…` says which stages already see the last write, so repeated reads don't add
/// barriers.
struct State {
    VkImageLayout layout = VK_IMAGE_LAYOUT_UNDEFINED;
    VkPipelineStageFlags2 writeStage = 0;
    VkAccessFlags2 writeAccess = 0;
    VkPipelineStageFlags2 readStages = 0;
    VkPipelineStageFlags2 visibleStages = 0;
    VkAccessFlags2 visibleAccess = 0;
};

/// One use of a resource by a command (or by a whole render pass, merged).
struct Use {
    VkPipelineStageFlags2 stage = 0;
    VkAccessFlags2 access = 0;
    VkImageLayout layout = VK_IMAGE_LAYOUT_UNDEFINED;
    bool write = false;
    void merge(const Use& other) {
        stage |= other.stage;
        access |= other.access;
        write = write || other.write;
        // One image bound for writing (storage) and reading in the same command: both in GENERAL.
        if (layout != other.layout) layout = VK_IMAGE_LAYOUT_GENERAL;
    }
};

constexpr VkAccessFlags2 writeAccessMask = VK_ACCESS_2_SHADER_WRITE_BIT | VK_ACCESS_2_SHADER_STORAGE_WRITE_BIT
                                         | VK_ACCESS_2_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT
                                         | VK_ACCESS_2_TRANSFER_WRITE_BIT | VK_ACCESS_2_HOST_WRITE_BIT;

/// Updates `s` for the use `u` and says whether a barrier is needed (with its source scope).
bool transition(State& s, const Use& u, bool isImage, VkPipelineStageFlags2& srcStage, VkAccessFlags2& srcAccess,
                VkImageLayout& oldLayout) {
    oldLayout = s.layout;
    bool layoutChange = isImage && s.layout != u.layout;
    bool needed;
    if (u.write || layoutChange) {
        // A write (or a layout transition, which is one) waits for the last write and the reads since.
        srcStage = s.writeStage | s.readStages;
        srcAccess = s.writeAccess;
        needed = layoutChange || srcStage != 0;
        s.writeStage = u.stage;
        s.writeAccess = u.write ? (u.access & writeAccessMask) : 0;
        s.readStages = u.write ? 0 : u.stage;
        s.visibleStages = u.stage;
        s.visibleAccess = u.access;
    } else if (s.writeStage == 0 || ((u.stage & ~s.visibleStages) == 0 && (u.access & ~s.visibleAccess) == 0)) {
        needed = false;   // nothing written yet, or the write is already visible here
        s.readStages |= u.stage;
    } else {
        srcStage = s.writeStage;
        srcAccess = s.writeAccess;
        needed = true;
        s.visibleStages |= u.stage;
        s.visibleAccess |= u.access;
        s.readStages |= u.stage;
    }
    if (isImage) s.layout = u.layout;
    return needed;
}

// Uses by kind of binding.
const Use sampledRead(VkPipelineStageFlags2 stage) {
    return {stage, VK_ACCESS_2_SHADER_SAMPLED_READ_BIT, VK_IMAGE_LAYOUT_READ_ONLY_OPTIMAL, false};
}
const Use storageImage(VkPipelineStageFlags2 stage) {
    return {stage, VK_ACCESS_2_SHADER_STORAGE_READ_BIT | VK_ACCESS_2_SHADER_STORAGE_WRITE_BIT, VK_IMAGE_LAYOUT_GENERAL, true};
}
const Use bufferRead(VkPipelineStageFlags2 stage) { return {stage, VK_ACCESS_2_SHADER_STORAGE_READ_BIT, {}, false}; }
const Use bufferReadWrite(VkPipelineStageFlags2 stage) {
    return {stage, VK_ACCESS_2_SHADER_STORAGE_READ_BIT | VK_ACCESS_2_SHADER_STORAGE_WRITE_BIT, {}, true};
}

VkPipelineStageFlags2 stageBits(Stage stage) {
    return stage == Stage::Vertex ? VK_PIPELINE_STAGE_2_VERTEX_SHADER_BIT : VK_PIPELINE_STAGE_2_FRAGMENT_SHADER_BIT;
}

// ---------------------------------------------------------------------------
// Device-level pieces shared by the classes below
// ---------------------------------------------------------------------------

class VulkanDevice;

/// A chunk of host-visible memory that `setBytes` data is copied into.
struct UploadChunk {
    VkBuffer buffer = VK_NULL_HANDLE;
    VmaAllocation allocation = nullptr;
    uint8_t* mapped = nullptr;
    size_t size = 0, used = 0;
};

/// Everything one submitted command buffer owns until the GPU is done with it.
struct Frame {
    VkCommandPool pool = VK_NULL_HANDLE;
    VkCommandBuffer cmd = VK_NULL_HANDLE;
    VkFence fence = VK_NULL_HANDLE;
    VkQueryPool queries = VK_NULL_HANDLE;
    std::vector<UploadChunk*> chunks;
    std::vector<std::function<void(double)>> handlers;
    VkSemaphore acquireSemaphore = VK_NULL_HANDLE;   // returned to the device's pool when retired
    uint64_t serial = 0;
    std::shared_ptr<double> gpuMs = std::make_shared<double>(0.0);
};

// ---------------------------------------------------------------------------
// Resources
// ---------------------------------------------------------------------------

class VulkanTexture final : public Texture {
public:
    VulkanTexture(VulkanDevice& device, const TextureDesc& desc);
    /// A swap chain image (not owned).
    VulkanTexture(VulkanDevice& device, const TextureDesc& desc, VkImage image, VkImageView view)
        : Texture(desc), device_(&device), image_(image), view_(view), owned_(false) {}
    ~VulkanTexture() override;

    void read(void* destination, size_t bytesPerRow) const override;
    void write(const void* source, size_t bytesPerRow) override;

    VkImage image() const { return image_; }
    /// All mips and layers (sampling).
    VkImageView view() const { return view_; }
    /// Mip 0 only (storage images must be a single level).
    VkImageView storageView() const { return storageView_ ? storageView_ : view_; }
    /// One layer of an array (render target).
    VkImageView sliceView(uint32_t slice);
    VkImageAspectFlags aspect() const { return isDepth(format()) ? VK_IMAGE_ASPECT_DEPTH_BIT : VK_IMAGE_ASPECT_COLOR_BIT; }
    uint32_t layers() const { return desc_.type == TextureType::Tex2DArray ? desc_.depth : 1; }
    mutable State state;

private:
    VulkanDevice* device_;
    VkImage image_ = VK_NULL_HANDLE;
    VmaAllocation allocation_ = nullptr;
    VkImageView view_ = VK_NULL_HANDLE, storageView_ = VK_NULL_HANDLE;
    std::vector<VkImageView> sliceViews_;
    bool owned_ = true;
};

class VulkanBuffer final : public Buffer {
public:
    VulkanBuffer(VulkanDevice& device, size_t size, Memory memory, const void* initial);
    ~VulkanBuffer() override;
    void* contents() override { return mapped_; }
    VkBuffer buffer() const { return buffer_; }
    State state;

private:
    VulkanDevice* device_;
    VkBuffer buffer_ = VK_NULL_HANDLE;
    VmaAllocation allocation_ = nullptr;
    void* mapped_ = nullptr;
};

const VulkanTexture* vkTexture(const Texture* t) { return static_cast<const VulkanTexture*>(t); }
VulkanTexture* vkTexture(Texture* t) { return static_cast<VulkanTexture*>(t); }
const VulkanBuffer* vkBuffer(const Buffer* b) { return static_cast<const VulkanBuffer*>(b); }

/// Collects the barriers for one point of the command stream.
class Barriers {
public:
    void image(const VulkanTexture& t, const Use& use) {
        VkImageMemoryBarrier2 b{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2};
        if (!transition(t.state, use, true, b.srcStageMask, b.srcAccessMask, b.oldLayout)) return;
        b.dstStageMask = use.stage;
        b.dstAccessMask = use.access;
        b.newLayout = use.layout;
        b.srcQueueFamilyIndex = b.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        b.image = t.image();
        b.subresourceRange = {t.aspect(), 0, VK_REMAINING_MIP_LEVELS, 0, VK_REMAINING_ARRAY_LAYERS};
        images_.push_back(b);
    }
    void buffer(const VulkanBuffer& buf, const Use& use) {
        VkBufferMemoryBarrier2 b{VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER_2};
        VkImageLayout unused;
        if (!transition(const_cast<VulkanBuffer&>(buf).state, use, false, b.srcStageMask, b.srcAccessMask, unused)) return;
        b.dstStageMask = use.stage;
        b.dstAccessMask = use.access;
        b.srcQueueFamilyIndex = b.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        b.buffer = buf.buffer();
        b.offset = 0;
        b.size = VK_WHOLE_SIZE;
        buffers_.push_back(b);
    }
    void flush(VkCommandBuffer cmd) {
        if (images_.empty() && buffers_.empty()) return;
        VkDependencyInfo info{VK_STRUCTURE_TYPE_DEPENDENCY_INFO};
        info.imageMemoryBarrierCount = uint32_t(images_.size());
        info.pImageMemoryBarriers = images_.data();
        info.bufferMemoryBarrierCount = uint32_t(buffers_.size());
        info.pBufferMemoryBarriers = buffers_.data();
        vkCmdPipelineBarrier2(cmd, &info);
        images_.clear();
        buffers_.clear();
    }

private:
    std::vector<VkImageMemoryBarrier2> images_;
    std::vector<VkBufferMemoryBarrier2> buffers_;
};

/// The uses gathered for one command or pass, merged per resource, then turned into barriers.
class UseSet {
public:
    void add(const VulkanTexture* t, const Use& u) { merge(images_, t, u); }
    void add(const VulkanBuffer* b, const Use& u) { merge(buffers_, b, u); }
    /// The layout an image will be in for this command (after merging).
    VkImageLayout layout(const VulkanTexture* t) const {
        for (auto& [res, use] : images_) if (res == t) return use.layout;
        return VK_IMAGE_LAYOUT_READ_ONLY_OPTIMAL;
    }
    void emit(VkCommandBuffer cmd) {
        Barriers b;
        for (auto& [t, use] : images_) b.image(*t, use);
        for (auto& [buf, use] : buffers_) b.buffer(*buf, use);
        b.flush(cmd);
        images_.clear();
        buffers_.clear();
    }

private:
    template <typename T>
    static void merge(std::vector<std::pair<const T*, Use>>& list, const T* r, const Use& u) {
        for (auto& [res, use] : list) {
            if (res == r) {
                use.merge(u);
                return;
            }
        }
        list.emplace_back(r, u);
    }
    std::vector<std::pair<const VulkanTexture*, Use>> images_;
    std::vector<std::pair<const VulkanBuffer*, Use>> buffers_;
};

// ---------------------------------------------------------------------------
// Shaders and pipelines
// ---------------------------------------------------------------------------

enum class DescriptorKind { Uniform, Storage, RWStorage, SampledImage, StorageImage, Sampler };

struct Binding {
    uint32_t binding;
    DescriptorKind kind;
    Stage stage;          // Vertex also stands for compute (both use base 0)
    uint32_t slot;        // the Metal slot
    bool compute = false;
    std::string name;
};

struct EntryInfo {
    std::string stage;    // compute, vertex, fragment
    std::vector<Binding> bindings;
};

class VulkanLibrary final : public Library {
public:
    VulkanLibrary(VkDevice device, std::string directory, std::string name);
    ~VulkanLibrary() override;
    const EntryInfo& entry(const std::string& name) const;
    VkShaderModule module(const std::string& entry) const;
    const std::string& name() const { return name_; }

private:
    VkDevice device_;
    std::string directory_, name_;
    std::map<std::string, EntryInfo> entries_;
    mutable std::map<std::string, VkShaderModule> modules_;
};

/// What a pipeline binds: its bindings and the push-descriptor layout made from them.
struct PipelineLayout {
    std::vector<Binding> bindings;
    VkDescriptorSetLayout setLayout = VK_NULL_HANDLE;
    VkPipelineLayout layout = VK_NULL_HANDLE;
    std::string name;
};

class VulkanComputePipeline final : public ComputePipeline {
public:
    VkDevice device;
    VkPipeline pipeline = VK_NULL_HANDLE;
    PipelineLayout layout;
    ~VulkanComputePipeline() override {
        vkDestroyPipeline(device, pipeline, nullptr);
        vkDestroyPipelineLayout(device, layout.layout, nullptr);
        vkDestroyDescriptorSetLayout(device, layout.setLayout, nullptr);
    }
};

class VulkanRenderPipeline final : public RenderPipeline {
public:
    VkDevice device;
    VkPipeline pipeline = VK_NULL_HANDLE;
    PipelineLayout layout;
    ~VulkanRenderPipeline() override {
        vkDestroyPipeline(device, pipeline, nullptr);
        vkDestroyPipelineLayout(device, layout.layout, nullptr);
        vkDestroyDescriptorSetLayout(device, layout.setLayout, nullptr);
    }
};

// ---------------------------------------------------------------------------
// The device
// ---------------------------------------------------------------------------

class VulkanSurface;

class VulkanDevice final : public Device {
public:
    explicit VulkanDevice(const std::vector<std::string>& instanceExtensions);
    ~VulkanDevice() override;

    Backend backend() const override { return Backend::Vulkan; }
    std::string name() const override { return physical_.properties.deviceName + std::string(" (Vulkan, ") + driverName_ + ")"; }
    void setShaderDirectory(const std::string& directory) override { shaderDirectory_ = directory; }
    std::unique_ptr<Library> loadLibrary(const std::string& name) override {
        return std::make_unique<VulkanLibrary>(device_.device, shaderDirectory_, name);
    }
    std::unique_ptr<ComputePipeline> computePipeline(const Library& library, const std::string& entry) override;
    std::unique_ptr<RenderPipeline> renderPipeline(const RenderPipelineDesc& desc) override;
    std::unique_ptr<Texture> texture(const TextureDesc& desc) override {
        return std::make_unique<VulkanTexture>(*this, desc);
    }
    std::unique_ptr<Buffer> buffer(size_t size, Memory memory, const void* initial) override {
        return std::make_unique<VulkanBuffer>(*this, size, memory, initial);
    }
    std::unique_ptr<CommandBuffer> commandBuffer() override;
    std::unique_ptr<Surface> surface(const SurfaceSource& source, PixelFormat format) override;
    void* native() override { return device_.device; }

    // For the classes in this file.
    VkDevice device() const { return device_.device; }
    VmaAllocator allocator() const { return allocator_; }
    VkQueue queue() const { return queue_; }
    uint32_t queueFamily() const { return queueFamily_; }
    const vkb::Device& vkbDevice() const { return device_; }
    VkInstance instance() const { return instance_.instance; }
    VkPhysicalDevice physicalDevice() const { return physical_.physical_device; }
    uint32_t apiVersion() const { return instance_.api_version; }
    VkSampler sampler(uint32_t slot) const { return samplers_[slot]; }

    /// A frame (command buffer, fence, query pool) ready for recording.
    Frame* beginFrame();
    void submit(Frame* frame, const VkSubmitInfo2& info);
    /// Waits for a submitted frame, then retires every finished one.
    void wait(Frame* frame);
    /// Retires finished frames: completion handlers, upload memory, deferred deletions.
    void retireFinished();
    UploadChunk* uploadChunk(size_t minimum);
    VkSemaphore acquireSemaphore();
    /// Destroys `destroy` once the GPU is done with everything recorded so far.
    void deferDestroy(std::function<void()> destroy);
    /// Records and runs commands right away, waiting for them (texture read/write).
    void immediate(const std::function<void(VkCommandBuffer)>& record);
    double timestampPeriod() const { return timestampPeriod_; }

private:
    void retire(Frame* frame);

    vkb::Instance instance_;
    vkb::PhysicalDevice physical_;
    vkb::Device device_;
    std::string driverName_;
    VkQueue queue_ = VK_NULL_HANDLE;
    uint32_t queueFamily_ = 0;
    VmaAllocator allocator_ = nullptr;
    std::array<VkSampler, 6> samplers_{};
    std::string shaderDirectory_ = ".";
    double timestampPeriod_ = 1;

    std::mutex mutex_;
    std::deque<Frame*> inFlight_;          // submitted, in submission order
    std::vector<Frame*> freeFrames_;
    std::vector<std::unique_ptr<Frame>> frames_;
    std::vector<UploadChunk*> freeChunks_;
    std::vector<std::unique_ptr<UploadChunk>> chunks_;
    std::vector<VkSemaphore> freeSemaphores_, allSemaphores_;
    uint64_t submitted_ = 0, completed_ = 0;
    std::vector<std::pair<uint64_t, std::function<void()>>> garbage_;
};

// ---------------------------------------------------------------------------
// Resource implementations
// ---------------------------------------------------------------------------

VkImageViewType viewType(TextureType type) {
    switch (type) {
        case TextureType::Tex2D: return VK_IMAGE_VIEW_TYPE_2D;
        case TextureType::Tex2DArray: return VK_IMAGE_VIEW_TYPE_2D_ARRAY;
        case TextureType::Tex3D: return VK_IMAGE_VIEW_TYPE_3D;
    }
    return VK_IMAGE_VIEW_TYPE_2D;
}

VulkanTexture::VulkanTexture(VulkanDevice& device, const TextureDesc& desc) : Texture(desc), device_(&device) {
    VkImageCreateInfo info{VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO};
    info.imageType = desc.type == TextureType::Tex3D ? VK_IMAGE_TYPE_3D : VK_IMAGE_TYPE_2D;
    info.format = gpu::vk::format(desc.format);
    info.extent = {desc.width, desc.height, desc.type == TextureType::Tex3D ? desc.depth : 1};
    info.mipLevels = desc.mipLevels;
    info.arrayLayers = layers();
    info.samples = VK_SAMPLE_COUNT_1_BIT;
    info.tiling = VK_IMAGE_TILING_OPTIMAL;
    info.usage = VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT;
    if (desc.usage & Sampled) info.usage |= VK_IMAGE_USAGE_SAMPLED_BIT;
    if (desc.usage & Storage) info.usage |= VK_IMAGE_USAGE_STORAGE_BIT;
    if (desc.usage & RenderTarget)
        info.usage |= isDepth(desc.format) ? VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT : VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT;
    info.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED;
    VmaAllocationCreateInfo alloc{};
    alloc.usage = VMA_MEMORY_USAGE_AUTO_PREFER_DEVICE;
    check(vmaCreateImage(device.allocator(), &info, &alloc, &image_, &allocation_, nullptr), "vmaCreateImage");

    VkImageViewCreateInfo v{VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO};
    v.image = image_;
    v.viewType = viewType(desc.type);
    v.format = info.format;
    v.subresourceRange = {aspect(), 0, desc.mipLevels, 0, layers()};
    check(vkCreateImageView(device.device(), &v, nullptr, &view_), "vkCreateImageView");
    if ((desc.usage & Storage) && desc.mipLevels > 1) {
        v.subresourceRange.levelCount = 1;
        check(vkCreateImageView(device.device(), &v, nullptr, &storageView_), "vkCreateImageView");
    }
}

VulkanTexture::~VulkanTexture() {
    if (!owned_) return;
    VkDevice d = device_->device();
    VmaAllocator a = device_->allocator();
    VkImage image = image_;
    VmaAllocation allocation = allocation_;
    std::vector<VkImageView> views = sliceViews_;
    views.push_back(view_);
    if (storageView_) views.push_back(storageView_);
    device_->deferDestroy([=] {
        for (VkImageView v : views) vkDestroyImageView(d, v, nullptr);
        vmaDestroyImage(a, image, allocation);
    });
}

VkImageView VulkanTexture::sliceView(uint32_t slice) {
    if (layers() == 1) return view_;
    if (sliceViews_.empty()) sliceViews_.resize(layers(), VK_NULL_HANDLE);
    if (!sliceViews_[slice]) {
        VkImageViewCreateInfo v{VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO};
        v.image = image_;
        v.viewType = VK_IMAGE_VIEW_TYPE_2D;
        v.format = gpu::vk::format(desc_.format);
        v.subresourceRange = {aspect(), 0, 1, slice, 1};
        check(vkCreateImageView(device_->device(), &v, nullptr, &sliceViews_[slice]), "vkCreateImageView");
    }
    return sliceViews_[slice];
}

void VulkanTexture::read(void* destination, size_t bytesPerRow) const {
    size_t pixel = bytesPerPixel(format());
    size_t tight = size_t(width()) * pixel;
    VulkanBuffer staging(*device_, tight * height(), Memory::Shared, nullptr);
    device_->immediate([&](VkCommandBuffer cmd) {
        Barriers b;
        b.image(*this, {VK_PIPELINE_STAGE_2_COPY_BIT, VK_ACCESS_2_TRANSFER_READ_BIT, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, false});
        b.buffer(staging, {VK_PIPELINE_STAGE_2_COPY_BIT, VK_ACCESS_2_TRANSFER_WRITE_BIT, {}, true});
        b.flush(cmd);
        VkBufferImageCopy region{};
        region.imageSubresource = {aspect(), 0, 0, 1};
        region.imageExtent = {width(), height(), 1};
        vkCmdCopyImageToBuffer(cmd, image_, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, staging.buffer(), 1, &region);
        b.buffer(staging, {VK_PIPELINE_STAGE_2_HOST_BIT, VK_ACCESS_2_HOST_READ_BIT, {}, false});
        b.flush(cmd);
    });
    const uint8_t* src = static_cast<const uint8_t*>(const_cast<VulkanBuffer&>(staging).contents());
    for (uint32_t y = 0; y < height(); y++)
        std::memcpy(static_cast<uint8_t*>(destination) + y * bytesPerRow, src + y * tight, tight);
}

void VulkanTexture::write(const void* source, size_t bytesPerRow) {
    size_t tight = size_t(width()) * bytesPerPixel(format());
    VulkanBuffer staging(*device_, tight * height(), Memory::Shared, nullptr);
    for (uint32_t y = 0; y < height(); y++)
        std::memcpy(static_cast<uint8_t*>(staging.contents()) + y * tight, static_cast<const uint8_t*>(source) + y * bytesPerRow, tight);
    device_->immediate([&](VkCommandBuffer cmd) {
        Barriers b;
        b.image(*this, {VK_PIPELINE_STAGE_2_COPY_BIT, VK_ACCESS_2_TRANSFER_WRITE_BIT, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, true});
        b.flush(cmd);
        VkBufferImageCopy region{};
        region.imageSubresource = {aspect(), 0, 0, 1};
        region.imageExtent = {width(), height(), 1};
        vkCmdCopyBufferToImage(cmd, staging.buffer(), image_, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &region);
    });
}

VulkanBuffer::VulkanBuffer(VulkanDevice& device, size_t size, Memory memory, const void* initial)
    : Buffer(size), device_(&device) {
    VkBufferCreateInfo info{VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO};
    info.size = std::max<size_t>(size, 4);
    info.usage = VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT | VK_BUFFER_USAGE_INDEX_BUFFER_BIT
               | VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT | VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT;
    VmaAllocationCreateInfo alloc{};
    alloc.usage = VMA_MEMORY_USAGE_AUTO;
    // GPU-only buffers that start with data are filled through a shared buffer and a copy.
    bool shared = memory == Memory::Shared;
    if (shared) alloc.flags = VMA_ALLOCATION_CREATE_HOST_ACCESS_RANDOM_BIT | VMA_ALLOCATION_CREATE_MAPPED_BIT;
    VmaAllocationInfo result{};
    check(vmaCreateBuffer(device.allocator(), &info, &alloc, &buffer_, &allocation_, &result), "vmaCreateBuffer");
    if (shared) mapped_ = result.pMappedData;
    if (initial) {
        if (shared) {
            std::memcpy(mapped_, initial, size);
        } else {
            VulkanBuffer staging(device, size, Memory::Shared, initial);
            device.immediate([&](VkCommandBuffer cmd) {
                Barriers b;
                b.buffer(*this, {VK_PIPELINE_STAGE_2_COPY_BIT, VK_ACCESS_2_TRANSFER_WRITE_BIT, {}, true});
                b.flush(cmd);
                VkBufferCopy region{0, 0, size};
                vkCmdCopyBuffer(cmd, staging.buffer(), buffer_, 1, &region);
            });
        }
    }
}

VulkanBuffer::~VulkanBuffer() {
    VmaAllocator a = device_->allocator();
    VkBuffer buffer = buffer_;
    VmaAllocation allocation = allocation_;
    device_->deferDestroy([=] { vmaDestroyBuffer(a, buffer, allocation); });
}

// ---------------------------------------------------------------------------
// Libraries and pipelines
// ---------------------------------------------------------------------------

DescriptorKind parseKind(const std::string& s) {
    if (s == "uniform") return DescriptorKind::Uniform;
    if (s == "storage") return DescriptorKind::Storage;
    if (s == "rw-storage") return DescriptorKind::RWStorage;
    if (s == "sampled-image") return DescriptorKind::SampledImage;
    if (s == "storage-image") return DescriptorKind::StorageImage;
    if (s == "sampler") return DescriptorKind::Sampler;
    throw std::runtime_error("unknown descriptor type " + s);
}

VkDescriptorType descriptorType(DescriptorKind k) {
    switch (k) {
        case DescriptorKind::Uniform: return VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER;
        case DescriptorKind::Storage:
        case DescriptorKind::RWStorage: return VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
        case DescriptorKind::SampledImage: return VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE;
        case DescriptorKind::StorageImage: return VK_DESCRIPTOR_TYPE_STORAGE_IMAGE;
        case DescriptorKind::Sampler: return VK_DESCRIPTOR_TYPE_SAMPLER;
    }
    return VK_DESCRIPTOR_TYPE_SAMPLER;
}

VulkanLibrary::VulkanLibrary(VkDevice device, std::string directory, std::string name)
    : device_(device), directory_(std::move(directory)), name_(std::move(name)) {
    std::string path = directory_ + "/" + name_ + ".layout";
    std::ifstream file(path);
    if (!file) throw std::runtime_error("Missing " + path + " (run Scripts/build_shaders.py --spirv)");
    std::string line;
    while (std::getline(file, line)) {
        if (line.empty() || line[0] == '#') continue;
        std::istringstream ss(line);
        std::string entry, stage, binding, type, kind, slot, resource;
        ss >> entry >> stage >> binding >> type >> kind >> slot >> resource;
        EntryInfo& info = entries_[entry];
        info.stage = stage;
        if (binding == "-") continue;   // an entry point without resources
        Binding b;
        b.binding = uint32_t(std::stoul(binding));
        b.kind = parseKind(type);
        b.stage = stage == "fragment" ? Stage::Fragment : Stage::Vertex;
        b.compute = stage == "compute";
        b.slot = uint32_t(std::stoul(slot));
        b.name = resource;
        info.bindings.push_back(b);
    }
}

VulkanLibrary::~VulkanLibrary() {
    for (auto& [name, module] : modules_) vkDestroyShaderModule(device_, module, nullptr);
}

const EntryInfo& VulkanLibrary::entry(const std::string& name) const {
    auto it = entries_.find(name);
    if (it == entries_.end()) throw std::runtime_error("Missing shader entry point " + name + " in " + name_);
    return it->second;
}

VkShaderModule VulkanLibrary::module(const std::string& entry) const {
    if (auto it = modules_.find(entry); it != modules_.end()) return it->second;
    std::string path = directory_ + "/" + name_ + "/" + entry + ".spv";
    std::ifstream file(path, std::ios::binary);
    if (!file) throw std::runtime_error("Missing " + path);
    std::vector<char> code((std::istreambuf_iterator<char>(file)), std::istreambuf_iterator<char>());
    VkShaderModuleCreateInfo info{VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO};
    info.codeSize = code.size();
    info.pCode = reinterpret_cast<const uint32_t*>(code.data());
    VkShaderModule module;
    check(vkCreateShaderModule(device_, &info, nullptr, &module), "vkCreateShaderModule");
    modules_[entry] = module;
    return module;
}

PipelineLayout makeLayout(VulkanDevice& device, std::vector<Binding> bindings, const std::string& name) {
    PipelineLayout result;
    result.name = name;
    std::vector<VkDescriptorSetLayoutBinding> vkBindings;
    std::vector<VkSampler> immutable(bindings.size());
    for (size_t i = 0; i < bindings.size(); i++) {
        const Binding& b = bindings[i];
        VkDescriptorSetLayoutBinding l{};
        l.binding = b.binding;
        l.descriptorType = descriptorType(b.kind);
        l.descriptorCount = 1;
        l.stageFlags = b.compute ? VK_SHADER_STAGE_COMPUTE_BIT
                     : b.stage == Stage::Fragment ? VK_SHADER_STAGE_FRAGMENT_BIT : VK_SHADER_STAGE_VERTEX_BIT;
        if (b.kind == DescriptorKind::Sampler) {
            immutable[i] = device.sampler(b.slot);
            l.pImmutableSamplers = &immutable[i];
        }
        vkBindings.push_back(l);
    }
    VkDescriptorSetLayoutCreateInfo set{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO};
    set.flags = VK_DESCRIPTOR_SET_LAYOUT_CREATE_PUSH_DESCRIPTOR_BIT_KHR;
    set.bindingCount = uint32_t(vkBindings.size());
    set.pBindings = vkBindings.data();
    check(vkCreateDescriptorSetLayout(device.device(), &set, nullptr, &result.setLayout), "vkCreateDescriptorSetLayout");
    VkPipelineLayoutCreateInfo layout{VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO};
    layout.setLayoutCount = 1;
    layout.pSetLayouts = &result.setLayout;
    check(vkCreatePipelineLayout(device.device(), &layout, nullptr, &result.layout), "vkCreatePipelineLayout");
    result.bindings = std::move(bindings);
    return result;
}

std::unique_ptr<ComputePipeline> VulkanDevice::computePipeline(const Library& library, const std::string& entry) {
    const auto& lib = static_cast<const VulkanLibrary&>(library);
    auto p = std::make_unique<VulkanComputePipeline>();
    p->device = device();
    p->layout = makeLayout(*this, lib.entry(entry).bindings, entry);
    VkComputePipelineCreateInfo info{VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO};
    info.stage = {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO};
    info.stage.stage = VK_SHADER_STAGE_COMPUTE_BIT;
    info.stage.module = lib.module(entry);
    info.stage.pName = entry.c_str();
    info.layout = p->layout.layout;
    check(vkCreateComputePipelines(device(), VK_NULL_HANDLE, 1, &info, nullptr, &p->pipeline), entry.c_str());
    return p;
}

VkBlendFactor blendFactor(BlendFactor f) {
    switch (f) {
        case BlendFactor::Zero: return VK_BLEND_FACTOR_ZERO;
        case BlendFactor::One: return VK_BLEND_FACTOR_ONE;
        case BlendFactor::SourceAlpha: return VK_BLEND_FACTOR_SRC_ALPHA;
        case BlendFactor::OneMinusSourceAlpha: return VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA;
    }
    return VK_BLEND_FACTOR_ONE;
}

VkCompareOp compareOp(CompareFunction f) {
    switch (f) {
        case CompareFunction::Never: return VK_COMPARE_OP_NEVER;
        case CompareFunction::Less: return VK_COMPARE_OP_LESS;
        case CompareFunction::LessEqual: return VK_COMPARE_OP_LESS_OR_EQUAL;
        case CompareFunction::Equal: return VK_COMPARE_OP_EQUAL;
        case CompareFunction::Greater: return VK_COMPARE_OP_GREATER;
        case CompareFunction::GreaterEqual: return VK_COMPARE_OP_GREATER_OR_EQUAL;
        case CompareFunction::Always: return VK_COMPARE_OP_ALWAYS;
    }
    return VK_COMPARE_OP_ALWAYS;
}

std::unique_ptr<RenderPipeline> VulkanDevice::renderPipeline(const RenderPipelineDesc& desc) {
    const auto& lib = static_cast<const VulkanLibrary&>(*desc.library);
    auto p = std::make_unique<VulkanRenderPipeline>();
    p->device = device();
    std::vector<Binding> bindings = lib.entry(desc.vertex).bindings;
    if (!desc.fragment.empty()) {
        const auto& f = lib.entry(desc.fragment).bindings;
        bindings.insert(bindings.end(), f.begin(), f.end());
    }
    p->layout = makeLayout(*this, std::move(bindings), desc.label ? desc.label : desc.vertex);

    VkPipelineShaderStageCreateInfo stages[2]{};
    stages[0] = {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO};
    stages[0].stage = VK_SHADER_STAGE_VERTEX_BIT;
    stages[0].module = lib.module(desc.vertex);
    stages[0].pName = desc.vertex.c_str();
    if (!desc.fragment.empty()) {
        stages[1] = {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO};
        stages[1].stage = VK_SHADER_STAGE_FRAGMENT_BIT;
        stages[1].module = lib.module(desc.fragment);
        stages[1].pName = desc.fragment.c_str();
    }
    VkPipelineVertexInputStateCreateInfo vertexInput{VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO};
    VkPipelineInputAssemblyStateCreateInfo assembly{VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO};
    assembly.topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST;   // dynamic: lists or strips per draw
    VkPipelineViewportStateCreateInfo viewport{VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO};
    viewport.viewportCount = 1;
    viewport.scissorCount = 1;
    VkPipelineRasterizationStateCreateInfo raster{VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO};
    raster.polygonMode = VK_POLYGON_MODE_FILL;
    raster.cullMode = VK_CULL_MODE_NONE;   // as in the Metal pipelines (no culling set)
    // Metal's default front face is clockwise. With the flipped viewport, window coordinates are
    // the same as Metal's, so clockwise here too: two-sided grass and leaves flip their normal on
    // back faces, and get it wrong (dark) with the other winding.
    raster.frontFace = VK_FRONT_FACE_CLOCKWISE;
    raster.depthBiasEnable = desc.depth != PixelFormat::Invalid;   // values set per pass (setDepthBias)
    raster.lineWidth = 1;
    VkPipelineMultisampleStateCreateInfo multisample{VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO};
    multisample.rasterizationSamples = VK_SAMPLE_COUNT_1_BIT;
    VkPipelineDepthStencilStateCreateInfo depth{VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO};
    depth.depthTestEnable = desc.depth != PixelFormat::Invalid;
    depth.depthWriteEnable = desc.depthWrite;
    depth.depthCompareOp = compareOp(desc.depthCompare);

    std::vector<VkFormat> colorFormats;
    std::vector<VkPipelineColorBlendAttachmentState> blends;
    for (int i = 0; i < RenderPipelineDesc::maxColorTargets; i++) {
        if (desc.colors[i] == PixelFormat::Invalid) continue;
        colorFormats.push_back(format(desc.colors[i]));
        VkPipelineColorBlendAttachmentState b{};
        b.colorWriteMask = VK_COLOR_COMPONENT_R_BIT | VK_COLOR_COMPONENT_G_BIT | VK_COLOR_COMPONENT_B_BIT | VK_COLOR_COMPONENT_A_BIT;
        if (desc.blend[i].enabled) {
            b.blendEnable = VK_TRUE;
            b.srcColorBlendFactor = blendFactor(desc.blend[i].source);
            b.dstColorBlendFactor = blendFactor(desc.blend[i].destination);
            b.colorBlendOp = VK_BLEND_OP_ADD;
            b.srcAlphaBlendFactor = VK_BLEND_FACTOR_ZERO;   // alpha keeps the destination, as on Metal
            b.dstAlphaBlendFactor = VK_BLEND_FACTOR_ONE;
            b.alphaBlendOp = VK_BLEND_OP_ADD;
        }
        blends.push_back(b);
    }
    VkPipelineColorBlendStateCreateInfo blend{VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO};
    blend.attachmentCount = uint32_t(blends.size());
    blend.pAttachments = blends.data();
    VkDynamicState dynamics[] = {VK_DYNAMIC_STATE_VIEWPORT, VK_DYNAMIC_STATE_SCISSOR, VK_DYNAMIC_STATE_DEPTH_BIAS,
                                 VK_DYNAMIC_STATE_PRIMITIVE_TOPOLOGY};
    VkPipelineDynamicStateCreateInfo dynamic{VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO};
    dynamic.dynamicStateCount = 4;
    dynamic.pDynamicStates = dynamics;
    VkPipelineRenderingCreateInfo rendering{VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO};
    rendering.colorAttachmentCount = uint32_t(colorFormats.size());
    rendering.pColorAttachmentFormats = colorFormats.data();
    rendering.depthAttachmentFormat = desc.depth == PixelFormat::Invalid ? VK_FORMAT_UNDEFINED : format(desc.depth);

    VkGraphicsPipelineCreateInfo info{VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO};
    info.pNext = &rendering;
    info.stageCount = desc.fragment.empty() ? 1 : 2;
    info.pStages = stages;
    info.pVertexInputState = &vertexInput;
    info.pInputAssemblyState = &assembly;
    info.pViewportState = &viewport;
    info.pRasterizationState = &raster;
    info.pMultisampleState = &multisample;
    info.pDepthStencilState = &depth;
    info.pColorBlendState = &blend;
    info.pDynamicState = &dynamic;
    info.layout = p->layout.layout;
    std::string what = desc.vertex + "/" + desc.fragment;
    check(vkCreateGraphicsPipelines(device(), VK_NULL_HANDLE, 1, &info, nullptr, &p->pipeline), what.c_str());
    return p;
}

// ---------------------------------------------------------------------------
// Binding state and descriptors
// ---------------------------------------------------------------------------

struct BoundBuffer {
    const VulkanBuffer* buffer = nullptr;   // nullptr for setBytes data
    VkBuffer raw = VK_NULL_HANDLE;
    VkDeviceSize offset = 0, range = VK_WHOLE_SIZE;
};

struct StageBindings {
    std::array<BoundBuffer, 32> buffers{};
    std::array<const VulkanTexture*, 32> textures{};
};

/// The descriptors one draw or dispatch pushes, kept alive until it's recorded.
struct Descriptors {
    std::vector<VkWriteDescriptorSet> writes;
    std::vector<VkDescriptorBufferInfo> buffers;
    std::vector<VkDescriptorImageInfo> images;
};

/// Gathers, for a pipeline's bindings, the resources bound to them: their uses (for barriers)
/// and the descriptor writes. Throws if something the shader uses isn't bound.
void gather(const PipelineLayout& layout, const StageBindings* stages[2], VkPipelineStageFlags2 computeStage,
            UseSet& uses, Descriptors& d) {
    size_t count = layout.bindings.size();
    d.buffers.reserve(count);
    d.images.reserve(count);
    // First the uses, so images bound both ways get their merged layout in the descriptors.
    for (const Binding& b : layout.bindings) {
        const StageBindings& s = *stages[b.stage == Stage::Fragment ? 1 : 0];
        VkPipelineStageFlags2 stage = b.compute ? computeStage : stageBits(b.stage);
        switch (b.kind) {
            case DescriptorKind::Uniform: break;   // setBytes data: written by the host before submit
            case DescriptorKind::Storage:
            case DescriptorKind::RWStorage:
                if (s.buffers[b.slot].buffer)
                    uses.add(s.buffers[b.slot].buffer, b.kind == DescriptorKind::RWStorage ? bufferReadWrite(stage) : bufferRead(stage));
                break;
            case DescriptorKind::SampledImage:
                if (s.textures[b.slot]) uses.add(s.textures[b.slot], sampledRead(stage));
                break;
            case DescriptorKind::StorageImage:
                if (s.textures[b.slot]) uses.add(s.textures[b.slot], storageImage(stage));
                break;
            case DescriptorKind::Sampler: break;
        }
    }
    for (const Binding& b : layout.bindings) {
        if (b.kind == DescriptorKind::Sampler) continue;   // immutable
        const StageBindings& s = *stages[b.stage == Stage::Fragment ? 1 : 0];
        VkWriteDescriptorSet w{VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET};
        w.dstBinding = b.binding;
        w.descriptorCount = 1;
        w.descriptorType = descriptorType(b.kind);
        if (b.kind == DescriptorKind::SampledImage || b.kind == DescriptorKind::StorageImage) {
            const VulkanTexture* t = s.textures[b.slot];
            if (!t) throw std::runtime_error(layout.name + ": no texture bound at texture(" + std::to_string(b.slot) + ") for " + b.name);
            bool storage = b.kind == DescriptorKind::StorageImage;
            d.images.push_back({VK_NULL_HANDLE, storage ? t->storageView() : t->view(), uses.layout(t)});
            w.pImageInfo = &d.images.back();
        } else {
            const BoundBuffer& buf = s.buffers[b.slot];
            if (!buf.raw) throw std::runtime_error(layout.name + ": no buffer bound at buffer(" + std::to_string(b.slot) + ") for " + b.name);
            d.buffers.push_back({buf.raw, buf.offset, buf.range});
            w.pBufferInfo = &d.buffers.back();
        }
        d.writes.push_back(w);
    }
}

class VulkanCommandBuffer;

/// Copies `setBytes` data into the frame's upload memory.
BoundBuffer upload(VulkanCommandBuffer& cb, const void* data, size_t size);

// ---------------------------------------------------------------------------
// Encoders
// ---------------------------------------------------------------------------

class VulkanComputeEncoder final : public ComputeEncoder {
public:
    VulkanComputeEncoder(VulkanCommandBuffer& cb, VkCommandBuffer cmd) : cb_(cb), cmd_(cmd) {}
    ~VulkanComputeEncoder() override { end(); }
    void setPipeline(const ComputePipeline& pipeline) override {
        pipeline_ = &static_cast<const VulkanComputePipeline&>(pipeline);
        vkCmdBindPipeline(cmd_, VK_PIPELINE_BIND_POINT_COMPUTE, pipeline_->pipeline);
    }
    void setTexture(uint32_t slot, const Texture* texture) override { bindings_.textures[slot] = vkTexture(texture); }
    void setBuffer(uint32_t slot, const Buffer* buffer, size_t offset) override {
        bindings_.buffers[slot] = {vkBuffer(buffer), vkBuffer(buffer)->buffer(), offset, VK_WHOLE_SIZE};
    }
    void setBytes(uint32_t slot, const void* data, size_t size) override { bindings_.buffers[slot] = upload(cb_, data, size); }
    void dispatchThreads(uint32_t w, uint32_t h, uint32_t d, uint32_t gw, uint32_t gh, uint32_t gd) override {
        // Whole groups: every shader dispatched this way checks the grid bounds itself.
        dispatchGroups((w + gw - 1) / gw, (h + gh - 1) / gh, (d + gd - 1) / gd, gw, gh, gd);
    }
    void dispatchGroups(uint32_t x, uint32_t y, uint32_t z, uint32_t, uint32_t, uint32_t) override {
        UseSet uses;
        Descriptors d;
        const StageBindings* stages[2] = {&bindings_, &bindings_};
        gather(pipeline_->layout, stages, VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT, uses, d);
        uses.emit(cmd_);
        if (!d.writes.empty())
            cmdPushDescriptorSet(cmd_, VK_PIPELINE_BIND_POINT_COMPUTE, pipeline_->layout.layout, 0, uint32_t(d.writes.size()), d.writes.data());
        vkCmdDispatch(cmd_, x, y, z);
    }
    void end() override { ended_ = true; }

private:
    VulkanCommandBuffer& cb_;
    VkCommandBuffer cmd_;
    const VulkanComputePipeline* pipeline_ = nullptr;
    StageBindings bindings_;
    bool ended_ = false;
};

/// Records the pass's commands and replays them in `end()`, after the barriers for everything the
/// pass uses (barriers can't go inside a rendering scope).
class VulkanRenderEncoder final : public RenderEncoder {
public:
    VulkanRenderEncoder(VulkanCommandBuffer& cb, VkCommandBuffer cmd, const RenderPassDesc& pass) : cb_(cb), cmd_(cmd), pass_(pass) {}
    ~VulkanRenderEncoder() override { end(); }

    void setPipeline(const RenderPipeline& pipeline) override {
        pipeline_ = &static_cast<const VulkanRenderPipeline&>(pipeline);
        VkPipeline p = pipeline_->pipeline;
        commands_.push_back([p](VkCommandBuffer cmd) { vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, p); });
    }
    void setTexture(Stage stage, uint32_t slot, const Texture* texture) override {
        bindings_[stage == Stage::Fragment].textures[slot] = vkTexture(texture);
    }
    void setBuffer(Stage stage, uint32_t slot, const Buffer* buffer, size_t offset) override {
        bindings_[stage == Stage::Fragment].buffers[slot] = {vkBuffer(buffer), vkBuffer(buffer)->buffer(), offset, VK_WHOLE_SIZE};
    }
    void setBytes(Stage stage, uint32_t slot, const void* data, size_t size) override {
        bindings_[stage == Stage::Fragment].buffers[slot] = upload(cb_, data, size);
    }
    void setDepthBias(float bias, float slopeScale, float clamp) override {
        commands_.push_back([=](VkCommandBuffer cmd) { vkCmdSetDepthBias(cmd, bias, clamp, slopeScale); });
    }
    void draw(uint32_t vertexCount, uint32_t instanceCount, uint32_t firstVertex, Primitive primitive) override {
        bindDescriptors(primitive);
        commands_.push_back([=](VkCommandBuffer cmd) { vkCmdDraw(cmd, vertexCount, instanceCount, firstVertex, 0); });
    }
    void drawIndexed(const Buffer& indices, uint32_t indexCount, uint32_t instanceCount) override {
        bindDescriptors(Primitive::Triangles);
        const VulkanBuffer* ib = vkBuffer(&indices);
        uses_.add(ib, {VK_PIPELINE_STAGE_2_INDEX_INPUT_BIT, VK_ACCESS_2_INDEX_READ_BIT, {}, false});
        VkBuffer raw = ib->buffer();
        commands_.push_back([=](VkCommandBuffer cmd) {
            vkCmdBindIndexBuffer(cmd, raw, 0, VK_INDEX_TYPE_UINT32);
            vkCmdDrawIndexed(cmd, indexCount, instanceCount, 0, 0, 0);
        });
    }
    void drawIndirect(const Buffer& arguments, size_t offset, Primitive primitive) override {
        bindDescriptors(primitive);
        const VulkanBuffer* args = vkBuffer(&arguments);
        uses_.add(args, {VK_PIPELINE_STAGE_2_DRAW_INDIRECT_BIT, VK_ACCESS_2_INDIRECT_COMMAND_READ_BIT, {}, false});
        VkBuffer raw = args->buffer();
        commands_.push_back([=](VkCommandBuffer cmd) { vkCmdDrawIndirect(cmd, raw, offset, 1, 16); });
    }
    void drawIndexedIndirect(const Buffer& indices, const Buffer& arguments, size_t offset) override {
        bindDescriptors(Primitive::Triangles);
        const VulkanBuffer* ib = vkBuffer(&indices);
        const VulkanBuffer* args = vkBuffer(&arguments);
        uses_.add(ib, {VK_PIPELINE_STAGE_2_INDEX_INPUT_BIT, VK_ACCESS_2_INDEX_READ_BIT, {}, false});
        uses_.add(args, {VK_PIPELINE_STAGE_2_DRAW_INDIRECT_BIT, VK_ACCESS_2_INDIRECT_COMMAND_READ_BIT, {}, false});
        VkBuffer rawIndices = ib->buffer(), rawArgs = args->buffer();
        commands_.push_back([=](VkCommandBuffer cmd) {
            vkCmdBindIndexBuffer(cmd, rawIndices, 0, VK_INDEX_TYPE_UINT32);
            vkCmdDrawIndexedIndirect(cmd, rawArgs, offset, 1, 20);
        });
    }
    void nativeCommands(std::function<void(void*)> record) override {
        commands_.push_back([record](VkCommandBuffer cmd) { record(cmd); });
    }
    void* native() override { return cmd_; }
    void end() override;

private:
    void bindDescriptors(Primitive primitive) {
        auto d = std::make_shared<Descriptors>();
        const StageBindings* stages[2] = {&bindings_[0], &bindings_[1]};
        gather(pipeline_->layout, stages, 0, uses_, *d);
        VkPipelineLayout layout = pipeline_->layout.layout;
        VkPrimitiveTopology topology = primitive == Primitive::TriangleStrip ? VK_PRIMITIVE_TOPOLOGY_TRIANGLE_STRIP
                                                                             : VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST;
        commands_.push_back([d, layout, topology](VkCommandBuffer cmd) {
            vkCmdSetPrimitiveTopology(cmd, topology);
            if (!d->writes.empty())
                cmdPushDescriptorSet(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, layout, 0, uint32_t(d->writes.size()), d->writes.data());
        });
    }

    VulkanCommandBuffer& cb_;
    VkCommandBuffer cmd_;
    RenderPassDesc pass_;
    const VulkanRenderPipeline* pipeline_ = nullptr;
    StageBindings bindings_[2];
    UseSet uses_;
    std::vector<std::function<void(VkCommandBuffer)>> commands_;
    bool ended_ = false;
};

VkAttachmentLoadOp loadOp(LoadAction a) {
    switch (a) {
        case LoadAction::DontCare: return VK_ATTACHMENT_LOAD_OP_DONT_CARE;
        case LoadAction::Load: return VK_ATTACHMENT_LOAD_OP_LOAD;
        case LoadAction::Clear: return VK_ATTACHMENT_LOAD_OP_CLEAR;
    }
    return VK_ATTACHMENT_LOAD_OP_DONT_CARE;
}

void VulkanRenderEncoder::end() {
    if (ended_) return;
    ended_ = true;
    // Attachments.
    std::vector<VkRenderingAttachmentInfo> colors;
    uint32_t width = 0, height = 0;
    for (const ColorAttachment& c : pass_.colors) {
        if (!c.texture) continue;
        VulkanTexture* t = vkTexture(c.texture);
        VkAccessFlags2 access = VK_ACCESS_2_COLOR_ATTACHMENT_WRITE_BIT
                              | (c.load == LoadAction::Load ? VK_ACCESS_2_COLOR_ATTACHMENT_READ_BIT : 0);
        // Blending reads the attachment too: covered by READ when loading; a blended pass always loads.
        uses_.add(t, {VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT, access, VK_IMAGE_LAYOUT_ATTACHMENT_OPTIMAL, true});
        VkRenderingAttachmentInfo a{VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO};
        a.imageView = t->sliceView(c.slice);
        a.imageLayout = VK_IMAGE_LAYOUT_ATTACHMENT_OPTIMAL;
        a.loadOp = loadOp(c.load);
        a.storeOp = c.store == StoreAction::Store ? VK_ATTACHMENT_STORE_OP_STORE : VK_ATTACHMENT_STORE_OP_DONT_CARE;
        a.clearValue.color = {{c.clear[0], c.clear[1], c.clear[2], c.clear[3]}};
        colors.push_back(a);
        width = t->width();
        height = t->height();
    }
    VkRenderingAttachmentInfo depth{VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO};
    if (pass_.depth.texture) {
        VulkanTexture* t = vkTexture(pass_.depth.texture);
        uses_.add(t, {VK_PIPELINE_STAGE_2_EARLY_FRAGMENT_TESTS_BIT | VK_PIPELINE_STAGE_2_LATE_FRAGMENT_TESTS_BIT,
                      VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_READ_BIT | VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT,
                      VK_IMAGE_LAYOUT_ATTACHMENT_OPTIMAL, true});
        depth.imageView = t->sliceView(pass_.depth.slice);
        depth.imageLayout = VK_IMAGE_LAYOUT_ATTACHMENT_OPTIMAL;
        depth.loadOp = loadOp(pass_.depth.load);
        depth.storeOp = pass_.depth.store == StoreAction::Store ? VK_ATTACHMENT_STORE_OP_STORE : VK_ATTACHMENT_STORE_OP_DONT_CARE;
        depth.clearValue.depthStencil = {pass_.depth.clear, 0};
        if (!width) {
            width = t->width();
            height = t->height();
        }
    }
    uses_.emit(cmd_);

    VkRenderingInfo info{VK_STRUCTURE_TYPE_RENDERING_INFO};
    info.renderArea = {{0, 0}, {width, height}};
    info.layerCount = 1;
    info.colorAttachmentCount = uint32_t(colors.size());
    info.pColorAttachments = colors.data();
    info.pDepthAttachment = pass_.depth.texture ? &depth : nullptr;
    vkCmdBeginRendering(cmd_, &info);
    // Clip space y points up on Metal and down on Vulkan: a negative-height viewport flips it, so
    // the shaders stay the same. Pixel (0,0) is the top left in both.
    VkViewport viewport{0, float(height), float(width), -float(height), 0, 1};
    VkRect2D scissor{{0, 0}, {width, height}};
    vkCmdSetViewport(cmd_, 0, 1, &viewport);
    vkCmdSetScissor(cmd_, 0, 1, &scissor);
    vkCmdSetDepthBias(cmd_, 0, 0, 0);
    vkCmdSetPrimitiveTopology(cmd_, VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST);
    for (auto& command : commands_) command(cmd_);
    vkCmdEndRendering(cmd_);
}

class VulkanCopyEncoder final : public CopyEncoder {
public:
    explicit VulkanCopyEncoder(VkCommandBuffer cmd) : cmd_(cmd) {}
    ~VulkanCopyEncoder() override { end(); }
    void fill(Buffer& buffer, size_t offset, size_t size, uint8_t value) override {
        const VulkanBuffer* b = vkBuffer(&buffer);
        barrier(b, {VK_PIPELINE_STAGE_2_CLEAR_BIT, VK_ACCESS_2_TRANSFER_WRITE_BIT, {}, true});
        uint32_t word = value * 0x01010101u;
        vkCmdFillBuffer(cmd_, b->buffer(), offset, size, word);
    }
    void copy(const Buffer& source, size_t sourceOffset, Buffer& destination, size_t destinationOffset, size_t size) override {
        UseSet uses;
        uses.add(vkBuffer(&source), {VK_PIPELINE_STAGE_2_COPY_BIT, VK_ACCESS_2_TRANSFER_READ_BIT, {}, false});
        uses.add(vkBuffer(&destination), {VK_PIPELINE_STAGE_2_COPY_BIT, VK_ACCESS_2_TRANSFER_WRITE_BIT, {}, true});
        uses.emit(cmd_);
        VkBufferCopy region{sourceOffset, destinationOffset, size};
        vkCmdCopyBuffer(cmd_, vkBuffer(&source)->buffer(), vkBuffer(&destination)->buffer(), 1, &region);
    }
    void copy(const Buffer& source, size_t sourceOffset, size_t bytesPerRow, Texture& destination, uint32_t slice,
              uint32_t level) override {
        VulkanTexture* t = vkTexture(&destination);
        UseSet uses;
        uses.add(vkBuffer(&source), {VK_PIPELINE_STAGE_2_COPY_BIT, VK_ACCESS_2_TRANSFER_READ_BIT, {}, false});
        uses.add(t, {VK_PIPELINE_STAGE_2_COPY_BIT, VK_ACCESS_2_TRANSFER_WRITE_BIT, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, true});
        uses.emit(cmd_);
        VkBufferImageCopy region{};
        region.bufferOffset = sourceOffset;
        region.bufferRowLength = uint32_t(bytesPerRow / bytesPerPixel(t->format()));
        region.imageSubresource = {t->aspect(), level, slice, 1};
        region.imageExtent = {std::max(t->width() >> level, 1u), std::max(t->height() >> level, 1u), 1};
        vkCmdCopyBufferToImage(cmd_, vkBuffer(&source)->buffer(), t->image(), VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &region);
    }
    /// A blit chain, each level a box-filtered half of the one above (as Metal's generateMipmaps).
    void generateMipmaps(Texture& texture) override {
        VulkanTexture* t = vkTexture(&texture);
        Barriers all;
        all.image(*t, {VK_PIPELINE_STAGE_2_BLIT_BIT, VK_ACCESS_2_TRANSFER_WRITE_BIT, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, true});
        all.flush(cmd_);
        int32_t w = int32_t(t->width()), h = int32_t(t->height());
        for (uint32_t level = 1; level < t->mipLevels(); level++) {
            mipBarrier(t, level - 1);   // the level above becomes a blit source
            VkImageBlit blit{};
            blit.srcSubresource = {t->aspect(), level - 1, 0, t->layers()};
            blit.srcOffsets[1] = {w, h, 1};
            int32_t nw = std::max(w / 2, 1), nh = std::max(h / 2, 1);
            blit.dstSubresource = {t->aspect(), level, 0, t->layers()};
            blit.dstOffsets[1] = {nw, nh, 1};
            vkCmdBlitImage(cmd_, t->image(), VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, t->image(),
                           VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &blit, VK_FILTER_LINEAR);
            w = nw;
            h = nh;
        }
        mipBarrier(t, t->mipLevels() - 1);   // now every level is a transfer source
        t->state.layout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
        t->state.writeStage = VK_PIPELINE_STAGE_2_BLIT_BIT;
        t->state.writeAccess = VK_ACCESS_2_TRANSFER_WRITE_BIT;
        t->state.readStages = VK_PIPELINE_STAGE_2_BLIT_BIT;
        t->state.visibleStages = 0;
        t->state.visibleAccess = 0;
    }
    void end() override {}

private:
    void barrier(const VulkanBuffer* b, const Use& use) {
        Barriers bs;
        bs.buffer(*b, use);
        bs.flush(cmd_);
    }
    void mipBarrier(VulkanTexture* t, uint32_t level) {
        VkImageMemoryBarrier2 b{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2};
        b.srcStageMask = VK_PIPELINE_STAGE_2_BLIT_BIT;
        b.srcAccessMask = VK_ACCESS_2_TRANSFER_WRITE_BIT;
        b.dstStageMask = VK_PIPELINE_STAGE_2_BLIT_BIT;
        b.dstAccessMask = VK_ACCESS_2_TRANSFER_READ_BIT;
        b.oldLayout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
        b.newLayout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
        b.srcQueueFamilyIndex = b.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        b.image = t->image();
        b.subresourceRange = {t->aspect(), level, 1, 0, t->layers()};
        VkDependencyInfo info{VK_STRUCTURE_TYPE_DEPENDENCY_INFO};
        info.imageMemoryBarrierCount = 1;
        info.pImageMemoryBarriers = &b;
        vkCmdPipelineBarrier2(cmd_, &info);
    }
    VkCommandBuffer cmd_;
};

// ---------------------------------------------------------------------------
// Swap chain
// ---------------------------------------------------------------------------

class VulkanDrawable final : public Drawable {
public:
    VulkanDrawable(VulkanSurface& surface, uint32_t index, VulkanTexture& texture, VkSemaphore acquired)
        : surface(surface), index(index), texture_(texture), acquired(acquired) {}
    Texture& texture() override { return texture_; }
    VulkanSurface& surface;
    uint32_t index;
    VulkanTexture& texture_;
    VkSemaphore acquired;
};

class VulkanSurface final : public Surface {
public:
    VulkanSurface(VulkanDevice& device, VkSurfaceKHR surface, PixelFormat format) : device_(device), surface_(surface), format_(format) {}
    ~VulkanSurface() override {
        vkDeviceWaitIdle(device_.device());
        destroySwapchain();
        vkDestroySurfaceKHR(device_.instance(), surface_, nullptr);
    }
    uint32_t imageCount() const override { return uint32_t(std::max<size_t>(textures_.size(), 2)); }
    PixelFormat format() const override { return format_; }
    void resize(uint32_t width, uint32_t height) override {
        if (swapchain_.swapchain && !outOfDate_ && width == swapchain_.extent.width && height == swapchain_.extent.height) return;
        width_ = width;
        height_ = height;
        recreate();
    }
    std::unique_ptr<Drawable> nextDrawable() override {
        if (!swapchain_.swapchain || outOfDate_) recreate();
        for (int attempt = 0; attempt < 2; attempt++) {
            VkSemaphore acquired = device_.acquireSemaphore();
            uint32_t index = 0;
            VkResult r = vkAcquireNextImageKHR(device_.device(), swapchain_.swapchain, UINT64_MAX, acquired, VK_NULL_HANDLE, &index);
            if (r == VK_ERROR_OUT_OF_DATE_KHR) {
                outOfDate_ = true;
                recreate();
                continue;
            }
            if (r == VK_SUBOPTIMAL_KHR) outOfDate_ = true;   // usable now, rebuilt next time
            else check(r, "vkAcquireNextImageKHR");
            VulkanTexture& t = *textures_[index];
            // The previous contents don't matter; the acquire semaphore orders the first use.
            t.state = State{};
            t.state.readStages = VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT;
            return std::make_unique<VulkanDrawable>(*this, index, t, acquired);
        }
        return nullptr;
    }
    VkSwapchainKHR swapchain() const { return swapchain_.swapchain; }
    VkSemaphore renderFinished(uint32_t index) const { return renderFinished_[index]; }
    void markOutOfDate() { outOfDate_ = true; }

private:
    void destroySwapchain() {
        textures_.clear();
        for (VkSemaphore s : renderFinished_) vkDestroySemaphore(device_.device(), s, nullptr);
        renderFinished_.clear();
        if (swapchain_.swapchain) {
            swapchain_.destroy_image_views(views_);
            vkb::destroy_swapchain(swapchain_);
            swapchain_ = {};
        }
    }
    void recreate() {
        vkDeviceWaitIdle(device_.device());
        device_.retireFinished();
        vkb::SwapchainBuilder builder{device_.vkbDevice(), surface_};
        builder.set_desired_format({vk::format(format_), VK_COLOR_SPACE_SRGB_NONLINEAR_KHR})
            .set_desired_present_mode(VK_PRESENT_MODE_FIFO_KHR)
            .add_image_usage_flags(VK_IMAGE_USAGE_TRANSFER_DST_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT)
            .set_desired_extent(std::max(width_, 1u), std::max(height_, 1u));
        if (swapchain_.swapchain) builder.set_old_swapchain(swapchain_);
        auto result = builder.build();
        if (!result) throw std::runtime_error("Swap chain creation failed: " + result.error().message());
        destroySwapchain();
        swapchain_ = result.value();
        auto images = swapchain_.get_images().value();
        views_ = swapchain_.get_image_views().value();
        for (size_t i = 0; i < images.size(); i++) {
            TextureDesc desc{swapchain_.extent.width, swapchain_.extent.height, format_, RenderTarget, Memory::Private, "drawable"};
            textures_.push_back(std::make_unique<VulkanTexture>(device_, desc, images[i], views_[i]));
            VkSemaphoreCreateInfo si{VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO};
            VkSemaphore s;
            check(vkCreateSemaphore(device_.device(), &si, nullptr, &s), "vkCreateSemaphore");
            renderFinished_.push_back(s);
        }
        outOfDate_ = false;
    }

    VulkanDevice& device_;
    VkSurfaceKHR surface_;
    PixelFormat format_;
    vkb::Swapchain swapchain_{};
    std::vector<VkImageView> views_;
    std::vector<std::unique_ptr<VulkanTexture>> textures_;
    std::vector<VkSemaphore> renderFinished_;
    uint32_t width_ = 1, height_ = 1;
    bool outOfDate_ = false;
};

// ---------------------------------------------------------------------------
// Command buffers
// ---------------------------------------------------------------------------

class VulkanCommandBuffer final : public CommandBuffer {
public:
    VulkanCommandBuffer(VulkanDevice& device, Frame* frame) : device_(device), frame_(frame), gpuMs_(frame->gpuMs) {
        VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
        begin.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
        check(vkBeginCommandBuffer(frame->cmd, &begin), "vkBeginCommandBuffer");
        vkCmdResetQueryPool(frame->cmd, frame->queries, 0, 2);
        vkCmdWriteTimestamp2(frame->cmd, VK_PIPELINE_STAGE_2_TOP_OF_PIPE_BIT, frame->queries, 0);
    }
    ~VulkanCommandBuffer() override {
        if (!committed_) commit();   // never leave a frame half recorded
    }
    std::unique_ptr<ComputeEncoder> computeEncoder() override {
        return std::make_unique<VulkanComputeEncoder>(*this, frame_->cmd);
    }
    std::unique_ptr<RenderEncoder> renderEncoder(const RenderPassDesc& pass) override {
        return std::make_unique<VulkanRenderEncoder>(*this, frame_->cmd, pass);
    }
    std::unique_ptr<CopyEncoder> copyEncoder() override { return std::make_unique<VulkanCopyEncoder>(frame_->cmd); }
    void present(Drawable& drawable) override { drawable_ = &static_cast<VulkanDrawable&>(drawable); }
    void onCompleted(std::function<void(double)> handler) override { frame_->handlers.push_back(std::move(handler)); }

    void commit() override {
        if (committed_) return;
        committed_ = true;
        VkCommandBuffer cmd = frame_->cmd;
        if (drawable_) {
            Barriers b;
            b.image(drawable_->texture_, {VK_PIPELINE_STAGE_2_NONE, 0, VK_IMAGE_LAYOUT_PRESENT_SRC_KHR, false});
            b.flush(cmd);
        }
        vkCmdWriteTimestamp2(cmd, VK_PIPELINE_STAGE_2_BOTTOM_OF_PIPE_BIT, frame_->queries, 1);
        // Make every write visible to the host (shared buffers read back after the frame).
        VkMemoryBarrier2 host{VK_STRUCTURE_TYPE_MEMORY_BARRIER_2};
        host.srcStageMask = VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT;
        host.srcAccessMask = VK_ACCESS_2_MEMORY_WRITE_BIT;
        host.dstStageMask = VK_PIPELINE_STAGE_2_HOST_BIT;
        host.dstAccessMask = VK_ACCESS_2_HOST_READ_BIT;
        VkDependencyInfo dep{VK_STRUCTURE_TYPE_DEPENDENCY_INFO};
        dep.memoryBarrierCount = 1;
        dep.pMemoryBarriers = &host;
        vkCmdPipelineBarrier2(cmd, &dep);
        check(vkEndCommandBuffer(cmd), "vkEndCommandBuffer");

        VkCommandBufferSubmitInfo cbInfo{VK_STRUCTURE_TYPE_COMMAND_BUFFER_SUBMIT_INFO};
        cbInfo.commandBuffer = cmd;
        VkSemaphoreSubmitInfo wait{VK_STRUCTURE_TYPE_SEMAPHORE_SUBMIT_INFO}, signal{VK_STRUCTURE_TYPE_SEMAPHORE_SUBMIT_INFO};
        VkSubmitInfo2 submit{VK_STRUCTURE_TYPE_SUBMIT_INFO_2};
        submit.commandBufferInfoCount = 1;
        submit.pCommandBufferInfos = &cbInfo;
        if (drawable_) {
            wait.semaphore = drawable_->acquired;
            wait.stageMask = VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT;
            signal.semaphore = drawable_->surface.renderFinished(drawable_->index);
            signal.stageMask = VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT;
            submit.waitSemaphoreInfoCount = 1;
            submit.pWaitSemaphoreInfos = &wait;
            submit.signalSemaphoreInfoCount = 1;
            submit.pSignalSemaphoreInfos = &signal;
            frame_->acquireSemaphore = drawable_->acquired;
        }
        device_.submit(frame_, submit);
        if (drawable_) {
            VkSwapchainKHR swapchain = drawable_->surface.swapchain();
            VkPresentInfoKHR present{VK_STRUCTURE_TYPE_PRESENT_INFO_KHR};
            present.waitSemaphoreCount = 1;
            present.pWaitSemaphores = &signal.semaphore;
            present.swapchainCount = 1;
            present.pSwapchains = &swapchain;
            present.pImageIndices = &drawable_->index;
            VkResult r = vkQueuePresentKHR(device_.queue(), &present);
            if (r == VK_ERROR_OUT_OF_DATE_KHR || r == VK_SUBOPTIMAL_KHR) drawable_->surface.markOutOfDate();
            else check(r, "vkQueuePresentKHR");
        }
    }
    void waitUntilCompleted() override { device_.wait(frame_); }
    double gpuMilliseconds() const override { return *gpuMs_; }
    void* native() override { return frame_->cmd; }

    BoundBuffer upload(const void* data, size_t size) {
        constexpr size_t alignment = 256;   // covers every device's uniform/storage offset alignment
        UploadChunk* chunk = frame_->chunks.empty() ? nullptr : frame_->chunks.back();
        size_t offset = chunk ? (chunk->used + alignment - 1) / alignment * alignment : 0;
        if (!chunk || offset + size > chunk->size) {
            chunk = device_.uploadChunk(size);
            frame_->chunks.push_back(chunk);
            offset = 0;
        }
        std::memcpy(chunk->mapped + offset, data, size);
        chunk->used = offset + size;
        return {nullptr, chunk->buffer, offset, size};
    }

private:
    VulkanDevice& device_;
    Frame* frame_;
    std::shared_ptr<double> gpuMs_;
    VulkanDrawable* drawable_ = nullptr;
    bool committed_ = false;
};

BoundBuffer upload(VulkanCommandBuffer& cb, const void* data, size_t size) { return cb.upload(data, size); }

// ---------------------------------------------------------------------------
// Device implementation
// ---------------------------------------------------------------------------

VKAPI_ATTR VkBool32 VKAPI_CALL debugCallback(VkDebugUtilsMessageSeverityFlagBitsEXT severity, VkDebugUtilsMessageTypeFlagsEXT,
                                             const VkDebugUtilsMessengerCallbackDataEXT* data, void*) {
    if (severity < VK_DEBUG_UTILS_MESSAGE_SEVERITY_WARNING_BIT_EXT) return VK_FALSE;
    static std::mutex mutex;
    static std::unordered_map<int32_t, int> seen;
    std::lock_guard<std::mutex> lock(mutex);
    // MoltenVK can't turn primitive restart off (Metal always has it on). Harmless here: no index
    // is ever 0xFFFFFFFF. Noted once, not counted.
    if (data->pMessage && std::strstr(data->pMessage, "does not support disabling primitive restart")) {
        static bool noted = false;
        if (!noted) std::fprintf(stderr, "Vulkan note: MoltenVK keeps primitive restart on (harmless, not counted)\n");
        noted = true;
        return VK_FALSE;
    }
    // Each kind of message is printed a few times only; all are counted.
    validationMessages++;
    if (++seen[data->messageIdNumber] <= 3) {
        std::fprintf(stderr, "Vulkan %s: %s\n", severity >= VK_DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT ? "error" : "warning",
                     data->pMessage);
    }
    return VK_FALSE;
}

}  // namespace
}  // namespace vk

/// On macOS the SDK isn't installed system-wide: point the loader at its drivers and layers
/// unless the environment already does. LEGGARA_VULKAN_DRIVER picks the driver: moltenvk
/// (default) or kosmickrisp.
void configureVulkanLoader() {
#if defined(__APPLE__) && defined(LEGGARA_VULKAN_SDK)
    const char* driver = std::getenv("LEGGARA_VULKAN_DRIVER");
    std::string icd = (driver && std::string(driver) == "kosmickrisp") ? "libkosmickrisp_icd.json" : "MoltenVK_icd.json";
    if (!std::getenv("VK_DRIVER_FILES") && !std::getenv("VK_ICD_FILENAMES"))
        setenv("VK_DRIVER_FILES", (std::string(LEGGARA_VULKAN_SDK) + "/share/vulkan/icd.d/" + icd).c_str(), 1);
    if (!std::getenv("VK_ADD_LAYER_PATH") && !std::getenv("VK_LAYER_PATH"))
        setenv("VK_ADD_LAYER_PATH", (std::string(LEGGARA_VULKAN_SDK) + "/share/vulkan/explicit_layer.d").c_str(), 1);
#endif
}

namespace vk {
namespace {

VulkanDevice::VulkanDevice(const std::vector<std::string>& instanceExtensions) {
    configureVulkanLoader();
    const char* validationEnv = std::getenv("LEGGARA_VALIDATION");
    bool validation = !(validationEnv && std::string(validationEnv) == "0");

    vkb::InstanceBuilder ib;
    ib.set_app_name("Leggara Engine").require_api_version(1, 3, 0);
    for (const std::string& e : instanceExtensions) ib.enable_extension(e.c_str());
    if (validation) {
        ib.request_validation_layers(true)
            .set_debug_callback(debugCallback)
            .set_debug_messenger_severity(VK_DEBUG_UTILS_MESSAGE_SEVERITY_WARNING_BIT_EXT | VK_DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT)
            .add_validation_feature_enable(VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT);
    }
    if (instanceExtensions.empty()) ib.set_headless(true);
    auto inst = ib.build();
    if (!inst) throw std::runtime_error("Vulkan instance: " + inst.error().message());
    instance_ = inst.value();
    if (validation) {
        auto layers = vkb::SystemInfo::get_system_info();
        if (!layers || !layers.value().validation_layers_available)
            std::fprintf(stderr, "Vulkan validation layer not found: running without it\n");
        else
            std::printf("Vulkan validation on (with synchronization checks)\n");
    }

    VkPhysicalDeviceFeatures features{};
    features.samplerAnisotropy = VK_TRUE;
    features.depthBiasClamp = VK_TRUE;
    features.shaderStorageImageWriteWithoutFormat = VK_TRUE;
    features.shaderStorageImageExtendedFormats = VK_TRUE;
    VkPhysicalDeviceVulkan11Features f11{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_FEATURES};
    f11.shaderDrawParameters = VK_TRUE;   // the shaders' instance index uses the base instance
    VkPhysicalDeviceVulkan12Features f12{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES};
    f12.scalarBlockLayout = VK_TRUE;      // buffers pack like Metal's (see build_shaders.py)
    VkPhysicalDeviceVulkan13Features f13{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES};
    f13.dynamicRendering = VK_TRUE;
    f13.synchronization2 = VK_TRUE;
    f13.maintenance4 = VK_TRUE;   // vertex outputs a fragment shader doesn't read are fine
    vkb::PhysicalDeviceSelector selector{instance_};
    selector.set_minimum_version(1, 3)
        .set_required_features(features)
        .set_required_features_11(f11)
        .set_required_features_12(f12)
        .set_required_features_13(f13)
        .add_required_extension(VK_KHR_PUSH_DESCRIPTOR_EXTENSION_NAME)
        .require_present(false);
    // With a window: the surface comes later, and vk-bootstrap then enables VK_KHR_swapchain.
    if (!instanceExtensions.empty()) selector.defer_surface_initialization();
    auto phys = selector.select();
    if (!phys) throw std::runtime_error("No suitable Vulkan GPU: " + phys.error().message());
    physical_ = phys.value();
    auto dev = vkb::DeviceBuilder{physical_}.build();
    if (!dev) throw std::runtime_error("Vulkan device: " + dev.error().message());
    device_ = dev.value();
    queue_ = device_.get_queue(vkb::QueueType::graphics).value();
    queueFamily_ = device_.get_queue_index(vkb::QueueType::graphics).value();
    timestampPeriod_ = physical_.properties.limits.timestampPeriod;

    VkPhysicalDeviceDriverProperties driver{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DRIVER_PROPERTIES};
    VkPhysicalDeviceProperties2 props{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2};
    props.pNext = &driver;
    vkGetPhysicalDeviceProperties2(physical_.physical_device, &props);
    driverName_ = driver.driverName;

    cmdPushDescriptorSet = reinterpret_cast<PFN_vkCmdPushDescriptorSetKHR>(vkGetDeviceProcAddr(device(), "vkCmdPushDescriptorSetKHR"));
    if (!cmdPushDescriptorSet) throw std::runtime_error("vkCmdPushDescriptorSetKHR not available");

    VmaAllocatorCreateInfo ai{};
    ai.physicalDevice = physical_.physical_device;
    ai.device = device();
    ai.instance = instance();
    ai.vulkanApiVersion = VK_API_VERSION_1_3;
    check(vmaCreateAllocator(&ai, &allocator_), "vmaCreateAllocator");

    // The sampler table, as on Metal (Shaders/_Common.slang s0–s5). Metal's "not mipmapped"
    // samplers read level 0 only: maxLod 0 here.
    auto sampler = [&](VkSamplerAddressMode u, VkSamplerAddressMode v, VkSamplerAddressMode w, bool mipmapped, bool compare) {
        VkSamplerCreateInfo s{VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO};
        s.magFilter = s.minFilter = VK_FILTER_LINEAR;
        s.mipmapMode = mipmapped ? VK_SAMPLER_MIPMAP_MODE_LINEAR : VK_SAMPLER_MIPMAP_MODE_NEAREST;
        s.addressModeU = u;
        s.addressModeV = v;
        s.addressModeW = w;
        s.maxLod = mipmapped ? VK_LOD_CLAMP_NONE : 0;
        if (mipmapped) {
            s.anisotropyEnable = VK_TRUE;
            s.maxAnisotropy = 4;
        }
        if (compare) {
            s.compareEnable = VK_TRUE;
            s.compareOp = VK_COMPARE_OP_LESS_OR_EQUAL;
        }
        VkSampler result;
        check(vkCreateSampler(device(), &s, nullptr, &result), "vkCreateSampler");
        return result;
    };
    constexpr auto clamp = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE, repeat = VK_SAMPLER_ADDRESS_MODE_REPEAT;
    samplers_ = {
        sampler(clamp, clamp, clamp, false, false),     // linearClamp
        sampler(repeat, repeat, repeat, false, false),  // linearRepeat
        sampler(repeat, clamp, clamp, false, false),    // skySampler
        sampler(clamp, clamp, clamp, false, true),      // shadowCompare
        sampler(repeat, repeat, clamp, true, false),    // anisoRepeat
        sampler(clamp, clamp, clamp, true, false),      // anisoClamp
    };

    // Formats the renderer needs beyond the guaranteed ones.
    auto supports = [&](VkFormat f, VkFormatFeatureFlags features, const char* what) {
        VkFormatProperties p;
        vkGetPhysicalDeviceFormatProperties(physical_.physical_device, f, &p);
        if ((p.optimalTilingFeatures & features) != features) std::fprintf(stderr, "Vulkan: this GPU lacks %s\n", what);
    };
    supports(VK_FORMAT_B10G11R11_UFLOAT_PACK32, VK_FORMAT_FEATURE_COLOR_ATTACHMENT_BLEND_BIT, "blending into rg11b10 targets");
    supports(VK_FORMAT_D32_SFLOAT, VK_FORMAT_FEATURE_SAMPLED_IMAGE_FILTER_LINEAR_BIT, "linear filtering of depth (shadow maps)");
    supports(VK_FORMAT_R32_SFLOAT, VK_FORMAT_FEATURE_SAMPLED_IMAGE_FILTER_LINEAR_BIT, "linear filtering of r32 float (heightmap)");
    supports(VK_FORMAT_R32G32_SFLOAT, VK_FORMAT_FEATURE_STORAGE_IMAGE_BIT, "rg32 float storage images");
}

VulkanDevice::~VulkanDevice() {
    vkDeviceWaitIdle(device());
    retireFinished();
    for (auto& [serial, destroy] : garbage_) destroy();
    garbage_.clear();
    for (auto& f : frames_) {
        vkDestroyQueryPool(device(), f->queries, nullptr);
        vkDestroyFence(device(), f->fence, nullptr);
        vkDestroyCommandPool(device(), f->pool, nullptr);
    }
    for (auto& c : chunks_) vmaDestroyBuffer(allocator_, c->buffer, c->allocation);
    for (VkSemaphore s : allSemaphores_) vkDestroySemaphore(device(), s, nullptr);
    for (VkSampler s : samplers_) vkDestroySampler(device(), s, nullptr);
    vmaDestroyAllocator(allocator_);
    vkb::destroy_device(device_);
    vkb::destroy_instance(instance_);
}

Frame* VulkanDevice::beginFrame() {
    retireFinished();
    std::lock_guard<std::mutex> lock(mutex_);
    if (!freeFrames_.empty()) {
        Frame* f = freeFrames_.back();
        freeFrames_.pop_back();
        vkResetCommandPool(device(), f->pool, 0);
        f->gpuMs = std::make_shared<double>(0.0);
        return f;
    }
    auto f = std::make_unique<Frame>();
    VkCommandPoolCreateInfo pi{VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO};
    pi.flags = VK_COMMAND_POOL_CREATE_TRANSIENT_BIT;
    pi.queueFamilyIndex = queueFamily_;
    check(vkCreateCommandPool(device(), &pi, nullptr, &f->pool), "vkCreateCommandPool");
    VkCommandBufferAllocateInfo ai{VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO};
    ai.commandPool = f->pool;
    ai.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
    ai.commandBufferCount = 1;
    check(vkAllocateCommandBuffers(device(), &ai, &f->cmd), "vkAllocateCommandBuffers");
    VkFenceCreateInfo fi{VK_STRUCTURE_TYPE_FENCE_CREATE_INFO};
    check(vkCreateFence(device(), &fi, nullptr, &f->fence), "vkCreateFence");
    VkQueryPoolCreateInfo qi{VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO};
    qi.queryType = VK_QUERY_TYPE_TIMESTAMP;
    qi.queryCount = 2;
    check(vkCreateQueryPool(device(), &qi, nullptr, &f->queries), "vkCreateQueryPool");
    frames_.push_back(std::move(f));
    return frames_.back().get();
}

void VulkanDevice::submit(Frame* frame, const VkSubmitInfo2& info) {
    std::lock_guard<std::mutex> lock(mutex_);
    check(vkQueueSubmit2(queue_, 1, &info, frame->fence), "vkQueueSubmit2");
    frame->serial = ++submitted_;
    inFlight_.push_back(frame);
}

void VulkanDevice::retire(Frame* f) {
    uint64_t t[2] = {0, 0};
    if (vkGetQueryPoolResults(device(), f->queries, 0, 2, sizeof t, t, sizeof(uint64_t), VK_QUERY_RESULT_64_BIT) == VK_SUCCESS)
        *f->gpuMs = double(t[1] - t[0]) * timestampPeriod_ / 1e6;
    for (auto& h : f->handlers) h(*f->gpuMs);
    f->handlers.clear();
    for (UploadChunk* c : f->chunks) {
        c->used = 0;
        freeChunks_.push_back(c);
    }
    f->chunks.clear();
    if (f->acquireSemaphore) {
        freeSemaphores_.push_back(f->acquireSemaphore);
        f->acquireSemaphore = VK_NULL_HANDLE;
    }
    vkResetFences(device(), 1, &f->fence);
    completed_ = std::max(completed_, f->serial);
    freeFrames_.push_back(f);
}

void VulkanDevice::retireFinished() {
    std::lock_guard<std::mutex> lock(mutex_);
    while (!inFlight_.empty() && vkGetFenceStatus(device(), inFlight_.front()->fence) == VK_SUCCESS) {
        retire(inFlight_.front());
        inFlight_.pop_front();
    }
    // Frames finish in submission order (one queue), so everything up to `completed_` is done.
    auto done = std::stable_partition(garbage_.begin(), garbage_.end(), [&](auto& g) { return g.first > completed_; });
    for (auto it = done; it != garbage_.end(); ++it) it->second();
    garbage_.erase(done, garbage_.end());
}

void VulkanDevice::wait(Frame* frame) {
    check(vkWaitForFences(device(), 1, &frame->fence, VK_TRUE, UINT64_MAX), "vkWaitForFences");
    retireFinished();
}

UploadChunk* VulkanDevice::uploadChunk(size_t minimum) {
    std::lock_guard<std::mutex> lock(mutex_);
    for (auto it = freeChunks_.begin(); it != freeChunks_.end(); ++it) {
        if ((*it)->size >= minimum) {
            UploadChunk* c = *it;
            freeChunks_.erase(it);
            return c;
        }
    }
    auto c = std::make_unique<UploadChunk>();
    c->size = std::max<size_t>(minimum, 1 << 20);
    VkBufferCreateInfo info{VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO};
    info.size = c->size;
    info.usage = VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT | VK_BUFFER_USAGE_STORAGE_BUFFER_BIT;
    VmaAllocationCreateInfo alloc{};
    alloc.usage = VMA_MEMORY_USAGE_AUTO;
    alloc.flags = VMA_ALLOCATION_CREATE_HOST_ACCESS_SEQUENTIAL_WRITE_BIT | VMA_ALLOCATION_CREATE_MAPPED_BIT;
    VmaAllocationInfo result{};
    check(vmaCreateBuffer(allocator_, &info, &alloc, &c->buffer, &c->allocation, &result), "vmaCreateBuffer (uploads)");
    c->mapped = static_cast<uint8_t*>(result.pMappedData);
    chunks_.push_back(std::move(c));
    return chunks_.back().get();
}

VkSemaphore VulkanDevice::acquireSemaphore() {
    retireFinished();
    std::lock_guard<std::mutex> lock(mutex_);
    if (!freeSemaphores_.empty()) {
        VkSemaphore s = freeSemaphores_.back();
        freeSemaphores_.pop_back();
        return s;
    }
    VkSemaphoreCreateInfo si{VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO};
    VkSemaphore s;
    check(vkCreateSemaphore(device(), &si, nullptr, &s), "vkCreateSemaphore");
    allSemaphores_.push_back(s);
    return s;
}

void VulkanDevice::deferDestroy(std::function<void()> destroy) {
    std::lock_guard<std::mutex> lock(mutex_);
    // Whatever is being recorded now gets the next serial; free after that one finishes.
    garbage_.emplace_back(submitted_ + 1, std::move(destroy));
}

void VulkanDevice::immediate(const std::function<void(VkCommandBuffer)>& record) {
    Frame* f = beginFrame();
    VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
    begin.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
    check(vkBeginCommandBuffer(f->cmd, &begin), "vkBeginCommandBuffer");
    vkCmdResetQueryPool(f->cmd, f->queries, 0, 2);
    vkCmdWriteTimestamp2(f->cmd, VK_PIPELINE_STAGE_2_TOP_OF_PIPE_BIT, f->queries, 0);
    record(f->cmd);
    vkCmdWriteTimestamp2(f->cmd, VK_PIPELINE_STAGE_2_BOTTOM_OF_PIPE_BIT, f->queries, 1);
    check(vkEndCommandBuffer(f->cmd), "vkEndCommandBuffer");
    VkCommandBufferSubmitInfo cbInfo{VK_STRUCTURE_TYPE_COMMAND_BUFFER_SUBMIT_INFO};
    cbInfo.commandBuffer = f->cmd;
    VkSubmitInfo2 submitInfo{VK_STRUCTURE_TYPE_SUBMIT_INFO_2};
    submitInfo.commandBufferInfoCount = 1;
    submitInfo.pCommandBufferInfos = &cbInfo;
    submit(f, submitInfo);
    wait(f);
}

std::unique_ptr<CommandBuffer> VulkanDevice::commandBuffer() { return std::make_unique<VulkanCommandBuffer>(*this, beginFrame()); }

std::unique_ptr<Surface> VulkanDevice::surface(const SurfaceSource& source, PixelFormat format) {
    if (!source.createVulkanSurface) throw std::runtime_error("No way to create a Vulkan surface for this window");
    VkSurfaceKHR surface = reinterpret_cast<VkSurfaceKHR>(source.createVulkanSurface(instance()));
    if (!surface) throw std::runtime_error("Vulkan surface creation failed");
    return std::make_unique<VulkanSurface>(*this, surface, format);
}

}  // namespace

VkFormat format(PixelFormat f) {
    switch (f) {
        case PixelFormat::Invalid: return VK_FORMAT_UNDEFINED;
        case PixelFormat::BGRA8Unorm: return VK_FORMAT_B8G8R8A8_UNORM;
        case PixelFormat::RGBA8Unorm: return VK_FORMAT_R8G8B8A8_UNORM;
        case PixelFormat::RGBA16Float: return VK_FORMAT_R16G16B16A16_SFLOAT;
        case PixelFormat::RG11B10Float: return VK_FORMAT_B10G11R11_UFLOAT_PACK32;
        case PixelFormat::R16Float: return VK_FORMAT_R16_SFLOAT;
        case PixelFormat::R32Float: return VK_FORMAT_R32_SFLOAT;
        case PixelFormat::RG16Float: return VK_FORMAT_R16G16_SFLOAT;
        case PixelFormat::RG32Float: return VK_FORMAT_R32G32_SFLOAT;
        case PixelFormat::Depth32Float: return VK_FORMAT_D32_SFLOAT;
    }
    return VK_FORMAT_UNDEFINED;
}

NativeDevice nativeDevice(Device& device) {
    auto& d = static_cast<VulkanDevice&>(device);
    return {d.instance(), d.physicalDevice(), d.device(), d.queueFamily(), d.queue(), d.apiVersion()};
}

}  // namespace vk

std::unique_ptr<Device> createVulkanDevice(const std::vector<std::string>& instanceExtensions) {
    return std::make_unique<vk::VulkanDevice>(instanceExtensions);
}

int vulkanValidationMessages() { return vk::validationMessages.load(); }

#if !defined(__APPLE__)
// No autorelease pools outside Apple platforms.
FrameScope::FrameScope() : pool_(nullptr) {}
FrameScope::~FrameScope() {}
#endif

}  // namespace gpu
