import CLoomHost
import Foundation
import LoomCore
import LoomGeometry

struct GlyphEdges: Equatable {
    var left: Double
    var right: Double
    var start: Int
    var backwards = false
    var glyphs = 1
    var emoji = false

    mutating func join(_ other: GlyphEdges) {
        glyphs += other.glyphs
        emoji = emoji || other.emoji
        guard other.right > other.left else { return }
        (left, right) = right > left ? (min(left, other.left), max(right, other.right)) : (other.left, other.right)
    }
}

struct LineDirection {
    var starts = false
    var contains = false
}

protocol TextLines {
    var size: CGSize { get }
    var lines: Int { get }
    var cut: Range<Int>? { get }
    var truncated: Bool { get }
    var widths: [Double] { get }
    var baselines: [Double] { get }
    var height: Double { get }
    var ascent: Double { get }
    var descent: Double { get }
    func start(_ line: Int) -> Int
    func end(_ line: Int) -> Int
    func direction(_ line: Int) -> LineDirection
    func glyph(_ line: Int, _ byte: Int) -> GlyphEdges
}

extension TextBlock: TextLines {}

struct LaidText {
    let block: TextLines
    let spans: [Span]
    let base: Face
    var drawnWidth: () -> Double = { 0 }

    var text: String { spans.map(\.text).joined() }

    func face(at byte: Int) -> Face {
        var end = 0
        for span in spans {
            end += span.text.utf8.count
            if byte < end { return span.face }
        }
        return spans[spans.count - 1].face
    }
}

struct TextQueries {
    static let emojiFont = "ColorEmoji"

    private struct Piece {
        let line: Int
        let bytes: Range<Int>
        let units: Range<Int>
        let text: String
    }

    private struct Shape {
        var text: String
        let byte: Int
        let unit: Int
        var edges: GlyphEdges
    }

    private static let limit = 16_384
    private static let inkLimit = 1024
    private static let padding = 5.0

    let lay: (Value, Style, CGFloat, Int?) -> LaidText?

    init(lay: @escaping (Value, Style, CGFloat, Int?) -> LaidText?) { self.lay = lay }

    init(_ type: Typesetter) {
        self.init(lay: { type.shaped($0, style: $1, maxWidth: $2, lineLimit: $3) })
    }

    private static let unhosted = DispatchQueue(label: "loom.desktop.unhosted-text")
    private static let unhostedType = try? makeUnhosted()

    private static func makeUnhosted() throws -> Typesetter {
        try Typesetter(palette: Palette(file: nil, name: "light"), images: Images(icons: nil, media: nil))
    }

    static let install: Void = {
        typealias Query = (TextQueries, [Value]) -> Value
        let queries: [String: Query] = [
            "text.measure": { $0.again("text.measure", $1) }, "text.size": { $0.again("text.size", $1) }, "text.drawingSize": { $0.again("text.drawingSize", $1) },
            "text.clusters": { $0.clusters($1) }, "text.lines": { $0.lines($1) }, "text.frames": { $0.frames($1) },
            "text.font": { $0.font($1) }, "text.ink": { $0.ink($1) }, "text.containerSize": { $0.containerSize($1) },
        ]
        for (name, query) in queries {
            let known = LoomStandardLibrary.environmentQueries[name]
            LoomStandardLibrary.environmentQueries[name] = { args, environment in
                if let type = (environment as? Environment)?.type { return query(TextQueries(type), args) }
                if let answer = known?(args, environment), answer != .null { return answer }
                let args = named(args, by: environment as? LoomTextFontProvider)
                func answer(_ type: Typesetter) -> Value {
                    let measures = ["text.measure", "text.size", "text.drawingSize"].contains(name)
                    return (measures ? LoomTextMeasure.hostMeasurement(name, args, layout: type) : nil) ?? query(TextQueries(type), args)
                }
                if loom_ink_begin() {
                    defer { loom_ink_end() }
                    return (try? makeUnhosted()).map(answer) ?? .null
                }
                return unhosted.sync {
                    guard let type = unhostedType else { return .null }
                    defer { type.sweep() }
                    return answer(type)
                }
            }
        }
    }()

