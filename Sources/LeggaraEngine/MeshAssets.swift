import Foundation
import ImageIO
import Metal
import simd

/// Models loaded from glTF files, merged into one vertex and one index buffer. Each file is one
/// entry in `parts`; the renderer draws every part as its own instanced draw over its share of
/// the placed instances.
struct MeshSet {
    /// Must match `MeshVertex` in Vegetation.metal: packed position, packed normal, uv (32 bytes).
    let vertices: MTLBuffer
    let indices: MTLBuffer   // uint32
    let parts: [(indexCount: UInt32, indexStart: UInt32, baseVertex: Int32, texture: Int)]
    /// Color textures (sRGB values, alpha = cut-out), shared between parts that use the same image.
    let textures: [MTLTexture]

    /// Indirect draw arguments for each part (index count, instance count 0, first index, base
    /// vertex, base instance): the layout of an indexed draw, 5 words per part.
    var drawArguments: [UInt32] {
        parts.flatMap { [$0.indexCount, 0, $0.indexStart, UInt32(bitPattern: $0.baseVertex), 0] }
    }
}

enum MeshAssets {
    /// Trees: "Tree low poly lowpoly" by 00amza (CC-BY-4.0), split into its two trees.
    /// The texture is a leaf card (left two thirds) and a bark strip (right third).
    static func loadTrees(device: MTLDevice, queue: MTLCommandQueue) -> MeshSet? {
        load(folder: "resources/mesh/trees/tree", files: ["tree_1.gltf", "tree_2.gltf"], fillGrid: (3, 1),
             what: "Tree meshes", fallback: "procedural trees", device: device, queue: queue)
    }

    /// Grass clumps: "grass" by Georgeous (Sketchfab Standard license), split into one file per clump.
    /// The order is the type index used by `grass_mesh_generate` in Vegetation.metal.
    static let grassFiles = ["grass_green_a", "grass_green_b", "grass_tall", "grass_dry", "grass_seeds",
                             "flowers_yellow", "flowers_blue", "flowers_orange", "reeds"]

    /// The clumps' texture is an atlas of 2 × 4 cells, one per clump.
    static func loadGrass(device: MTLDevice, queue: MTLCommandQueue) -> MeshSet? {
        load(folder: "resources/mesh/grass", files: grassFiles.map { $0 + ".gltf" }, fillGrid: (2, 4),
             what: "Grass meshes", fallback: "procedural grass blades", device: device, queue: queue)
    }

