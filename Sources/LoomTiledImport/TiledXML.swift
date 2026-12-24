import Foundation
import LoomGame

struct TiledXML {
    static let maxDepth = 32
    static let maxNodes = 1 << 18
    static let maxAttributes = 64

    struct Node {
        let name: String
        let attributes: [String: String]
        var children: [Node] = []
        var text: [UInt8] = []

        func first(_ name: String) -> Node? { children.first { $0.name == name } }
        func all(_ name: String) -> [Node] { children.filter { $0.name == name } }
    }

    private let bytes: [UInt8]
    private var at = 0

    static func isXML(_ data: Data) -> Bool {
        let start = data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data[...]
        return start.first { !isSpace($0) } == UInt8(ascii: "<")
    }

    static func root(_ data: Data, name: String) throws -> Node {
        var reader = TiledXML(bytes: [UInt8](data))
        return try reader.read(name)
    }

    private init(bytes: [UInt8]) { self.bytes = bytes }

    private mutating func read(_ document: String) throws -> Node {
        func damaged(_ reason: String) -> LoomTilemapError { LoomTilemapError("\(document) is not valid XML: \(reason)") }
        guard String(validating: bytes, as: UTF8.self) != nil else { throw damaged("it isn't UTF-8") }
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { at = 3 }
        var open: [Node] = [], count = 0
        while at < bytes.count {
            guard bytes[at] == UInt8(ascii: "<") else {
                let start = at
                at = bytes[at...].firstIndex(of: UInt8(ascii: "<")) ?? bytes.count
                if open.isEmpty {
                    guard bytes[start..<at].allSatisfy(Self.isSpace) else { throw damaged("text outside of the root") }
                } else {
                    open[open.count - 1].text += bytes[start..<at]
                }
                continue
            }
            if skip("<!--") {
                guard skipPast("-->") else { throw damaged("a comment has no end") }
            } else if skip("<![CDATA[") {
                let start = at
                guard !open.isEmpty, skipPast("]]>") else { throw damaged("a CDATA section has no end") }
                open[open.count - 1].text += bytes[start..<at - 3]
            } else if skip("<?") {
                guard skipPast("?>") else { throw damaged("an instruction has no end") }
            } else if skip("<!DOCTYPE") {
                let start = at
                guard open.isEmpty, skipPast(">") else { throw damaged("a document type has no end") }
                guard !bytes[start..<at].contains(UInt8(ascii: "[")) else { throw damaged("a document type with declarations is not supported") }
            } else if skip("</") {
                let name = word()
                skipSpace()
                guard skip(">"), let node = open.popLast(), node.name == name else { throw damaged("</\(name)> has no start") }
                if open.isEmpty { return node }
                open[open.count - 1].children.append(node)
            } else {
                at += 1
                let name = word()
                count += 1
                guard !name.isEmpty else { throw damaged("a tag has no name") }
                guard count <= Self.maxNodes else { throw LoomTilemapError("\(document) has more than \(Self.maxNodes) elements") }
                guard open.count < Self.maxDepth else { throw LoomTilemapError("\(document) nests deeper than \(Self.maxDepth) elements") }
                var attributes: [String: String] = [:]
                skipSpace()
                while at < bytes.count, bytes[at] != UInt8(ascii: ">"), bytes[at] != UInt8(ascii: "/") {
                    let key = word()
                    skipSpace()
                    guard !key.isEmpty, skip("=") else { throw damaged("an attribute of <\(name)> has no value") }
                    skipSpace()
                    guard at < bytes.count, bytes[at] == UInt8(ascii: "\"") || bytes[at] == UInt8(ascii: "'"),
                          let end = bytes[(at + 1)...].firstIndex(of: bytes[at]) else { throw damaged("\(key) of <\(name)> has no quotes") }
                    guard attributes.count < Self.maxAttributes else { throw LoomTilemapError("<\(name)> has more than \(Self.maxAttributes) attributes") }
                    guard attributes.updateValue(Self.string(bytes[(at + 1)..<end]), forKey: key) == nil else { throw damaged("<\(name)> has \(key) twice") }
                    at = end + 1
                    skipSpace()
                }
                let node = Node(name: name, attributes: attributes)
                if skip("/>") {
                    if open.isEmpty { return node }
                    open[open.count - 1].children.append(node)
                } else {
                    guard skip(">") else { throw damaged("<\(name)> has no end") }
                    open.append(node)
                }
            }
        }
        throw damaged(open.last.map { "<\($0.name)> has no end" } ?? "it has no elements")
    }

    static func string(_ raw: some Sequence<UInt8>) -> String {
        var out: [UInt8] = [], name: [UInt8]?
        for byte in raw {
            if byte == UInt8(ascii: "&"), name == nil {
                name = []
            } else if let known = name {
                if byte == UInt8(ascii: ";") {
                    out += entity(known) ?? [UInt8(ascii: "&")] + known + [byte]
                    name = nil
                } else if known.count < 10 {
                    name = known + [byte]
                } else {
                    out += [UInt8(ascii: "&")] + known + [byte]
                    name = nil
                }
            } else {
                out.append(byte)
            }
        }
        if let name { out += [UInt8(ascii: "&")] + name }
        return String(decoding: out, as: UTF8.self)
    }

    private static func entity(_ name: [UInt8]) -> [UInt8]? {
        let name = String(decoding: name, as: UTF8.self)
        switch name {
        case "lt": return [UInt8(ascii: "<")]
        case "gt": return [UInt8(ascii: ">")]
        case "amp": return [UInt8(ascii: "&")]
        case "quot": return [UInt8(ascii: "\"")]
        case "apos": return [UInt8(ascii: "'")]
        default:
            guard name.hasPrefix("#") else { return nil }
            let code = name.hasPrefix("#x") ? UInt32(name.dropFirst(2), radix: 16) : UInt32(name.dropFirst())
            return code.flatMap(Unicode.Scalar.init).map { Array(String($0).utf8) }
        }
    }

    static func isSpace(_ byte: UInt8) -> Bool { byte == 32 || byte == 9 || byte == 10 || byte == 13 }

    private mutating func skipSpace() {
        while at < bytes.count, Self.isSpace(bytes[at]) { at += 1 }
    }

    private mutating func skip(_ text: StaticString) -> Bool {
        let text = Array(text.description.utf8)
        guard bytes[at...].starts(with: text) else { return false }
        at += text.count
        return true
    }

    private mutating func skipPast(_ text: StaticString) -> Bool {
        guard let first = text.description.utf8.first else { return true }
        while let next = bytes[at...].firstIndex(of: first) {
            at = next
            if skip(text) { return true }
            at += 1
        }
        return false
    }

    private mutating func word() -> String {
        let start = at
        while at < bytes.count, !Self.isSpace(bytes[at]), !"<>/=\"'".utf8.contains(bytes[at]) { at += 1 }
        return String(decoding: bytes[start..<at], as: UTF8.self)
    }
}
