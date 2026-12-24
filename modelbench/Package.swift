// swift-tools-version: 6.2
import PackageDescription
let package = Package(name: "modelbench", dependencies: [.package(name: "Loom", path: "..")], targets: [
    .executableTarget(name: "modelbench", dependencies: ["Loom3D", "LoomCore", "LoomCompiler", "LoomGLTF"].map { .product(name: $0, package: "Loom") }, swiftSettings: [.swiftLanguageMode(.v5)])
])
