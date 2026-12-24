import Foundation
import LoomCompiler
import LoomCore

enum MetalShaderCommand {
    static let usage = "<file.metal> [shader]... [-o output.loom] [--json]"
    private static let movingWork = 2e6

    static func run(_ arguments: [String], command: String, currentDirectory: URL) -> LoomPortableCommandLine.Result {
        var rest = arguments, output: String?
        if let at = rest.firstIndex(of: "-o") {
            guard at + 1 < rest.count else { return failed(command) }
            output = rest[at + 1]
            rest.removeSubrange(at...at + 1)
        }
        let wantsJSON = rest.contains("--json"), names = rest.filter { $0 != "--json" }
        guard let path = names.first, !names.contains(where: { $0.hasPrefix("-") }) else { return failed(command) }
        let input = URL(fileURLWithPath: path, relativeTo: currentDirectory), folder = input.deletingLastPathComponent()
        do {
            let source = try String(contentsOf: input, encoding: .utf8)
            let file = try LoomMetalShaderFile(source, file: path) { try? String(contentsOf: URL(fileURLWithPath: $0, relativeTo: folder), encoding: .utf8) }
            let wanted = Set(names.dropFirst()), known = Set(file.shaders.map(\.name))
            if let unknown = names.dropFirst().first(where: { !known.contains($0) }) {
                return .init(exitCode: 1, stderr: "\(path): no shader \(unknown); it has \(file.shaders.map(\.name).joined(separator: ", "))\n")
            }
            let shaders = file.shaders.filter { wanted.isEmpty || wanted.contains($0.name) }
            guard !shaders.isEmpty else { return .init(exitCode: 1, stderr: "\(path): no LOOM_ function\n") }
            let blocks = shaders.filter { (try? $0.result.get()) != nil }.map(\.block).joined(separator: "\n")
            if let output { try blocks.write(to: URL(fileURLWithPath: output, relativeTo: currentDirectory), atomically: true, encoding: .utf8) }
            let code: Int32 = shaders.contains { (try? $0.result.get()) == nil } ? 1 : 0
            if wantsJSON {
                let data = try JSONSerialization.data(withJSONObject: ["shaders": shaders.map(json)], options: [.prettyPrinted, .sortedKeys])
                return .init(exitCode: code, stdout: String(decoding: data, as: UTF8.self) + "\n")
            }
            return .init(exitCode: code, stdout: output == nil ? blocks : "", stderr: shaders.map(line).joined())
        } catch let problem as LoomMetalShaderFile.Problem {
            return .init(exitCode: 1, stderr: "\(problem)\n")
        } catch {
            return .init(exitCode: 1, stderr: "\(path): \(error.localizedDescription)\n")
        }
    }

    private static func failed(_ command: String) -> LoomPortableCommandLine.Result { .init(exitCode: 2, stderr: "usage: \(command) shaders \(usage)\n") }

    private static func side(_ program: LoomShaderProgram) -> Int { min(1024, Int((movingWork / max(1, program.estimatedWork)).squareRoot())) }

    private static func isFill(_ shader: LoomMetalShaderFile.Shader) -> Bool { shader.kind == .fill }

    private static func line(_ shader: LoomMetalShaderFile.Shader) -> String {
        switch shader.result {
        case let .failure(problem): return "\(shader.name): not converted. \(problem)\n"
        case let .success(program):
            let work = String(format: program.estimatedWork < 10 ? "%.1f" : "%.0f", program.estimatedWork)
            let helpers = shader.helpers.isEmpty ? "" : ", with \(shader.helpers.joined(separator: ", "))"
            let sharp = isFill(shader) ? ", sharp in motion up to \(side(program)) × \(side(program)) px on LoomDesktop" : ""
            return "\(shader.name): converted\(helpers). About \(work) units of work per pixel\(sharp)\n"
        }
    }

    private static func json(_ shader: LoomMetalShaderFile.Shader) -> [String: Any] {
        var out: [String: Any] = ["name": shader.name, "file": shader.file, "line": shader.line, "helpers": shader.helpers]
        if let kind = shader.kind { out["kind"] = "LOOM_" + kind.macro }
        switch shader.result {
        case let .failure(problem): out["problem"] = ["file": problem.file, "line": problem.line, "message": problem.message]
        case let .success(program):
            out["source"] = shader.source
            out["work"] = (program.estimatedWork * 10).rounded() / 10
            if isFill(shader) { out["sharpInMotion"] = side(program) }
        }
        return out
    }
}
