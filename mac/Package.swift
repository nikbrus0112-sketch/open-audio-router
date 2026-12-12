// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "OpenAudioRouter",
    platforms: [.macOS("14.2")], // Core Audio process taps
    targets: [
        .target(name: "OARCore"),
        .target(name: "OARBridge"),
        .target(name: "OARUI", dependencies: ["OARCore"]),
        .executableTarget(name: "OpenAudioRouter", dependencies: ["OARCore", "OARBridge", "OARUI"]),
        .executableTarget(name: "oar-snapshots", dependencies: ["OARCore", "OARUI"]),
        .executableTarget(name: "oarctl", dependencies: ["OARBridge"]),
        .executableTarget(name: "oar-capture-probe"),
        .testTarget(name: "OARCoreTests", dependencies: ["OARCore"]),
    ],
    swiftLanguageModes: [.v5]
)
