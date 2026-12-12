// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "OpenAudioRouter",
    platforms: [.macOS("14.2")], // Core Audio process taps
    targets: [
        .target(name: "OARCore"),
        .testTarget(name: "OARCoreTests", dependencies: ["OARCore"]),
    ],
    swiftLanguageModes: [.v5]
)
