import Foundation
import LoomCompiler
import LoomCore

extension LoomPortableCommandLine {
    public static let shadersUsage = "<file.metal> [shader]... [-o output.loom] [--json]"

    public static func convertShaders(_ arguments: [String], command: String, currentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)) -> Result {
        var rest = arguments, output: String?
        if let at = rest.firstIndex(of: "-o") {
            guard at + 1 < rest.count else { return badShaderUsage(command) }
            output = rest[at + 1]
            rest.removeSubrange(at...at + 1)
        }
        let wantsJSON = rest.contains("--json"), names = rest.filter { $0 != "--json" }
        guard let path = names.first, !names.contains(where: { $0.hasPrefix("-") }) else { return badShaderUsage(command) }
        let input = URL(fileURLWithPath: path, relativeTo: currentDirectory)
        do {
            let source = try String(contentsOf: input, encoding: .utf8)
            let file = try LoomMetalShaderFile(source, file: path) { try? String(contentsOf: URL(fileURLWithPath: $0, relativeTo: currentDirectory), encoding: .utf8) }
            let wanted = Set(names.dropFirst()), known = Set(file.shaders.map(\.name))
            if let unknown = names.dropFirst().first(where: { !known.contains($0) }) {
                return .init(exitCode: 1, stderr: "\(path): no shader \(unknown); it has \(file.shaders.map(\.name).joined(separator: ", "))\n")
            }
            let shaders = file.shaders.filter { wanted.isEmpty || wanted.contains($0.name) }
            guard !shaders.isEmpty else { return .init(exitCode: 1, stderr: "\(path): no LOOM_ function\n") }
            let blocks = shaders.filter { (try? $0.result.get()) != nil }.map(\.block).joined(separator: "\n")
            if let output, !blocks.isEmpty { try blocks.write(to: URL(fileURLWithPath: output, relativeTo: currentDirectory), atomically: true, encoding: .utf8) }
            let hasFailed = shaders.contains { ($0.isLoomFunction || wanted.contains($0.name)) && (try? $0.result.get()) == nil }
            let code: Int32 = hasFailed || blocks.isEmpty ? 1 : 0
            if wantsJSON {
                let data = try JSONSerialization.data(withJSONObject: ["shaders": shaders.map(shaderRecord)], options: [.prettyPrinted, .sortedKeys])
                return .init(exitCode: code, stdout: String(decoding: data, as: UTF8.self) + "\n")
            }
            return .init(exitCode: code, stdout: output == nil ? blocks : "", stderr: shaders.map(shaderReport).joined())
        } catch let problem as LoomMetalShaderFile.Problem {
            return .init(exitCode: 1, stderr: "\(problem)\n")
        } catch {
            return .init(exitCode: 1, stderr: "\(path): \(error.localizedDescription)\n")
        }
    }

    private static func badShaderUsage(_ command: String) -> Result { .init(exitCode: 2, stderr: "usage: \(command) shaders \(shadersUsage)\n") }

    private static func shaderReport(_ shader: LoomMetalShaderFile.Shader) -> String {
        switch shader.result {
        case let .failure(problem): return "\(shader.name): not converted. \(problem)\n"
        case .success:
            let helpers = shader.helpers.isEmpty ? "" : ", with \(shader.helpers.joined(separator: ", "))"
            return "\(shader.name): converted\(helpers)\n"
        }
    }

    private static func shaderRecord(_ shader: LoomMetalShaderFile.Shader) -> [String: Any] {
        var out: [String: Any] = ["name": shader.name, "file": shader.file, "line": shader.line, "helpers": shader.helpers]
        if let kind = shader.kind { out["kind"] = "LOOM_" + kind.macro }
        switch shader.result {
        case let .failure(problem): out["problem"] = ["file": problem.file, "line": problem.line, "message": problem.message]
        case .success: out["source"] = shader.source
        }
        return out
    }
}
