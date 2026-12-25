import Foundation
import LoomCore
import LoomGeometry

public final class LoomCoreTextLayout: LoomTextLayout {
    public let host: LoomHostTextLayout
    public let lineGeometry: [LoomTextLine]
    public let truncated: Bool
    public let selectionText: NSAttributedString?
    public let paragraph: TextSystem.AttributedParagraphShape?

    init(host: LoomHostTextLayout, truncated: Bool, selectionText: NSAttributedString?, paragraph: TextSystem.AttributedParagraphShape? = nil) {
        (self.host, self.truncated, self.selectionText, self.paragraph) = (host, truncated, selectionText, paragraph)
        lineGeometry = zip(host.lines, host.origins).map { line, origin in
            LoomTextLine(range: line.characterRange, origin: origin, width: LoomTypesetter.lineWidth(line),
                         rightToLeft: line.containsRightToLeft, glyphCount: line.glyphCount)
        }
    }

    public var size: CGSize { host.size }
    public var lineHeight: CGFloat { host.lineHeight }

    public func characterIndex(at point: CGPoint) -> Int? {
        guard !lineGeometry.isEmpty else { return nil }
        let index = (0 ..< lineGeometry.count - 1).first { point.y < (lineGeometry[$0].origin.y + lineGeometry[$0 + 1].origin.y) / 2 } ?? lineGeometry.count - 1
        let found = host.lines[index].character(at: CGPoint(x: point.x - lineGeometry[index].origin.x, y: 0))
        return found < 0 ? nil : found
    }

    public func offset(ofCharacter index: Int) -> CGPoint? {
        guard index >= 0, index <= host.string.length else { return nil }
        let inside = lineGeometry.firstIndex { NSLocationInRange(index, $0.range) }
        guard let line = inside ?? lineGeometry.lastIndex(where: { NSMaxRange($0.range) == index }) else { return nil }
        let origin = lineGeometry[line].origin
        return CGPoint(x: origin.x + host.lines[line].caret(at: index).primary, y: origin.y)
    }
}

extension LoomCoreTextBackend {
    public static let shared = LoomCoreTextBackend()

    static let inkKey = NSAttributedString.Key("LoomInk")
    static let underlineKey = NSAttributedString.Key("LoomUnderline")
    static let legacyStrikeKey = NSAttributedString.Key("LoomLegacyStrike")
    static let truncationTokenKey = NSAttributedString.Key("LoomTruncationToken")

    struct Shaped {
        let lines: [LoomShapedLine]
        let origins: [CGPoint]
        let size: CGSize
        let lineHeight: CGFloat
        let truncated: Bool
        var paragraph: TextSystem.AttributedParagraphShape? = nil
    }

    public func layout(_ request: LoomTextRequest, palette: LoomTextPalette) -> LoomTextLayout? {
        coreLayout(request, theme: palette as? LoomTheme ?? .light)
    }

    public static func truncation(_ truncation: LoomTextTruncation) -> LoomLineTruncation {
        switch truncation {
        case .end: return .end
        case .middle: return .middle
        case .start: return .start
        }
    }

    static func truncation(_ key: UInt8) -> LoomLineTruncation {
        key == 1 ? .middle : key == 2 ? .start : .end
    }

    static func truncated(_ line: LoomShapedLine, width: CGFloat, _ key: UInt8, token: LoomShapedLine) -> LoomShapedLine? {
        LoomTypesetter.truncated(line, width: width, truncation: truncation(key), token: token)
    }

    static func ellipsis(font: LoomFont, color: LoomColor) -> LoomShapedLine {
        line("…", font: font, ink: color)
    }

    public struct Label: Hashable {
        public typealias Spacer = LoomTextSpacer

        static let directionChanges = CharacterSet(charactersIn: "\u{0B}\u{0C}\u{0D}\u{85}\u{2028}\u{2029}\u{061C}\u{200E}\u{200F}\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}")
        static let paragraphChanges = directionChanges.union(.newlines)

        let storage: NSAttributedString

        init(storage: NSAttributedString) { self.storage = storage }

        public static func == (a: Self, b: Self) -> Bool { a.storage == b.storage }
        public func hash(into hasher: inout Hasher) { hasher.combine((storage.string as NSString).hash) }

        public static let empty = Label(storage: NSAttributedString(string: ""))

        public static func spans(_ spans: Value, font: FontSpec, color: ColorRef? = nil, theme: LoomTheme) -> Self? {
            let rich = LoomSpans.parse(spans)
            guard !rich.string.isEmpty, let shaped = LoomSpanShaper.attributed(rich, font: font, color: color, theme: theme, resolvesInk: true) else { return nil }
            return Self(input: shaped.text)
        }

        public static func markdown(_ text: String, font: LoomFont, boldFont: LoomFont, color: LoomColor, linkColor: LoomColor) -> Self {
            let parsed = LoomMarkdown.parse(text)
            let result = NSMutableAttributedString(string: parsed.string, attributes: [.font: font, .foregroundColor: LoomTextInk.value(color)])
            for range in parsed.bold where NSMaxRange(range) <= result.length { result.addAttribute(.font, value: boldFont, range: range) }
            for link in parsed.links where NSMaxRange(link.range) <= result.length {
                result.addAttribute(.link, value: link.target, range: link.range)
                result.addAttribute(.foregroundColor, value: LoomTextInk.value(linkColor), range: link.range)
            }
            return Self(input: result)
        }

