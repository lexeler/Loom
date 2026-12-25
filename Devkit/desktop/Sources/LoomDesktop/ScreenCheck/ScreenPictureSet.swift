#if LOOM_CAPTURE
import Foundation
import LoomCore
import LoomRenderer

final class ScreenPictureSet {
    struct Variant {
        let dark: Bool
        let wide: Bool
        let long: Bool
        let rtl: Bool

        var theme: String { dark ? "dark" : "light" }
        var width: String { wide ? "wide" : "narrow" }
        var text: String { long ? "long" : "normal" }
        var direction: String { rtl ? "rtl" : "ltr" }
        var size: CGSize { CGSize(width: wide ? 1080 : 380, height: 720) }

        func scenario(_ base: Scenario, document: Document) -> Scenario {
            var values = base
            values.theme = theme
            values.rightToLeft = rtl
            for slot in document.state {
                if let update = values.update.removeValue(forKey: slot.name) { values.state[slot.name] = update }
            }
            if long {
                for slot in document.state {
                    let before = values.state[slot.name] ?? slot.initial
                    let after = Self.stress(before, key: slot.name)
                    if before != after { values.state[slot.name] = after }
                }
                for (key, value) in values.update { values.update[key] = Self.stress(value, key: key) }
            }
            return values
        }

        static func longer(_ text: String) -> String {
            text.isEmpty ? text : text + " · Additional information and preferences for this item"
        }

        private static let labels: Set<String> = ["text", "title", "subtitle", "heading", "body", "caption", "label", "description", "placeholder", "name"]

        private static func stress(_ value: Value, key: String) -> Value {
            switch value {
            case let .string(text) where labels.contains(key.lowercased()) && !text.contains("://"):
                return .string(longer(text))
            case let .record(fields):
                var changed = fields
                for (field, child) in fields { changed[field] = Self.stress(child, key: field) }
                return .record(changed)
            case let .list(items): return .list(items.map { Self.stress($0, key: key) })
            default: return value
            }
        }
    }

    struct Entry: Encodable {
        let path: String
        let theme: String
        let size: [Int]
        let direction: String
        let text: String
        let data: String
        let rows: Int
        let step: String
        let frame: Int
    }

    static let variants: [Variant] = [false, true].flatMap { dark in
        [false, true].flatMap { wide in
            [false, true].flatMap { long in
                [false, true].map { rtl in Variant(dark: dark, wide: wide, long: long, rtl: rtl) }
            }
        }
    }

    private let destination: URL
    private let staging: URL
    private var published = false

    init(_ directory: URL) throws {
        destination = directory.standardizedFileURL
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw Failure("picture directory already exists: " + destination.path)
        }
        staging = destination.deletingLastPathComponent().appendingPathComponent(".loom-pictures-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
    }

    deinit {
        if !published { try? FileManager.default.removeItem(at: staging) }
    }

    func publish() throws {
        try FileManager.default.moveItem(at: staging, to: destination)
        published = true
    }

    func path(_ variant: Variant, data: String) -> URL {
        let name = [variant.theme, variant.width, variant.text, variant.direction, data].joined(separator: "-") + ".png"
        return staging.appendingPathComponent(name)
    }

    func entry(screen: Screen, variant: Variant, data: String, rows: Int, frame: Int) throws -> Entry {
        guard screen.painter.palette.isDark == variant.dark, screen.rightToLeft == variant.rtl, screen.size == variant.size else {
            throw Failure("picture did not get the requested theme, direction or size")
        }
        let image = path(variant, data: data)
        let header = try FileHandle(forReadingFrom: image)
        defer { try? header.close() }
        let bytes = [UInt8](try header.read(upToCount: 24) ?? Data())
        func u32(_ i: Int) -> Int { bytes[i..<i + 4].reduce(0) { ($0 << 8) | Int($1) } }
        guard bytes.count == 24, Array(bytes.prefix(8)) == [137, 80, 78, 71, 13, 10, 26, 10],
              u32(8) == 13, String(decoding: bytes[12..<16], as: UTF8.self) == "IHDR",
              u32(16) == Int(variant.size.width), u32(20) == Int(variant.size.height) else {
            throw Failure("capture did not produce the requested PNG")
        }
        return Entry(path: image.lastPathComponent, theme: variant.theme, size: [u32(16), u32(20)], direction: variant.direction,
                     text: variant.text, data: data, rows: rows, step: "open", frame: frame)
    }
}
#endif
