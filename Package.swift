// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "pipden",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "pipden",
            dependencies: ["GhosttyKit"],
            path: "Sources/pipden",
            linkerSettings: [
                .linkedLibrary("c++"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("CoreText"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("IOSurface"),
                .linkedFramework("Carbon"),
            ]
        ),
        // Command for controlling the app from outside. Shells inside the app have it in PATH.
        .executableTarget(name: "pipden-cli", path: "Sources/pipden-cli"),
        // The engine we build ourselves. Build it with scripts/engine.sh.
        .binaryTarget(name: "GhosttyKit", path: "vendor/ghostty/macos/GhosttyKit.xcframework"),
    ],
    swiftLanguageModes: [.v5]
)