        public var string: String { storage.string }
        public var length: Int { storage.length }
        public var bridged: NSAttributedString { storage }
        public var firstFont: LoomFont? { length == 0 ? nil : LoomFont.attribute(storage.attribute(.font, at: 0, effectiveRange: nil)) }
        public var firstColor: LoomColor? { foreground(at: 0) }

        public func hostLayout(
            lines: [LoomShapedLine], origins: [CGPoint], size: CGSize, lineHeight: CGFloat, paletteIdentity: Int,
            fills: [(rect: CGRect, color: LoomColor)] = [], spoilers: [(range: NSRange, rect: CGRect)] = [],
            spoilerColor: LoomColor? = nil, emojis: [(range: NSRange, id: String, rect: CGRect)] = [],
            lineFills: [[(rect: CGRect, color: LoomColor)]] = [], onSpoilerReveal: (() -> Void)? = nil
        ) -> LoomHostTextLayout? {
            LoomHostTextLayout(lines: lines, origins: origins, size: size, lineHeight: lineHeight, string: storage,
                               paletteIdentity: paletteIdentity, supported: lines.count == origins.count,
                               fills: fills, vouchedKeys: LoomCoreTextBackend.hostLayoutVouchedKeys, spoilers: spoilers,
                               spoilerColor: spoilerColor, emojis: emojis, lineFills: lineFills, onSpoilerReveal: onSpoilerReveal)
        }

        public func paragraph(width: CGFloat, lineLimit: Int? = nil, truncationReserve: CGFloat = 0, topLeadingCutout: CGSize? = nil) -> TextSystem.AttributedParagraphShape {
            TextSystem.shapeAttributedParagraph(self, width: width, lineLimit: lineLimit, truncationReserve: truncationReserve, topLeadingCutout: topLeadingCutout)
        }

        public func ellipsis(font: LoomFont, color: LoomColor) -> LoomShapedLine {
            LoomCoreTextBackend.ellipsis(font: font, color: color)
        }

        func removingStrikethrough() -> Self {
            let result = NSMutableAttributedString(attributedString: storage)
            result.removeAttribute(.strikethroughStyle, range: NSRange(location: 0, length: result.length))
            return Self(storage: result)
        }
    }

    public final class LabelLayout {
        public let label: Label
        public let lineLimit: Int
        public let truncation: LoomLineTruncation
        public let width: CGFloat
        public let alignment: LoomTextAlignment
        public let lines: [LoomShapedLine]
        public let origins: [CGPoint]
        public let size: CGSize
        public let lineHeight: CGFloat

        public init(_ label: Label, lineLimit: Int = 1, truncation: LoomLineTruncation = LoomCoreTextBackend.truncation(.end), width: CGFloat = .greatestFiniteMagnitude, alignment: LoomTextAlignment = .leading) {
            self.label = label
            self.lineLimit = lineLimit
            self.truncation = truncation
            self.width = width
            self.alignment = alignment
            let shaped = label.shapeLayout(lineLimit: lineLimit, truncation: truncation, width: width, alignment: alignment)
            lines = shaped?.lines ?? []
            origins = shaped?.origins ?? []
            size = shaped?.size ?? .zero
            lineHeight = shaped?.lineHeight ?? 0
        }

        public static func reusing(_ previous: LabelLayout?, _ label: Label, lineLimit: Int = 1, truncation: LoomLineTruncation = LoomCoreTextBackend.truncation(.end), width: CGFloat = .greatestFiniteMagnitude, alignment: LoomTextAlignment = .leading) -> LabelLayout {
            if let previous, previous.lineLimit == lineLimit, previous.truncation == truncation, previous.width == width, previous.alignment == alignment, previous.label == label {
                return previous
            }
            return LabelLayout(label, lineLimit: lineLimit, truncation: truncation, width: width, alignment: alignment)
        }

        public var numberOfLines: Int { lines.count }

        public var firstLine: (line: LoomShapedLine, frame: CGRect)? {
            guard let line = lines.first, let origin = origins.first else { return nil }
            return (line, CGRect(x: 0, y: origin.y, width: ceil(LoomTypesetter.lineWidth(line)), height: lineHeight))
        }

        public var firstLineWidth: CGFloat { firstLine?.frame.width ?? 0 }

        public func penOffset(_ line: LoomShapedLine, width: CGFloat) -> CGFloat {
            line.pen(flush: alignment == .center ? 0.5 : 0, width: width)
        }
    }
}

extension LoomCoreTextBackend.Label.Span {
    public func replacingText(_ text: String, font: LoomFont? = nil) -> Self {
        var result = self
        result.text = text
        if let font { result.font = font }
        return result
    }
}

extension TextSystem {
    static func attributedLineWidth(_ line: LoomShapedLine) -> CGFloat {
        LoomTypesetter.lineWidth(line)
    }

    static func attributedLineContainsRightToLeftRuns(_ line: LoomShapedLine) -> Bool {
        line.containsRightToLeft
    }

    static func truncate(_ original: LoomShapedLine, maxWidth: CGFloat, truncation: LoomLineTruncation,
                         token: () -> LoomShapedLine) -> (line: LoomShapedLine, truncated: Bool, source: LoomShapedLine?) {
        let result = LoomTypesetter.truncate(original, maxWidth: maxWidth, truncation: truncation, token: token)
        return (result.line, result.truncated, result.truncated ? original : nil)
    }
}
