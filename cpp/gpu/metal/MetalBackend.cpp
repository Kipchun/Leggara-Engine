// The metal-cpp backend of the GPU layer (gpu/Gpu.h).
//
// metal-cpp follows Objective-C ownership rules: objects from `new…`/`alloc` calls are ours to
// release, everything else is autoreleased and lives until the enclosing autorelease pool
// drains (gpu::FrameScope). Objects kept beyond a frame are retained.

#define NS_PRIVATE_IMPLEMENTATION
#define MTL_PRIVATE_IMPLEMENTATION
#define CA_PRIVATE_IMPLEMENTATION
#include <Foundation/Foundation.hpp>
#include <Metal/Metal.hpp>
#include <QuartzCore/QuartzCore.hpp>

#include <algorithm>
#include <array>
#include <atomic>
#include <fstream>
#include <sstream>
#include <stdexcept>

#include "../Gpu.h"
#include "MetalBackend.h"

namespace gpu {

namespace {

NS::String* nsString(const std::string& s) { return NS::String::string(s.c_str(), NS::UTF8StringEncoding); }

std::string describe(NS::Error* error) {
    if (!error) return "unknown error";
    return error->localizedDescription()->utf8String();
}

MTL::PixelFormat toMetal(PixelFormat f) {
    switch (f) {
        case PixelFormat::Invalid: return MTL::PixelFormatInvalid;
        case PixelFormat::BGRA8Unorm: return MTL::PixelFormatBGRA8Unorm;
        case PixelFormat::RGBA8Unorm: return MTL::PixelFormatRGBA8Unorm;
        case PixelFormat::RGBA16Float: return MTL::PixelFormatRGBA16Float;
        case PixelFormat::RG11B10Float: return MTL::PixelFormatRG11B10Float;
        case PixelFormat::R16Float: return MTL::PixelFormatR16Float;
        case PixelFormat::R32Float: return MTL::PixelFormatR32Float;
        case PixelFormat::RG16Float: return MTL::PixelFormatRG16Float;
        case PixelFormat::RG32Float: return MTL::PixelFormatRG32Float;
        case PixelFormat::Depth32Float: return MTL::PixelFormatDepth32Float;
    }
    return MTL::PixelFormatInvalid;
}

MTL::BlendFactor toMetal(BlendFactor f) {
    switch (f) {
        case BlendFactor::Zero: return MTL::BlendFactorZero;
        case BlendFactor::One: return MTL::BlendFactorOne;
        case BlendFactor::SourceAlpha: return MTL::BlendFactorSourceAlpha;
        case BlendFactor::OneMinusSourceAlpha: return MTL::BlendFactorOneMinusSourceAlpha;
    }
    return MTL::BlendFactorOne;
}

MTL::CompareFunction toMetal(CompareFunction f) {
    switch (f) {
        case CompareFunction::Never: return MTL::CompareFunctionNever;
        case CompareFunction::Less: return MTL::CompareFunctionLess;
        case CompareFunction::LessEqual: return MTL::CompareFunctionLessEqual;
        case CompareFunction::Equal: return MTL::CompareFunctionEqual;
        case CompareFunction::Greater: return MTL::CompareFunctionGreater;
        case CompareFunction::GreaterEqual: return MTL::CompareFunctionGreaterEqual;
        case CompareFunction::Always: return MTL::CompareFunctionAlways;
    }
    return MTL::CompareFunctionAlways;
}

MTL::LoadAction toMetal(LoadAction a) {
    switch (a) {
        case LoadAction::DontCare: return MTL::LoadActionDontCare;
        case LoadAction::Load: return MTL::LoadActionLoad;
        case LoadAction::Clear: return MTL::LoadActionClear;
    }
    return MTL::LoadActionDontCare;
}

MTL::PrimitiveType toMetal(Primitive p) {
    return p == Primitive::TriangleStrip ? MTL::PrimitiveTypeTriangleStrip : MTL::PrimitiveTypeTriangle;
}

MTL::StoreAction toMetal(StoreAction a) {
    return a == StoreAction::Store ? MTL::StoreActionStore : MTL::StoreActionDontCare;
}

// ---------------------------------------------------------------------------
// The sampler table. Slang can't declare samplers inside a shader the way MSL's
// `constexpr sampler` does, so the app creates them and binds the whole table with every
// encoder, at the same slots in every stage. Must match Shaders/_Common.slang (s0–s5).
// Slot order: linearClamp, linearRepeat, skySampler (u repeat, v clamp), shadowCompare,
// anisoRepeat (mipmapped, 4× anisotropic), anisoClamp.
// ---------------------------------------------------------------------------

constexpr int kSamplerCount = 6;

std::array<MTL::SamplerState*, kSamplerCount> makeSamplerTable(MTL::Device* device) {
    auto sampler = [device](auto configure) {
        MTL::SamplerDescriptor* d = MTL::SamplerDescriptor::alloc()->init();
        d->setMinFilter(MTL::SamplerMinMagFilterLinear);
        d->setMagFilter(MTL::SamplerMinMagFilterLinear);
        configure(d);
        MTL::SamplerState* s = device->newSamplerState(d);
        d->release();
        return s;
    };
    constexpr auto clamp = MTL::SamplerAddressModeClampToEdge;
    constexpr auto repeat = MTL::SamplerAddressModeRepeat;
    return {
        sampler([&](MTL::SamplerDescriptor* d) { d->setSAddressMode(clamp); d->setTAddressMode(clamp); d->setRAddressMode(clamp); }),
        sampler([&](MTL::SamplerDescriptor* d) { d->setSAddressMode(repeat); d->setTAddressMode(repeat); d->setRAddressMode(repeat); }),
        sampler([&](MTL::SamplerDescriptor* d) { d->setSAddressMode(repeat); d->setTAddressMode(clamp); d->setRAddressMode(clamp); }),
        sampler([&](MTL::SamplerDescriptor* d) {
            d->setSAddressMode(clamp); d->setTAddressMode(clamp);
            d->setCompareFunction(MTL::CompareFunctionLessEqual);
        }),
        sampler([&](MTL::SamplerDescriptor* d) {
            d->setSAddressMode(repeat); d->setTAddressMode(repeat);
            d->setMipFilter(MTL::SamplerMipFilterLinear); d->setMaxAnisotropy(4);
        }),
        sampler([&](MTL::SamplerDescriptor* d) {
            d->setSAddressMode(clamp); d->setTAddressMode(clamp);
            d->setMipFilter(MTL::SamplerMipFilterLinear); d->setMaxAnisotropy(4);
        }),
    };
}

// ---------------------------------------------------------------------------
// Resources
// ---------------------------------------------------------------------------

class MetalTexture final : public Texture {
public:
    /// Takes ownership of one reference to `texture`.
    MetalTexture(const TextureDesc& desc, MTL::Texture* texture) : Texture(desc), texture_(texture) {}
    ~MetalTexture() override { texture_->release(); }

