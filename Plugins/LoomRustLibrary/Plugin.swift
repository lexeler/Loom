import Foundation
import PackagePlugin

@main struct LoomRustLibrary: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
        let root = context.package.directory.string
        #if os(Windows)
        let (name, script) = ("loom_bridge.lib", "powershell -File Scripts\\build-rust.ps1")
        #else
        let (name, script) = ("libloom_bridge.a", "bash Scripts/build-rust.sh")
        #endif
        let library = (ProcessInfo.processInfo.environment["LOOM_RUST_LIBRARY"] ?? root + "/rust/target/release") + "/" + name
        return [.prebuildCommand(
            displayName: "check the Rust library",
            executable: try context.tool(named: "loom-rust-check").path,
            arguments: [root, library, script],
            outputFilesDirectory: context.pluginWorkDirectory
        )]
    }
}
