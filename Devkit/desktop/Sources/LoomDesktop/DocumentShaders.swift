import CLoomHost
import Foundation
import LoomCore

final class DocumentShader {
    static let firstCode: UInt32 = 1 << 16

    let id: UInt32
    let kind: LoomShaderKind
    let cost: Double

    var isEffect: Bool { [.color, .distortion, .layer].contains(kind) }

    init?(_ info: LoomShaderInfo) {
        guard let program = LoomShaderCode.program(info) else {
            Log.note("shader \(info.name) is full Metal, which LoomDesktop doesn't draw")
            return nil
        }
        kind = program.kind
        do {
            let words = try ShaderCode(program).words
            id = loom_program_load(words, words.count)
        } catch {
            Log.note("no drawing for shader \(info.name): \(error)")
            return nil
        }
        guard id > 0 else {
            Log.note("the host refused shader \(info.name)")
            return nil
        }
        cost = Double(loom_program_cost(id))
    }

    func picture(width: Int, height: Int, size: CGSize, arguments: ShaderArguments, time: Float) -> [UInt8]? {
        for v in arguments.values { loom_shader_argument(v.x, v.y, v.z, v.w) }
        var bgra = [UInt8](repeating: 0, count: width * height * 4)
        return loom_program_draw(id, time, Float(size.width), Float(size.height), UInt32(width), &bgra, bgra.count) ? bgra : nil
    }

    deinit { loom_program_close(id) }
}

final class DocumentShaders {
    private let infos: [String: LoomShaderInfo]
    private var known: [String: DocumentShader?] = [:]

    init(_ document: Document) {
        infos = Dictionary(LoomShaderCode.shaders(in: document.meta).map { ($0.name, $0) }, uniquingKeysWith: { $1 })
    }

    subscript(_ name: String) -> DocumentShader? {
        if let found = known[name] { return found }
        guard let info = infos[name] else { return nil }
        let made = DocumentShader(info)
        known[name] = .some(made)
        return made
    }
}
