// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LeggaraEngine",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "LeggaraEngine",
            resources: [.copy("Terrain.metal"), .copy("Clouds.metal"), .copy("Weather.metal"), .copy("Water.metal"), .copy("Sky.metal"), .copy("Post.metal"), .copy("Materials.metal"), .copy("Vegetation.metal")]
        )
    ]
)
