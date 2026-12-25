import Foundation
import LoomCompiler
import LoomCore

public final class Environment: LoomEnvironment {
    public var strings: [String: String] = [:]
    var fallback: LoomEnvironment?
    weak var type: Typesetter?
    var sizes: (String) -> CGSize? = { _ in nil }
    var symbols: (String) -> Bool = { _ in false }

    public init(_ file: URL?) throws {
        _ = TextQueries.install
        guard let file else { return }
        strings = try Self.parse(Self.text(Data(contentsOf: file), of: file))
    }

    private static func text(_ data: Data, of file: URL) throws -> String {
        let encoding: String.Encoding = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) ? .utf16 : .utf8
        guard let text = String(data: data, encoding: encoding) else { throw Failure("\(file.lastPathComponent) is neither UTF-8 nor UTF-16 text") }
        return text
    }

    static func parse(_ text: String) throws -> [String: String] {
        let quote = UInt8(ascii: "\""), backslash = UInt8(ascii: "\\"), separator = "\" = \"".utf8, bytes = Array(text.utf8)
        var result: [String: String] = [:]
        for var line in bytes.split(separator: UInt8(ascii: "\n")) {
            if line.last == UInt8(ascii: "\r"), line.endIndex < bytes.endIndex { line.removeLast() }
            let body = line.first == quote && line.last == UInt8(ascii: ";") ? line
                : ArraySlice(String(decoding: line, as: UTF8.self).trimmingCharacters(in: .whitespaces).utf8)
            guard body.first == quote else { continue }
            let record = body.dropFirst().dropLast(2)
            guard body.suffix(2).elementsEqual("\";".utf8), let end = record.indices.first(where: { record[$0...].starts(with: separator) }) else {
                throw Failure("bad string line: \(String(decoding: line, as: UTF8.self))")
            }
            func clean(_ bytes: ArraySlice<UInt8>) -> String {
                guard bytes.contains(backslash) else { return String(decoding: bytes, as: UTF8.self) }
                var rest = bytes.makeIterator()
                var decoded: [UInt8] = []
                while let byte = rest.next() {
                    guard byte == backslash, let following = rest.next() else {
                        decoded.append(byte)
                        continue
                    }
                    switch following {
                    case UInt8(ascii: "n"): decoded.append(UInt8(ascii: "\n"))
                    case backslash, quote: decoded.append(following)
                    default: decoded += [byte, following]
                    }
                }
                return String(decoding: decoded, as: UTF8.self)
            }
            result[clean(record[..<end])] = clean(record[(end + separator.count)...])
        }
        return result
    }

    public func localized(_ key: String) -> String {
        if let known = strings[key] { return known }
        if let fallback { return fallback.localized(key) }
        if key.contains(".") { Log.missing("string", key) }
        return key
    }

    public var loomLocale: Locale { fallback?.loomLocale ?? LoomEnvironmentDefaults.locale }
    public var loomTimeZone: TimeZone { fallback?.loomTimeZone ?? LoomEnvironmentDefaults.timeZone }

    public func formatted(_ key: String, _ args: [Value]) -> String? {
        if let fallback { return fallback.formatted(key, args) }
        let count = args.first?.asInt
        let template: String?
        if let count, key.hasSuffix("_other") {
            let base = String(key.dropLast("_other".count))
            template = strings[base + (count.magnitude == 1 ? "_one" : "_other")] ?? strings[key] ?? strings[base + "_countable"]
        } else {
            template = strings[key] ?? count.flatMap { strings[key + ($0 == 1 ? "_one" : "_other")] ?? strings[key + "_countable"] }
        }
        return template.flatMap { VM.fill($0, args.map(\.text)) }
    }

    public func imageSize(_ name: String) -> CGSize? { sizes(name) }

    public func drawsSymbol(_ name: String) -> Bool? { symbols(name) }
}