    private static func named(_ args: [Value], by fonts: LoomTextFontProvider?) -> [Value] {
        #if canImport(CoreText)
        return args
        #else
        let key = LoomTextMeasure.fontKey(argument(args, 1))
        guard !key.style.isEmpty, case var .record(font) = argument(args, 1),
              let named = fonts?.loomTextFont(style: key.style, weight: key.explicitWeight ? key.weight : nil, size: key.explicitSize ? key.size : nil) else { return args }
        (font["style"], font["size"], font["weight"]) = (nil, .double(Double(named.pointSize)), .string(named.face.weight.name))
        if named.face.isMonospaced { font["monospaced"] = .bool(true) }
        if named.face.hasFixedDigits { font["digits"] = .bool(true) }
        var args = args
        args[1] = .record(font)
        return args
        #endif
    }

    private static func argument(_ args: [Value], _ i: Int) -> Value { args.indices.contains(i) ? args[i] : .null }

    static func plain(_ font: Value) -> Value {
        guard case let .record(record) = font else { return font == .null ? .int(13) : font }
        guard let name = record["name"]?.asString else { return font }
        var fields = font.fields ?? [:]
        fields["name"] = nil
        if ["mono", "menlo", "courier"].contains(where: name.lowercased().contains) { (fields["monospaced"], fields["design"]) = (.bool(true), nil) }
        return .record(fields)
    }

    static func fonts(_ source: Value, base: Value) -> Value {
        guard case let .list(items) = source else { return source }
        let base = base == .null ? .int(13) : base
        return .list(items.prefix(LoomSpans.maxSpans).map { item in
            var span = LoomRecord()
            if case let .record(record) = item { span = record }
            var fields = plain(LoomTextMeasure.spanFontValue(span, base: base)).fields ?? [:]
            fields["text"] = .string(LoomSpans.plainText(.list([item])))
            return .record(fields)
        })
    }

    func again(_ name: String, _ args: [Value]) -> Value {
        let font = Self.argument(args, 1), known = Self.plain(font)
        guard known != font else { return .null }
        let source = Self.argument(args, 0)
        if (source.asString ?? LoomSpans.plainText(source)).isEmpty { return .list([.double(0), .double(0)] + (name == "text.drawingSize" ? [] : [.int(0)])) }
        guard let laid = laid(args, width: Self.argument(args, 2), lineLimit: Self.argument(args, 3)) else { return .null }
        let width = laid.block.widths.max() ?? 0, height = Double(laid.block.lines) * laid.block.height
        if name == "text.drawingSize" { return .list([.double(laid.drawnWidth()), .double(height)]) }
        return .list([.double(name == "text.measure" ? width.rounded(.up) : width), .double(height), .int(laid.block.lines)])
    }

    func laid(_ args: [Value], width: Value, lineLimit: Value? = nil) -> LaidText? {
        let font = Self.argument(args, 1)
        guard var style = LoomTextMeasure.rendererStyle(Self.plain(font)) else { return nil }
        if lineLimit == nil { style.truncation = 0 }
        return lay(Self.fonts(Self.argument(args, 0), base: font), style, LoomTextMeasure.width(width), LoomTextMeasure.lineLimit(lineLimit))
    }

    private func pieces(_ laid: LaidText) -> [Piece] {
        let block = laid.block, bytes = Array(laid.text.utf8)
        var found: [Piece] = [], unit = 0
        for line in 0..<block.lines {
            let from = min(block.start(line), bytes.count)
            var next = line + 1 < block.lines ? block.start(line + 1) : block.truncated ? block.end(line) : bytes.count
            if let cut = block.cut, cut.upperBound == next { next = cut.lowerBound }
            let end = max(from, min(next, bytes.count)), text = String(decoding: bytes[from..<end], as: UTF8.self), units = text.utf16.count
            found.append(Piece(line: line, bytes: from..<end, units: unit..<unit + units, text: text))
            unit += units
        }
        return found
    }

