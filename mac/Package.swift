// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "OpenAudioRouter",
    platforms: [.macOS("14.2")], // Core Audio process taps
    targets: [
        .target(name: "OARCore"),
        .target(name: "OARAudio", dependencies: ["OARCore"]),
        .target(name: "OARBridge"),
        .target(name: "OARUI", dependencies: ["OARCore"]),
        .executableTarget(name: "OpenAudioRouter", dependencies: ["OARCore", "OARAudio", "OARBridge", "OARUI"]),
        .executableTarget(name: "oar-snapshots", dependencies: ["OARCore", "OARUI"]),
        .executableTarget(name: "oarctl", dependencies: ["OARBridge"]),
        .executableTarget(name: "oar-capture-probe"),
        .executableTarget(name: "oar-tone", dependencies: ["OARAudio"]),
        .executableTarget(name: "oar-native-host", dependencies: ["OARBridge"]),
        .testTarget(name: "OARCoreTests", dependencies: ["OARCore"]),
        .testTarget(name: "OARAudioTests", dependencies: ["OARAudio"]),
        .testTarget(name: "OARBridgeTests", dependencies: ["OARBridge"]),
    ],
    swiftLanguageModes: [.v5]
)
