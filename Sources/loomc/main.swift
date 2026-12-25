#if os(Linux) || os(Windows)
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(ucrt)
import ucrt
#endif
import Foundation
import LoomCore
import LoomFuzz
import LoomLanguageServer
import LoomTools

let arguments = CommandLine.arguments
if arguments.count >= 2 && (arguments[1] == "fuzz" || arguments[1] == "fuzz-run") {
    let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    let repoRoot = LoomPortableCommandLine.option("--repo", in: arguments).map {
        URL(fileURLWithPath: $0, relativeTo: cwd).standardizedFileURL
    } ?? LoomHostProfile.current.tooling.repositoryRoot(from: cwd, levels: 8)
    if arguments[1] == "fuzz" {
        let executable = Bundle.main.executableURL ?? URL(fileURLWithPath: arguments[0], relativeTo: cwd).standardizedFileURL
        let result = LoomFuzzCommand.runFuzz(
            args: arguments,
            executable: executable,
            repositoryRoot: repoRoot,
            screens: { LoomPortableCheck.repositoryScreens(root: $0) },
            log: {
                FileHandle.standardOutput.write(Data(($0 + "\n").utf8))
                fflush(stdout)
            }
        )
        if !result.stderr.isEmpty { FileHandle.standardError.write(Data(result.stderr.utf8)) }
        exit(result.exitCode)
    } else {
        let code = LoomFuzzCommand.runFuzzChild(
            args: arguments,
            repositoryRoot: repoRoot,
            fuzzCorpusDirectory: LoomHostProfile.current.tooling.fuzzCorpusDirectory,
            screens: { LoomPortableCheck.repositoryScreens(root: $0) }
        )
        exit(code)
    }
}

if arguments.dropFirst().first == "lsp" { exit(LoomLanguageServer.serve(Array(arguments.dropFirst(2)))) }
if arguments.count == 2, ["help", "--help", "-h"].contains(arguments[1]) {
    FileHandle.standardOutput.write(Data((LoomPortableCommandLine.usage() + LoomLanguageServer.usage()).utf8))
    exit(0)
}

LoomPortableCommandLine.main()
#else
import LoomCommandLine

LoomCommandLine.main()
#endif