    private func shapes(_ piece: Piece, _ block: TextLines) -> [Shape] {
        var found: [Shape] = [], byte = piece.bytes.lowerBound, unit = piece.units.lowerBound
        for character in piece.text {
            if block.cut?.contains(byte) == true {
                byte += character.utf8.count
                unit += character.utf16.count
                continue
            }
            var edges = block.glyph(piece.line, byte), next = byte
            if edges.start < byte { edges.glyphs = 0 }
            for scalar in character.unicodeScalars {
                if next > byte {
                    let part = block.glyph(piece.line, next)
                    if part.start == next { edges.join(part) }
                }
                next += UTF8.width(scalar)
            }
            let text = String(character)
            if !found.isEmpty, edges.start < byte {
                found[found.count - 1].text += text
                found[found.count - 1].edges.join(edges)
            } else {
                found.append(Shape(text: text, byte: byte, unit: unit, edges: edges))
            }
            (byte, unit) = (next, unit + text.utf16.count)
        }
        return found
    }

    private func visual(_ shapes: [Shape]) -> [Shape] {
        shapes.sorted { ($0.edges.left, $0.edges.backwards ? -$0.byte : $0.byte) < ($1.edges.left, $1.edges.backwards ? -$1.byte : $1.byte) }
    }

    func clusters(_ args: [Value]) -> Value {
        guard (args.first?.asList?.count ?? 0) <= LoomSpans.maxSpans else { return .null }
        guard let laid = laid(args, width: Self.argument(args, 2), lineLimit: Self.argument(args, 3)) else { return .list([]) }
        let block = laid.block
        var list: [Value] = []
        for piece in pieces(laid) {
            var index = 0
            var row = shapes(piece, block)
            if piece.line == block.lines - 1, let at = block.cut?.lowerBound {
                row.append(Shape(text: "…", byte: at, unit: -1, edges: block.glyph(piece.line, at)))
            }
            guard row.count <= LoomTextMeasure.glyphCountLimit - list.count else { return .null }
            for shape in visual(row) {
                let text = shape.text, unit = shape.unit, edges = shape.edges, token = unit < 0
                let face = token ? laid.base : laid.face(at: shape.byte)
                list.append(.record([
                    "text": .string(text), "index": .int(unit), "length": .int(token ? 0 : text.utf16.count), "line": .int(piece.line),
                    "x": .double(edges.left), "caret": .double(edges.backwards ? edges.right : edges.left), "caretEnd": .double(edges.backwards ? edges.left : edges.right),
                    "width": .double(edges.right - edges.left), "top": .double(Double(piece.line) * block.height), "baseline": .double(block.baselines[piece.line]),
                    "truncation": .bool(token), "font": .string(edges.emoji ? Self.emojiFont : face.family), "size": .double(face.size), "glyphs": .int(edges.glyphs), "glyphIndex": .int(index),
                    "lineAscent": .double(block.ascent), "lineDescent": .double(block.descent),
                ]))
                index += edges.glyphs
            }
        }
        return .list(list)
    }

    func lines(_ args: [Value]) -> Value {
        guard (args.first?.asList?.count ?? 0) <= LoomSpans.maxSpans else { return .null }
        guard let laid = laid(args, width: Self.argument(args, 2)) else { return .list([]) }
        guard laid.text.utf16.count <= Self.limit else { return .null }
        return .list(pieces(laid).map { piece in
            .record([
                "text": .string(piece.text), "index": .int(piece.units.lowerBound), "length": .int(piece.units.count), "width": .double(laid.block.widths[piece.line]),
                "baseline": .double(laid.block.baselines[0]), "ink": Self.value(ink(piece, laid)),
            ])
        })
    }

    func frames(_ args: [Value]) -> Value {
        guard (args.first?.asList?.count ?? 0) <= LoomSpans.maxSpans else { return .null }
        guard let laid = laid(args, width: Self.argument(args, 2), lineLimit: Self.argument(args, 3)) else { return .list([]) }
        guard laid.text.utf16.count <= Self.limit else { return .null }
        let block = laid.block, height = (block.ascent + block.descent).rounded(.down), limit = LoomTextMeasure.lineLimit(Self.argument(args, 3))
        return .list((0..<block.lines).map { line in
            let direction = block.direction(line)
            let rtl = LoomTextDirection.isRightToLeftLine(line, lineLimit: limit, starts: direction.starts, contains: direction.contains)
            return .record(["y": .double(block.baselines[line]), "width": .double(block.widths[line].rounded(.up)), "height": .double(height), "rtl": .bool(rtl)])
        })
    }