    void read(void* destination, size_t bytesPerRow) const override {
        texture_->getBytes(destination, bytesPerRow, MTL::Region::Make2D(0, 0, width(), height()), 0);
    }
    void write(const void* source, size_t bytesPerRow) override {
        texture_->replaceRegion(MTL::Region::Make2D(0, 0, width(), height()), 0, source, bytesPerRow);
    }
    MTL::Texture* metal() const { return texture_; }

private:
    MTL::Texture* texture_;
};

MTL::Texture* metal(const Texture* t) { return t ? static_cast<const MetalTexture*>(t)->metal() : nullptr; }

class MetalBuffer final : public Buffer {
public:
    MetalBuffer(MTL::Buffer* buffer, bool shared) : Buffer(buffer->length()), buffer_(buffer), shared_(shared) {}
    ~MetalBuffer() override { buffer_->release(); }
    void* contents() override { return shared_ ? buffer_->contents() : nullptr; }
    MTL::Buffer* metal() const { return buffer_; }

private:
    MTL::Buffer* buffer_;
    bool shared_;
};

MTL::Buffer* metal(const Buffer* b) { return b ? static_cast<const MetalBuffer*>(b)->metal() : nullptr; }

class MetalLibrary final : public Library {
public:
    explicit MetalLibrary(MTL::Library* library) : library_(library) {}
    ~MetalLibrary() override { library_->release(); }

