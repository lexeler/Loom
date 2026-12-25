// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LoomCheckBench",
    platforms: [.macOS(.v10_13)],
    dependencies: [.package(name: "Loom", path: "../..")],
    targets: [
        .executableTarget(name: "loom-check-bench", dependencies: [.product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomUI", package: "Loom")], path: "Sources"),
    ]
)
