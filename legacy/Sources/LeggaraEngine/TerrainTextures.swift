import Foundation
import ImageIO
import Metal
import simd

/// Photographed terrain materials from `resources/textures/landscape`, uploaded into the same
/// texture arrays the procedural generator fills (see Materials.metal for the layout):
///   albedo  rgb = color (sRGB), a = ambient occlusion
///   surface xy  = normal (DirectX convention: green points down the image, which matches the
///                 shader's texture axes), z = roughness, w = height (displacement)
/// Layers without a texture here (dirt) keep their procedural version, and if the folder is
/// missing the whole terrain falls back to procedural materials.
enum TerrainTextures {
    /// Array layer → folder and file prefix of its texture set.
    static let sets: [(layer: Int, folder: String, prefix: String)] = [
        (0, "Grass", "Grass001_1K-JPG"),
        (1, "Cliff", "Rock030_1K-JPG"),
        (2, "DrySand", "Ground097_1K-JPG"),
        (4, "Snow", "Snow010A_1K-JPG"),
        (5, "WetSand", "Ground094C_1K-JPG"),
    ]

    /// Layers recolored so their average color matches another layer's, times a brightness factor
    /// (in linear light). The wet sand photo is a greyer sand than the dry one; matching it to the
    /// dry sand, a bit darker, makes the waterline read as the same beach getting wet.
    /// (Sets are loaded in order, so the source layer must come earlier in `sets`.)
    static let colorMatch: [Int: (source: Int, brightness: Float)] = [
        5: (source: 2, brightness: 0.6),
    ]

    /// The textures aren't bundled (SwiftPM only bundles files inside the target folder), so look
    /// for them in the working directory first, then next to this source file's project.
    static func directory() -> URL? {
        let relative = "resources/textures/landscape"
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let candidates = [URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(relative),
                          projectRoot.appendingPathComponent(relative)]
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Copies every texture set it finds into the arrays (mip level 0). Returns the layers filled.
    static func upload(albedo: MTLTexture, surface: MTLTexture, device: MTLDevice,
                       blit: MTLBlitCommandEncoder) -> [Int] {
        guard let dir = directory() else {
            print("Terrain textures not found, using procedural materials")
            return []
        }
        let size = albedo.width
        var filled: [Int] = []
        var means: [Int: SIMD3<Float>] = [:]   // average linear color of each loaded layer
        for set in sets {
            let base = dir.appendingPathComponent(set.folder)
            func file(_ map: String) -> URL { base.appendingPathComponent("\(set.prefix)_\(map).jpg") }
            guard let loadedColor = rgba(file("Color"), size: size),
                  let normal = rgba(file("NormalDX"), size: size),
                  let rough = gray(file("Roughness"), size: size),
                  let height = gray(file("Displacement"), size: size) else {
                print("Terrain texture set \(set.folder) incomplete, keeping the procedural one")
                continue
            }
            let ao = gray(file("AmbientOcclusion"), size: size)   // optional
            let texels = size * size
            var color = loadedColor
            let mean = averageLinear(color, texels: texels)
            means[set.layer] = mean
            if let match = colorMatch[set.layer], let target = means[match.source] {
                let scale = target * match.brightness / simd_max(mean, SIMD3<Float>(repeating: 1e-4))
                recolor(&color, texels: texels, scale: scale)
            }
            var albedoBytes = [UInt8](repeating: 255, count: texels * 4)
            var surfaceBytes = [UInt8](repeating: 0, count: texels * 4)
            for i in 0..<texels {
                albedoBytes[i * 4 + 0] = color[i * 4 + 0]
                albedoBytes[i * 4 + 1] = color[i * 4 + 1]
                albedoBytes[i * 4 + 2] = color[i * 4 + 2]
                albedoBytes[i * 4 + 3] = ao?[i] ?? 255
                surfaceBytes[i * 4 + 0] = normal[i * 4 + 0]
                surfaceBytes[i * 4 + 1] = normal[i * 4 + 1]
                surfaceBytes[i * 4 + 2] = rough[i]
                surfaceBytes[i * 4 + 3] = height[i]
            }
            for (bytes, texture) in [(albedoBytes, albedo), (surfaceBytes, surface)] {
                guard let buffer = device.makeBuffer(bytes: bytes, length: bytes.count, options: .storageModeShared) else { continue }
                blit.copy(from: buffer, sourceOffset: 0, sourceBytesPerRow: size * 4, sourceBytesPerImage: texels * 4,
                          sourceSize: MTLSize(width: size, height: size, depth: 1),
                          to: texture, destinationSlice: set.layer, destinationLevel: 0,
                          destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
            }
            filled.append(set.layer)
        }
        print("Terrain textures loaded: \(filled.map { l in sets.first { $0.layer == l }!.folder }.joined(separator: ", "))")
        return filled
    }

    private static func toLinear(_ v: UInt8) -> Float {
        let c = Float(v) / 255
        return c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4)
    }

    private static func toSRGB(_ c: Float) -> UInt8 {
        let c = min(max(c, 0), 1)
        let s = c <= 0.0031308 ? c * 12.92 : 1.055 * powf(c, 1 / 2.4) - 0.055
        return UInt8((s * 255).rounded())
    }

    private static func averageLinear(_ rgba: [UInt8], texels: Int) -> SIMD3<Float> {
        let lut = (0..<256).map { toLinear(UInt8($0)) }
        var sum = SIMD3<Double>(repeating: 0)
        for i in 0..<texels {
            sum += SIMD3<Double>(Double(lut[Int(rgba[i * 4])]), Double(lut[Int(rgba[i * 4 + 1])]), Double(lut[Int(rgba[i * 4 + 2])]))
        }
        return SIMD3<Float>(sum / Double(texels))
    }

    /// Multiplies each channel (in linear light) by `scale`, keeping the texture's own detail.
    private static func recolor(_ rgba: inout [UInt8], texels: Int, scale: SIMD3<Float>) {
        let lut = (0..<256).map { toLinear(UInt8($0)) }
        for i in 0..<texels {
            for c in 0..<3 { rgba[i * 4 + c] = toSRGB(lut[Int(rgba[i * 4 + c])] * scale[c]) }
        }
    }

    private static func image(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// RGBA8, resized to `size`. Drawn in sRGB, the files' own color space, so values aren't converted.
    private static func rgba(_ url: URL, size: Int) -> [UInt8]? {
        guard let img = image(url), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        let ok = bytes.withUnsafeMutableBytes { ptr -> Bool in
            guard let ctx = CGContext(data: ptr.baseAddress, width: size, height: size, bitsPerComponent: 8,
                                      bytesPerRow: size * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: size, height: size))
            return true
        }
        return ok ? bytes : nil
    }

    /// One channel, resized to `size`. Drawn in the files' gray gamma 2.2 space, so values aren't converted.
    private static func gray(_ url: URL, size: Int) -> [UInt8]? {
        guard let img = image(url), let space = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2) else { return nil }
        var bytes = [UInt8](repeating: 0, count: size * size)
        let ok = bytes.withUnsafeMutableBytes { ptr -> Bool in
            guard let ctx = CGContext(data: ptr.baseAddress, width: size, height: size, bitsPerComponent: 8,
                                      bytesPerRow: size, space: space,
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: size, height: size))
            return true
        }
        return ok ? bytes : nil
    }
}
