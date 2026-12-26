import Foundation
import PackagePlugin

@main struct LoomRustLibrary: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
        let root = context.package.directory
        let stamp = context.pluginWorkDirectory.appending(["checked"]).string
        #if os(Windows)
        let (executable, arguments) = (Path("C:/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"), ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", root.appending(["Scripts", "build-rust.ps1"]).string, "-Check", "-Stamp", stamp])
        #else
        let (executable, arguments) = (Path("/bin/bash"), [root.appending(["Scripts", "build-rust.sh"]).string, "--check", stamp])
        #endif
        let folder = root.appending(["rust"]).string
        let files = (FileManager.default.enumerator(atPath: folder)?.allObjects as? [String]) ?? []
        let sources = files.filter { !$0.hasPrefix("target/") && ($0.hasSuffix(".rs") || $0.hasSuffix("Cargo.toml") || $0 == "Cargo.lock") }
        return [.buildCommand(
            displayName: "check the Rust library",
            executable: executable,
            arguments: arguments,
            environment: ProcessInfo.processInfo.environment,
            inputFiles: sources.map { Path(folder + "/" + $0) },
            outputFiles: [Path(stamp)]
        )]
    }
}