    func font(_ args: [Value]) -> Value {
        guard let laid = laid([.string("x"), Self.argument(args, 0)], width: .null) else { return .null }
        let size = laid.face(at: 0).size
        return .record(["ascender": .double(laid.block.ascent), "descender": .double(-laid.block.descent), "leading": .double(0),
                        "capHeight": .double(size * GlyphShape.capHeight), "xHeight": .double(size * GlyphShape.xHeight)])
    }

    func ink(_ args: [Value]) -> Value {
        guard case let .string(text) = Self.argument(args, 0), !text.isEmpty, text.utf16.count <= Self.inkLimit else { return .null }
        let scale = Self.argument(args, 2)
        var font = Self.argument(args, 1)
        if scale != .null, var fields = font.fields {
            fields["kern"] = nil
            font = .record(fields)
        }
        guard let laid = laid([.string(text), font], width: .null), let piece = pieces(laid).first, let rect = ink(piece, laid) else { return .null }
        guard scale != .null else { return Self.value(rect) }
        guard let scale = scale.asDouble, scale > 0, scale <= 16 else { return .null }
        let bounds = LoomRect(x: rect.minX - CGFloat(laid.block.widths[0] / 2), y: rect.minY, width: rect.width, height: rect.height)
        let outline = LoomTextMeasure.outlineRect(bounds, scale: CGFloat(scale))
        return Self.value(CGRect(x: outline.minX, y: outline.minY, width: outline.width, height: outline.height))
    }

    func containerSize(_ args: [Value]) -> Value {
        guard case let .string(text) = Self.argument(args, 0), text.utf16.count <= Self.limit else { return .null }
        let width = LoomTextMeasure.width(Self.argument(args, 2)), room = width < .greatestFiniteMagnitude ? Value.double(max(1, Double(width) - Self.padding * 2)) : .null
        guard let laid = laid([.string(text.isEmpty ? "x" : text), Self.argument(args, 1)], width: room) else { return .null }
        let widest = text.isEmpty ? 0 : laid.block.widths.max() ?? 0
        return .list([.double(widest + Self.padding * 2), .double(Double(laid.block.lines) * (laid.block.ascent + laid.block.descent).rounded(.up))])
    }

    private static func value(_ rect: CGRect?) -> Value {
        rect.map { .list([.double(Double($0.minX)), .double(Double($0.minY)), .double(Double($0.width)), .double(Double($0.height))]) } ?? .null
    }

    private func ink(_ piece: Piece, _ laid: LaidText) -> CGRect? {
        var rect = CGRect.null
        for shape in shapes(piece, laid.block) where shape.edges.right > shape.edges.left {
            let size = laid.face(at: shape.byte).size, left = shape.edges.left, width = shape.edges.right - left
            for character in shape.text {
                guard let ink = GlyphShape(character) else { continue }
                let side = min(size * ink.side, width / 4)
                rect = rect.union(CGRect(x: left + side, y: -size * ink.top, width: width - side * 2, height: size * (ink.top - ink.bottom)))
            }
        }
        return rect.isNull ? nil : rect
    }
}

struct GlyphShape {
    static let capHeight = 0.7, xHeight = 0.52
    let top: Double
    let bottom: Double
    let side: Double

    init?(_ character: Character) {
        guard !character.isWhitespace, let first = character.unicodeScalars.first, !first.properties.isDefaultIgnorableCodePoint else { return nil }
        let picture = first.properties.isEmojiPresentation || character.unicodeScalars.contains { $0.value == 0xfe0f }
        let low = "gjpqyQ,;()[]{}|/\\@$".contains(character) ? -0.18 : 0.0
        switch character {
        case _ where picture: (top, bottom, side) = (0.92, -0.2, 0)
        case ".", ",", "…", "_": (top, bottom, side) = (0.12, low, 0.07)
        case "-", "\u{2212}", "–", "—", "~", "·": (top, bottom, side) = (0.4, 0.28, 0.06)
        case "+", "=", "×", "<", ">", "≈": (top, bottom, side) = (0.58, 0.08, 0.06)
        case "'", "\"", "*", "°", "’", "“", "”": (top, bottom, side) = (0.74, 0.44, 0.06)
        case "a", "c", "e", "g", "m", "n", "o", "p", "q", "r", "s", "u", "v", "w", "x", "y", "z", ":", ";": (top, bottom, side) = (Self.xHeight, low, 0.06)
        default: (top, bottom, side) = (Self.capHeight, low, 0.06)
        }
    }
}
