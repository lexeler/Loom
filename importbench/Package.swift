// swift-tools-version: 6.2
import PackageDescription
let package = Package(name: "importbench", targets: [
    .target(name: "LoomPortableSIMD"), .target(name: "LoomSIMD", dependencies: ["LoomPortableSIMD"]), .target(name: "LoomWireBytes"),
    .target(name: "LoomModelPayload", dependencies: ["LoomSIMD", "LoomWireBytes"]), .target(name: "LoomGLTF", dependencies: ["LoomSIMD", "LoomModelPayload", "LoomWireBytes"]),
    .executableTarget(name: "importbench", dependencies: ["LoomGLTF", "LoomModelPayload"], swiftSettings: [.swiftLanguageMode(.v5)])
], swiftLanguageModes: [.v5])