    /// An entry point by name. Shaders generated from Slang put each entry point in a namespace
    /// of its own name (see Scripts/build_shaders.py), hand-written ones don't. Caller releases.
    MTL::Function* entryPoint(const std::string& name) const {
        if (MTL::Function* f = library_->newFunction(nsString(name))) return f;
        if (MTL::Function* f = library_->newFunction(nsString(name + "::" + name))) return f;
        throw std::runtime_error("Missing shader entry point " + name);
    }

private:
    MTL::Library* library_;
};

class MetalComputePipeline final : public ComputePipeline {
public:
    explicit MetalComputePipeline(MTL::ComputePipelineState* state) : state_(state) {}
    ~MetalComputePipeline() override { state_->release(); }
    MTL::ComputePipelineState* state() const { return state_; }

private:
    MTL::ComputePipelineState* state_;
};

class MetalRenderPipeline final : public RenderPipeline {
public:
    MetalRenderPipeline(MTL::RenderPipelineState* state, MTL::DepthStencilState* depth)
        : state_(state), depth_(depth) {}
    ~MetalRenderPipeline() override {
        state_->release();
        if (depth_) depth_->release();
    }
    MTL::RenderPipelineState* state() const { return state_; }
    MTL::DepthStencilState* depth() const { return depth_; }

private:
    MTL::RenderPipelineState* state_;
    MTL::DepthStencilState* depth_;
};

// ---------------------------------------------------------------------------
// Encoders and command buffers
// ---------------------------------------------------------------------------

class MetalComputeEncoder final : public ComputeEncoder {
public:
    MetalComputeEncoder(MTL::ComputeCommandEncoder* encoder, const std::array<MTL::SamplerState*, kSamplerCount>& samplers)
        : encoder_(encoder) {
        encoder_->retain();
        encoder_->setSamplerStates(samplers.data(), NS::Range(0, kSamplerCount));
    }
    ~MetalComputeEncoder() override {
        end();
        encoder_->release();
    }
    void setPipeline(const ComputePipeline& pipeline) override {
        encoder_->setComputePipelineState(static_cast<const MetalComputePipeline&>(pipeline).state());
    }
    void setTexture(uint32_t slot, const Texture* texture) override { encoder_->setTexture(metal(texture), slot); }
    void setBuffer(uint32_t slot, const Buffer* buffer, size_t offset) override {
        encoder_->setBuffer(metal(buffer), offset, slot);
    }
    void setBytes(uint32_t slot, const void* data, size_t size) override { encoder_->setBytes(data, size, slot); }
    void dispatchThreads(uint32_t w, uint32_t h, uint32_t d, uint32_t gw, uint32_t gh, uint32_t gd) override {
        encoder_->dispatchThreads(MTL::Size(w, h, d), MTL::Size(gw, gh, gd));
    }
    void dispatchGroups(uint32_t x, uint32_t y, uint32_t z, uint32_t gw, uint32_t gh, uint32_t gd) override {
        encoder_->dispatchThreadgroups(MTL::Size(x, y, z), MTL::Size(gw, gh, gd));
    }
    void end() override {
        if (!ended_) encoder_->endEncoding();
        ended_ = true;
    }

private:
    MTL::ComputeCommandEncoder* encoder_;
    bool ended_ = false;
};

class MetalRenderEncoder final : public RenderEncoder {
public:
    MetalRenderEncoder(MTL::RenderCommandEncoder* encoder, const std::array<MTL::SamplerState*, kSamplerCount>& samplers)
        : encoder_(encoder) {
        encoder_->retain();
        encoder_->setVertexSamplerStates(samplers.data(), NS::Range(0, kSamplerCount));
        encoder_->setFragmentSamplerStates(samplers.data(), NS::Range(0, kSamplerCount));
    }
    ~MetalRenderEncoder() override {
        end();
        encoder_->release();
    }
    void setPipeline(const RenderPipeline& pipeline) override {
        const auto& p = static_cast<const MetalRenderPipeline&>(pipeline);
        encoder_->setRenderPipelineState(p.state());
        if (p.depth()) encoder_->setDepthStencilState(p.depth());
    }
    void setTexture(Stage stage, uint32_t slot, const Texture* texture) override {
        if (stage == Stage::Vertex) encoder_->setVertexTexture(metal(texture), slot);
        else encoder_->setFragmentTexture(metal(texture), slot);
    }
    void setBuffer(Stage stage, uint32_t slot, const Buffer* buffer, size_t offset) override {
        if (stage == Stage::Vertex) encoder_->setVertexBuffer(metal(buffer), offset, slot);
        else encoder_->setFragmentBuffer(metal(buffer), offset, slot);
    }
    void setBytes(Stage stage, uint32_t slot, const void* data, size_t size) override {
        if (stage == Stage::Vertex) encoder_->setVertexBytes(data, size, slot);
        else encoder_->setFragmentBytes(data, size, slot);
    }
    void setDepthBias(float bias, float slopeScale, float clamp) override {
        encoder_->setDepthBias(bias, slopeScale, clamp);
    }
    void draw(uint32_t vertexCount, uint32_t instanceCount, uint32_t firstVertex, Primitive primitive) override {
        encoder_->drawPrimitives(toMetal(primitive), NS::UInteger(firstVertex), NS::UInteger(vertexCount),
                                 NS::UInteger(instanceCount));
    }
    void drawIndexed(const Buffer& indices, uint32_t indexCount, uint32_t instanceCount) override {
        encoder_->drawIndexedPrimitives(MTL::PrimitiveTypeTriangle, NS::UInteger(indexCount), MTL::IndexTypeUInt32,
                                        metal(&indices), 0, NS::UInteger(instanceCount));
    }
    void drawIndirect(const Buffer& arguments, size_t offset, Primitive primitive) override {
        encoder_->drawPrimitives(toMetal(primitive), metal(&arguments), offset);
    }
    void drawIndexedIndirect(const Buffer& indices, const Buffer& arguments, size_t offset) override {
        encoder_->drawIndexedPrimitives(MTL::PrimitiveTypeTriangle, MTL::IndexTypeUInt32, metal(&indices), 0,
                                        metal(&arguments), offset);
    }
    void end() override {
        if (!ended_) encoder_->endEncoding();
        ended_ = true;
    }
    void* native() override { return encoder_; }

private:
    MTL::RenderCommandEncoder* encoder_;
    bool ended_ = false;
};

class MetalCopyEncoder final : public CopyEncoder {
public:
    explicit MetalCopyEncoder(MTL::BlitCommandEncoder* encoder) : encoder_(encoder) { encoder_->retain(); }
    ~MetalCopyEncoder() override {
        end();
        encoder_->release();
    }
    void fill(Buffer& buffer, size_t offset, size_t size, uint8_t value) override {
        encoder_->fillBuffer(metal(&buffer), NS::Range(offset, size), value);
    }
    void copy(const Buffer& source, size_t sourceOffset, Buffer& destination, size_t destinationOffset,
              size_t size) override {
        encoder_->copyFromBuffer(metal(&source), sourceOffset, metal(&destination), destinationOffset, size);
    }
    void copy(const Buffer& source, size_t sourceOffset, size_t bytesPerRow, Texture& destination, uint32_t slice,
              uint32_t level) override {
        uint32_t w = std::max(destination.width() >> level, 1u), h = std::max(destination.height() >> level, 1u);
        encoder_->copyFromBuffer(metal(&source), sourceOffset, bytesPerRow, bytesPerRow * h, MTL::Size(w, h, 1),
                                 metal(&destination), slice, level, MTL::Origin(0, 0, 0));
    }
    void generateMipmaps(Texture& texture) override { encoder_->generateMipmaps(metal(&texture)); }
    void end() override {
        if (!ended_) encoder_->endEncoding();
        ended_ = true;
    }

private:
    MTL::BlitCommandEncoder* encoder_;
    bool ended_ = false;
};

class MetalDrawable final : public Drawable {
public:
    MetalDrawable(CA::MetalDrawable* drawable, PixelFormat format)
        : drawable_(drawable),
          texture_(TextureDesc{uint32_t(drawable->texture()->width()), uint32_t(drawable->texture()->height()), format,
                               RenderTarget, Memory::Private, "drawable"},
                   drawable->texture()->retain()) {
        drawable_->retain();
    }
    ~MetalDrawable() override { drawable_->release(); }
    Texture& texture() override { return texture_; }
    CA::MetalDrawable* metal() const { return drawable_; }

private:
    CA::MetalDrawable* drawable_;
    MetalTexture texture_;
};

class MetalCommandBuffer final : public CommandBuffer {
public:
    MetalCommandBuffer(MTL::CommandBuffer* buffer, const std::array<MTL::SamplerState*, kSamplerCount>& samplers)
        : buffer_(buffer), samplers_(samplers) {
        buffer_->retain();
    }
    ~MetalCommandBuffer() override { buffer_->release(); }