    /// Not bundled (SwiftPM only bundles files inside the target folder): the working directory
    /// first, then the project this source file belongs to.
    static func directory(_ relative: String, containing file: String) -> URL? {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let candidates = [URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(relative),
                          projectRoot.appendingPathComponent(relative)]
        return candidates.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent(file).path) }
    }

    private static func load(folder: String, files: [String], fillGrid: (columns: Int, rows: Int), what: String, fallback: String,
                             device: MTLDevice, queue: MTLCommandQueue) -> MeshSet? {
        guard let dir = directory(folder, containing: files[0]) else {
            print("\(what) not found, using \(fallback)")
            return nil
        }
        var vertices: [Float] = []
        var indices: [UInt32] = []
        var parts: [(indexCount: UInt32, indexStart: UInt32, baseVertex: Int32, texture: Int)] = []
        var textureURLs: [URL] = []
        for file in files {
            guard let mesh = readGLTF(dir.appendingPathComponent(file)), let url = mesh.texture else {
                print("Could not read \(file), using \(fallback)")
                return nil
            }
            if !textureURLs.contains(url) { textureURLs.append(url) }
            parts.append((UInt32(mesh.indices.count), UInt32(indices.count), Int32(vertices.count / 8),
                          textureURLs.firstIndex(of: url)!))
            vertices += mesh.vertices
            indices += mesh.indices
        }
        let textures = textureURLs.compactMap { loadTexture($0, fillGrid: fillGrid, device: device, queue: queue) }
        guard textures.count == textureURLs.count,
              let vb = device.makeBuffer(bytes: vertices, length: vertices.count * 4, options: .storageModeShared),
              let ib = device.makeBuffer(bytes: indices, length: indices.count * 4, options: .storageModeShared) else {
            print("Could not load the textures of \(folder), using \(fallback)")
            return nil
        }
        print("\(what) loaded: \(files.count) models, \(indices.count / 3) triangles")
        return MeshSet(vertices: vb, indices: ib, parts: parts, textures: textures)
    }

    // MARK: - glTF

    /// The first mesh primitive of a glTF file, transformed by its node chain into meters (Y up).
    /// Vertices are interleaved as position (3), normal (3), uv (2).
    private static func readGLTF(_ url: URL) -> (vertices: [Float], indices: [UInt32], texture: URL?)? {
        guard let data = try? Data(contentsOf: url),
              let g = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let buffers = g["buffers"] as? [[String: Any]], let binURI = buffers.first?["uri"] as? String,
              let bin = try? Data(contentsOf: url.deletingLastPathComponent().appendingPathComponent(binURI)),
              let accessors = g["accessors"] as? [[String: Any]], let views = g["bufferViews"] as? [[String: Any]],
              let nodes = g["nodes"] as? [[String: Any]], let meshes = g["meshes"] as? [[String: Any]],
              let scenes = g["scenes"] as? [[String: Any]], let roots = scenes.first?["nodes"] as? [Int] else { return nil }

        // Find the node holding the mesh, with its accumulated transform.
        func local(_ node: [String: Any]) -> float4x4 {
            guard let m = node["matrix"] as? [Double], m.count == 16 else { return matrix_identity_float4x4 }
            let f = m.map(Float.init)
            return float4x4(columns: (SIMD4(f[0], f[1], f[2], f[3]), SIMD4(f[4], f[5], f[6], f[7]),
                                      SIMD4(f[8], f[9], f[10], f[11]), SIMD4(f[12], f[13], f[14], f[15])))
        }
        func find(_ i: Int, _ parent: float4x4) -> (mesh: Int, world: float4x4)? {
            let node = nodes[i]
            let world = parent * local(node)
            if let mesh = node["mesh"] as? Int { return (mesh, world) }
            for c in node["children"] as? [Int] ?? [] { if let hit = find(c, world) { return hit } }
            return nil
        }
        guard let hit = roots.lazy.compactMap({ find($0, matrix_identity_float4x4) }).first,
              let prims = meshes[hit.mesh]["primitives"] as? [[String: Any]], let prim = prims.first,
              let attrs = prim["attributes"] as? [String: Int],
              let posIndex = attrs["POSITION"], let normalIndex = attrs["NORMAL"], let uvIndex = attrs["TEXCOORD_0"],
              let indexAccessor = prim["indices"] as? Int else { return nil }

        // Float data of an accessor (little-endian; strided or tightly packed).
        func floats(_ a: Int, _ width: Int) -> [Float]? {
            let acc = accessors[a]
            guard let count = acc["count"] as? Int, acc["componentType"] as? Int == 5126 else { return nil }
            let view = views[acc["bufferView"] as? Int ?? 0]
            let start = (view["byteOffset"] as? Int ?? 0) + (acc["byteOffset"] as? Int ?? 0)
            let stride = view["byteStride"] as? Int ?? width * 4
            var out = [Float](repeating: 0, count: count * width)
            bin.withUnsafeBytes { raw in
                for i in 0..<count { for c in 0..<width {
                    out[i * width + c] = raw.loadUnaligned(fromByteOffset: start + i * stride + c * 4, as: Float.self)
                } }
            }
            return out
        }
        func indexList(_ a: Int) -> [UInt32]? {
            let acc = accessors[a]
            guard let count = acc["count"] as? Int, let type = acc["componentType"] as? Int else { return nil }
            let view = views[acc["bufferView"] as? Int ?? 0]
            let start = (view["byteOffset"] as? Int ?? 0) + (acc["byteOffset"] as? Int ?? 0)
            return bin.withUnsafeBytes { raw in
                (0..<count).map { i -> UInt32 in
                    switch type {
                    case 5125: return raw.loadUnaligned(fromByteOffset: start + i * 4, as: UInt32.self)
                    case 5123: return UInt32(raw.loadUnaligned(fromByteOffset: start + i * 2, as: UInt16.self))
                    default: return UInt32(raw[start + i])
                    }
                }
            }
        }
        guard let pos = floats(posIndex, 3), let nrm = floats(normalIndex, 3), let uv = floats(uvIndex, 2),
              let idx = indexList(indexAccessor) else { return nil }

        let m = hit.world
        let normalMatrix = simd_float3x3(SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z),
                                         SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                                         SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z)).inverse.transpose
        let count = pos.count / 3
        var vertices = [Float](); vertices.reserveCapacity(count * 8)
        for i in 0..<count {
            let p = m * SIMD4(pos[i * 3], pos[i * 3 + 1], pos[i * 3 + 2], 1)
            let n = simd_normalize(normalMatrix * SIMD3(nrm[i * 3], nrm[i * 3 + 1], nrm[i * 3 + 2]))
            vertices += [p.x, p.y, p.z, n.x, n.y, n.z, uv[i * 2], uv[i * 2 + 1]]
        }

        // Color texture of the primitive's material.
        var texture: URL?
        if let mi = prim["material"] as? Int, let materials = g["materials"] as? [[String: Any]],
           let pbr = materials[mi]["pbrMetallicRoughness"] as? [String: Any],
           let ti = (pbr["baseColorTexture"] as? [String: Any])?["index"] as? Int,
           let textures = g["textures"] as? [[String: Any]], let si = textures[ti]["source"] as? Int,
           let images = g["images"] as? [[String: Any]], let uri = images[si]["uri"] as? String {
            texture = url.deletingLastPathComponent().appendingPathComponent(uri).standardizedFileURL
        }
        return (vertices, idx, texture)
    }

    // MARK: - Texture

    /// RGBA8 (sRGB values) with mipmaps. Colors under the transparent parts are replaced by the
    /// average color of the solid texels in the same cell of `fillGrid` (the texture's atlas
    /// layout), so mipmaps don't blend dark, white or another cell's colors into the cut-out edges.
    private static func loadTexture(_ url: URL, fillGrid: (columns: Int, rows: Int), device: MTLDevice,
                                    queue: MTLCommandQueue) -> MTLTexture? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = px.withUnsafeMutableBytes { ptr -> Bool in
            guard let ctx = CGContext(data: ptr.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        // Undo CoreGraphics' premultiplied alpha, and average the solid texels of each cell.
        func cell(_ i: Int) -> Int {
            min((i % w) * fillGrid.columns / w, fillGrid.columns - 1) + min((i / w) * fillGrid.rows / h, fillGrid.rows - 1) * fillGrid.columns
        }
        let cells = fillGrid.columns * fillGrid.rows
        var sums = [SIMD3<Double>](repeating: .zero, count: cells), counts = [Double](repeating: 0, count: cells)
        for i in 0..<(w * h) {
            let a = Int(px[i * 4 + 3])
            guard a > 0 else { continue }
            for c in 0..<3 { px[i * 4 + c] = UInt8(min(255, Int(px[i * 4 + c]) * 255 / a)) }
            if a > 200 {
                let k = cell(i)
                sums[k] += SIMD3(Double(px[i * 4]), Double(px[i * 4 + 1]), Double(px[i * 4 + 2])); counts[k] += 1
            }
        }
        let fills = (0..<cells).map { counts[$0] > 0 ? sums[$0] / counts[$0] : SIMD3(60, 80, 40) }
        for i in 0..<(w * h) where px[i * 4 + 3] < 128 {
            let fill = fills[cell(i)]
            px[i * 4] = UInt8(fill.x); px[i * 4 + 1] = UInt8(fill.y); px[i * 4 + 2] = UInt8(fill.z)
        }

        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: true)
        desc.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: desc), let cmd = queue.makeCommandBuffer(),
              let blit = cmd.makeBlitCommandEncoder() else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: px, bytesPerRow: w * 4)
        blit.generateMipmaps(for: texture)
        blit.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()
        return texture
    }
}
