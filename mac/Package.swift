// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "OpenAudioRouter",
    platforms: [.macOS("14.2")], // Core Audio process taps
    targets: [
        .target(name: "OARCore"),
        .target(name: "OARBridge"),
        .executableTarget(name: "OpenAudioRouter", dependencies: ["OARCore", "OARBridge"]),
        .executableTarget(name: "oarctl", dependencies: ["OARBridge"]),
        .testTarget(name: "OARCoreTests", dependencies: ["OARCore"]),
    ],
    swiftLanguageModes: [.v5]
)