    std::unique_ptr<ComputeEncoder> computeEncoder() override {
        return std::make_unique<MetalComputeEncoder>(buffer_->computeCommandEncoder(), samplers_);
    }

    std::unique_ptr<RenderEncoder> renderEncoder(const RenderPassDesc& pass) override {
        MTL::RenderPassDescriptor* d = MTL::RenderPassDescriptor::renderPassDescriptor();
        for (int i = 0; i < RenderPipelineDesc::maxColorTargets; i++) {
            const ColorAttachment& c = pass.colors[i];
            if (!c.texture) continue;
            MTL::RenderPassColorAttachmentDescriptor* a = d->colorAttachments()->object(i);
            a->setTexture(metal(c.texture));
            a->setLoadAction(toMetal(c.load));
            a->setStoreAction(toMetal(c.store));
            a->setClearColor(MTL::ClearColor(c.clear[0], c.clear[1], c.clear[2], c.clear[3]));
            a->setSlice(c.slice);
        }
        if (pass.depth.texture) {
            MTL::RenderPassDepthAttachmentDescriptor* a = d->depthAttachment();
            a->setTexture(metal(pass.depth.texture));
            a->setLoadAction(toMetal(pass.depth.load));
            a->setStoreAction(toMetal(pass.depth.store));
            a->setClearDepth(pass.depth.clear);
            a->setSlice(pass.depth.slice);
        }
        return std::make_unique<MetalRenderEncoder>(buffer_->renderCommandEncoder(d), samplers_);
    }

