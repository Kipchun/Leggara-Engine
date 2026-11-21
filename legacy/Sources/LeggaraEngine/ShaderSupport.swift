import Metal

/// The samplers every shader can use, always bound at the same slots in every stage. Slang can't
/// declare samplers inside a shader the way MSL's `constexpr sampler` does, so the app creates
/// them and binds the whole table with every encoder. Must match the declarations in
/// Shaders/_Common.slang.
enum SamplerTable {
    /// Slot order: linearClamp, linearRepeat, skySampler (u repeat, v clamp), shadowCompare,
    /// anisoRepeat (mipmapped, 4× anisotropic), anisoClamp.
    static func make(_ device: MTLDevice) -> [MTLSamplerState] {
        func sampler(_ configure: (MTLSamplerDescriptor) -> Void) -> MTLSamplerState {
            let d = MTLSamplerDescriptor()
            d.minFilter = .linear
            d.magFilter = .linear
            configure(d)
            return device.makeSamplerState(descriptor: d)!
        }
        return [
            sampler { $0.sAddressMode = .clampToEdge; $0.tAddressMode = .clampToEdge; $0.rAddressMode = .clampToEdge },
            sampler { $0.sAddressMode = .repeat; $0.tAddressMode = .repeat; $0.rAddressMode = .repeat },
            sampler { $0.sAddressMode = .repeat; $0.tAddressMode = .clampToEdge; $0.rAddressMode = .clampToEdge },
            sampler { $0.sAddressMode = .clampToEdge; $0.tAddressMode = .clampToEdge; $0.compareFunction = .lessEqual },
            sampler { $0.sAddressMode = .repeat; $0.tAddressMode = .repeat; $0.mipFilter = .linear; $0.maxAnisotropy = 4 },
            sampler { $0.sAddressMode = .clampToEdge; $0.tAddressMode = .clampToEdge; $0.mipFilter = .linear; $0.maxAnisotropy = 4 },
        ]
    }

    private static var cache: [ObjectIdentifier: [MTLSamplerState]] = [:]
    static func shared(_ device: MTLDevice) -> [MTLSamplerState] {
        let key = ObjectIdentifier(device)
        if let table = cache[key] { return table }
        let table = make(device)
        cache[key] = table
        return table
    }
}

extension MTLCommandBuffer {
    /// A compute encoder with the sampler table bound.
    func computeEncoder() -> MTLComputeCommandEncoder? {
        guard let enc = makeComputeCommandEncoder() else { return nil }
        let table = SamplerTable.shared(device)
        enc.setSamplerStates(table, range: 0..<table.count)
        return enc
    }

    /// A render encoder with the sampler table bound in the vertex and fragment stages.
    func renderEncoder(descriptor: MTLRenderPassDescriptor) -> MTLRenderCommandEncoder? {
        guard let enc = makeRenderCommandEncoder(descriptor: descriptor) else { return nil }
        let table = SamplerTable.shared(device)
        enc.setVertexSamplerStates(table, range: 0..<table.count)
        enc.setFragmentSamplerStates(table, range: 0..<table.count)
        return enc
    }
}

extension MTLLibrary {
    /// An entry point by name. Shaders generated from Slang put each entry point in a namespace
    /// of its own name (see Scripts/build_shaders.py), hand-written ones don't.
    func entryPoint(_ name: String) -> MTLFunction? {
        makeFunction(name: name) ?? makeFunction(name: "\(name)::\(name)")
    }
}
