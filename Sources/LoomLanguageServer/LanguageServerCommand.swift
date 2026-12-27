import CLoomBridge
import Foundation
import LoomCompiler
import LoomCore
import LoomTools

extension LoomLanguageServer {
    package static func serve(_ arguments: [String], host: LoomHostProfile = .current, command: String = "loomc", currentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)) -> Int32 {
        #if LOOM_RUST_LANGUAGE_SERVER
        if ProcessInfo.processInfo.environment["LOOM_SWIFT_LSP"] != "1" { return serveInRust(arguments, host: host, command: command, currentDirectory: currentDirectory) }
        #endif
        do {
            let parsed = try LoomPortableCommandLine.parseSubcommand("lsp", arguments: arguments.filter { $0 != "--stdio" }, allowed: ["--repo", "--profile", "--prelude", "--library", "--trust"], command: command)
            guard parsed.positionals.isEmpty else { throw LoomToolError("wrong number of arguments for \(command) lsp. Run \(command) help.") }
            let env = try LoomPortableCommandLine.resolveEnvironment(parsed, host: host, currentDirectory: currentDirectory)
            LoomHostProfile.current = env.profile
            func path(_ option: String) -> URL? { parsed.values[option].map { URL(fileURLWithPath: $0, relativeTo: currentDirectory).standardizedFileURL } }
            let server = LoomLanguageServer(profile: env.profile, libraries: env.libraries, trust: env.trust, root: env.root, preludeFile: path("--prelude") ?? path("--profile").flatMap(preludeFile))
            return server.run(input: .standardInput, output: .standardOutput)
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            return 2
        }
    }

    #if LOOM_RUST_LANGUAGE_SERVER
    private static func serveInRust(_ arguments: [String], host: LoomHostProfile, command: String, currentDirectory: URL) -> Int32 {
        let tooling = host.tooling, libraries = host.libraries().libraries
        let choices = tooling.completion.stringChoices.mapValues { ["values": $0.values, "detail": $0.detail] as [String: Any] }
        var described: [String: Any] = ["name": host.name, "completion": ["libraryOrder": tooling.completion.libraryOrder, "stringChoices": choices] as [String: Any]]
        described["prelude"] = host.prelude
        described["preludeDocs"] = host.preludeDocs
        described["strings"] = tooling.stringsPath
        described["root"] = tooling.repositoryRoot(from: currentDirectory)?.path
        described["modules"] = Dictionary(uniqueKeysWithValues: LoomHostModules.names.map { ($0, LoomHostModules.text($0) ?? "") })
        if libraries != LoomLibraries.standard.libraries {
            described["libraries"] = libraries.values.sorted { $0.name < $1.name }.compactMap { try? JSONSerialization.jsonObject(with: LoomLibraryManifest.data($0)) }
        }
        guard let launch = try? [UInt8](JSONSerialization.data(withJSONObject: ["arguments": arguments, "command": command, "host": described] as [String: Any])) else { return 1 }
        var code: UInt8 = 1
        return loom_language_server_run(0, launch, launch.count, &code, 1) == LOOM_BRIDGE_DONE ? Int32(code) : 1
    }
    #endif

    private static func preludeFile(in profile: URL) -> URL? {
        guard let data = try? Data(contentsOf: profile.appendingPathComponent(LoomHostProfileFile.fileName)), let file = try? JSONDecoder().decode(LoomHostProfileFile.self, from: data) else { return nil }
        return try? file.prelude.map { try LoomHostProfileFile.resolve($0, in: profile) }
    }
}