    std::unique_ptr<CopyEncoder> copyEncoder() override {
        return std::make_unique<MetalCopyEncoder>(buffer_->blitCommandEncoder());
    }

    void present(Drawable& drawable) override {
        buffer_->presentDrawable(static_cast<MetalDrawable&>(drawable).metal());
    }

    void onCompleted(std::function<void(double)> handler) override {
        buffer_->addCompletedHandler([handler](MTL::CommandBuffer* cb) {
            handler((cb->GPUEndTime() - cb->GPUStartTime()) * 1000.0);
        });
    }

    void commit() override { buffer_->commit(); }
    void waitUntilCompleted() override { buffer_->waitUntilCompleted(); }
    double gpuMilliseconds() const override { return (buffer_->GPUEndTime() - buffer_->GPUStartTime()) * 1000.0; }
    void* native() override { return buffer_; }

private:
    MTL::CommandBuffer* buffer_;
    const std::array<MTL::SamplerState*, kSamplerCount>& samplers_;
};

class MetalSurface final : public Surface {
public:
    MetalSurface(CA::MetalLayer* layer, MTL::Device* device, PixelFormat format) : layer_(layer), format_(format) {
        layer_->retain();
        layer_->setDevice(device);
        layer_->setPixelFormat(toMetal(format));
        layer_->setFramebufferOnly(true);
    }
    ~MetalSurface() override { layer_->release(); }

    void resize(uint32_t width, uint32_t height) override {
        CGSize size = layer_->drawableSize();
        if (uint32_t(size.width) != width || uint32_t(size.height) != height)
            layer_->setDrawableSize(CGSizeMake(width, height));
    }
    PixelFormat format() const override { return format_; }
    std::unique_ptr<Drawable> nextDrawable() override {
        CA::MetalDrawable* d = layer_->nextDrawable();
        if (!d) return nullptr;
        return std::make_unique<MetalDrawable>(d, format_);
    }

private:
    CA::MetalLayer* layer_;
    PixelFormat format_;
};

// ---------------------------------------------------------------------------
// Device
// ---------------------------------------------------------------------------

class MetalDevice final : public Device {
public:
    explicit MetalDevice(MTL::Device* device)
        : device_(device), queue_(device->newCommandQueue()), samplers_(makeSamplerTable(device)) {}
    ~MetalDevice() override {
        for (MTL::SamplerState* s : samplers_) s->release();
        queue_->release();
        device_->release();
    }

