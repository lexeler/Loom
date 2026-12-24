import Foundation
import LoomCore

enum HDump {
    static let folder = ProcessInfo.processInfo.environment["H_DUMP"]
    static var count = 0
    static var lines: [String] = []
    static var written = Set<UInt32>()

    static func write(_ name: String, _ bytes: [UInt8]) {
        guard let folder else { return }
        try? Data(bytes).write(to: URL(fileURLWithPath: folder + "/" + name))
    }

    static func text(_ name: String, _ source: String) { write(name + ".txt", Array(source.utf8)) }

    static func texture(_ id: UInt32, _ width: Int, _ height: Int, _ bgra: [UInt8], _ numbers: [Float]) {
        guard folder != nil, id > 0, written.insert(id).inserted else { return }
        write("texture-\(id)-\(width)x\(height).\(bgra.isEmpty ? "r32" : "bgra")", bgra.isEmpty ? numbers.withUnsafeBytes { Array($0) } : bgra)
    }

    static func step(_ kind: String, _ name: String, _ width: Int, _ height: Int, _ size: CGSize, _ time: Float, _ arguments: [Float], _ inputs: [BoundInput], _ before: ShaderPicture?, _ made: [UInt8]) {
        guard folder != nil, count < 400 else { return }
        count += 1
        let id = String(format: "%03d", count)
        write("\(id).out", made)
        if let before { write("\(id).in", before.bgra) }
        let slots = inputs.map { "\($0.texture):\($0.wrap):\($0.linear ? 1 : 0)" }.joined(separator: ",")
        lines.append([id, kind, name, "\(width)", "\(height)", "\(Float(size.width))", "\(Float(size.height))", "\(time)", "\(before?.width ?? 0)", slots.isEmpty ? "-" : slots, arguments.map { "\($0)" }.joined(separator: ",")].joined(separator: " "))
        write("cases.txt", Array((lines.joined(separator: "\n") + "\n").utf8))
    }
}