    std::string name() const override { return device_->name()->utf8String(); }

    void setShaderDirectory(const std::string& directory) override { shaderDirectory_ = directory; }

    std::unique_ptr<Library> loadLibrary(const std::string& name) override {
        std::string path = shaderDirectory_ + "/" + name + ".metal";
        std::ifstream file(path);
        if (!file) throw std::runtime_error("Missing " + path);
        std::stringstream source;
        source << file.rdbuf();
        // Compiled from source at runtime: the offline Metal compiler isn't needed. Default
        // options, as the Swift app uses (`options: nil`), so both compile the same way.
        NS::Error* error = nullptr;
        MTL::Library* library = device_->newLibrary(nsString(source.str()), nullptr, &error);
        if (!library) throw std::runtime_error(name + ".metal: " + describe(error));
        return std::make_unique<MetalLibrary>(library);
    }

    std::unique_ptr<ComputePipeline> computePipeline(const Library& library, const std::string& entry) override {
        MTL::Function* function = static_cast<const MetalLibrary&>(library).entryPoint(entry);
        NS::Error* error = nullptr;
        MTL::ComputePipelineState* state = device_->newComputePipelineState(function, &error);
        function->release();
        if (!state) throw std::runtime_error(entry + ": " + describe(error));
        return std::make_unique<MetalComputePipeline>(state);
    }

    std::unique_ptr<RenderPipeline> renderPipeline(const RenderPipelineDesc& desc) override {
        const auto& library = static_cast<const MetalLibrary&>(*desc.library);
        MTL::RenderPipelineDescriptor* d = MTL::RenderPipelineDescriptor::alloc()->init();
        MTL::Function* vertex = library.entryPoint(desc.vertex);
        MTL::Function* fragment = desc.fragment.empty() ? nullptr : library.entryPoint(desc.fragment);
        d->setVertexFunction(vertex);
        d->setFragmentFunction(fragment);
        if (desc.label) d->setLabel(nsString(desc.label));
        for (int i = 0; i < RenderPipelineDesc::maxColorTargets; i++) {
            if (desc.colors[i] == PixelFormat::Invalid) continue;
            MTL::RenderPipelineColorAttachmentDescriptor* a = d->colorAttachments()->object(i);
            a->setPixelFormat(toMetal(desc.colors[i]));
            if (desc.blend[i].enabled) {
                a->setBlendingEnabled(true);
                a->setRgbBlendOperation(MTL::BlendOperationAdd);
                a->setAlphaBlendOperation(MTL::BlendOperationAdd);
                a->setSourceRGBBlendFactor(toMetal(desc.blend[i].source));
                a->setDestinationRGBBlendFactor(toMetal(desc.blend[i].destination));
                a->setSourceAlphaBlendFactor(MTL::BlendFactorZero);
                a->setDestinationAlphaBlendFactor(MTL::BlendFactorOne);
            }
        }
        d->setDepthAttachmentPixelFormat(toMetal(desc.depth));
        NS::Error* error = nullptr;
        MTL::RenderPipelineState* state = device_->newRenderPipelineState(d, &error);
        vertex->release();
        if (fragment) fragment->release();
        d->release();
        if (!state) throw std::runtime_error(desc.vertex + "/" + desc.fragment + ": " + describe(error));

        MTL::DepthStencilState* depth = nullptr;
        if (desc.depth != PixelFormat::Invalid) {
            MTL::DepthStencilDescriptor* dd = MTL::DepthStencilDescriptor::alloc()->init();
            dd->setDepthCompareFunction(toMetal(desc.depthCompare));
            dd->setDepthWriteEnabled(desc.depthWrite);
            depth = device_->newDepthStencilState(dd);
            dd->release();
        }
        return std::make_unique<MetalRenderPipeline>(state, depth);
    }

    std::unique_ptr<Texture> texture(const TextureDesc& desc) override {
        MTL::TextureDescriptor* d = MTL::TextureDescriptor::alloc()->init();
        d->setPixelFormat(toMetal(desc.format));
        d->setWidth(desc.width);
        d->setHeight(desc.height);
        d->setMipmapLevelCount(desc.mipLevels);
        switch (desc.type) {
            case TextureType::Tex2D: d->setTextureType(MTL::TextureType2D); break;
            case TextureType::Tex2DArray:
                d->setTextureType(MTL::TextureType2DArray);
                d->setArrayLength(desc.depth);
                break;
            case TextureType::Tex3D:
                d->setTextureType(MTL::TextureType3D);
                d->setDepth(desc.depth);
                break;
        }
        MTL::TextureUsage usage = 0;
        if (desc.usage & Sampled) usage |= MTL::TextureUsageShaderRead;
        if (desc.usage & Storage) usage |= MTL::TextureUsageShaderWrite;
        if (desc.usage & RenderTarget) usage |= MTL::TextureUsageRenderTarget;
        d->setUsage(usage);
        d->setStorageMode(desc.memory == Memory::Shared ? MTL::StorageModeShared : MTL::StorageModePrivate);
        MTL::Texture* t = device_->newTexture(d);
        d->release();
        if (!t) throw std::runtime_error("Texture creation failed");
        if (desc.label) t->setLabel(nsString(desc.label));
        return std::make_unique<MetalTexture>(desc, t);
    }

    std::unique_ptr<Buffer> buffer(size_t size, Memory memory, const void* initial) override {
        MTL::ResourceOptions options = memory == Memory::Shared ? MTL::ResourceStorageModeShared
                                                                : MTL::ResourceStorageModePrivate;
        MTL::Buffer* b = initial ? device_->newBuffer(initial, size, options) : device_->newBuffer(size, options);
        if (!b) throw std::runtime_error("Buffer creation failed");
        return std::make_unique<MetalBuffer>(b, memory == Memory::Shared);
    }

    std::unique_ptr<CommandBuffer> commandBuffer() override {
        return std::make_unique<MetalCommandBuffer>(queue_->commandBuffer(), samplers_);
    }

    std::unique_ptr<Surface> surface(void* nativeLayer, PixelFormat format) override {
        return std::make_unique<MetalSurface>(static_cast<CA::MetalLayer*>(nativeLayer), device_, format);
    }

    void* native() override { return device_; }

private:
    MTL::Device* device_;
    MTL::CommandQueue* queue_;
    std::array<MTL::SamplerState*, kSamplerCount> samplers_;
    std::string shaderDirectory_ = ".";
};

}  // namespace

std::unique_ptr<Device> createMetalDevice() {
    MTL::Device* device = MTL::CreateSystemDefaultDevice();
    if (!device) return nullptr;
    return std::make_unique<MetalDevice>(device);
}

FrameScope::FrameScope() : pool_(NS::AutoreleasePool::alloc()->init()) {}
FrameScope::~FrameScope() { static_cast<NS::AutoreleasePool*>(pool_)->release(); }

uint32_t bytesPerPixel(PixelFormat format) {
    switch (format) {
        case PixelFormat::BGRA8Unorm:
        case PixelFormat::RGBA8Unorm:
        case PixelFormat::RG11B10Float:
        case PixelFormat::R32Float:
        case PixelFormat::RG16Float:
        case PixelFormat::Depth32Float: return 4;
        case PixelFormat::RG32Float: return 8;
        case PixelFormat::RGBA16Float: return 8;
        case PixelFormat::R16Float: return 2;
        case PixelFormat::Invalid: return 0;
    }
    return 0;
}

// Used by the ImGui glue (MetalImGui.cpp).
MTL::RenderPassDescriptor* metalRenderPass(const RenderPassDesc& pass) {
    MTL::RenderPassDescriptor* d = MTL::RenderPassDescriptor::renderPassDescriptor();
    for (int i = 0; i < RenderPipelineDesc::maxColorTargets; i++) {
        if (!pass.colors[i].texture) continue;
        d->colorAttachments()->object(i)->setTexture(metal(pass.colors[i].texture));
    }
    if (pass.depth.texture) d->depthAttachment()->setTexture(metal(pass.depth.texture));
    return d;
}

}  // namespace gpu
