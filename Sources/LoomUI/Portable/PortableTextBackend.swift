#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomGeometry

public enum LoomLabelAlignment: Int {
    case left, right, center, justified, natural

    var text: LoomTextAlignment {
        switch self {
        case .left, .justified: return .leading
        case .right: return .trailing
        case .center: return .center
        case .natural: return .natural
        }
    }
}

public enum LoomLabelLineBreak: Int {
    case byWordWrapping, byCharWrapping, byClipping, byTruncatingHead, byTruncatingTail, byTruncatingMiddle
}

public final class LoomCoreTextBackend {
    static let alignmentKey = NSAttributedString.Key("LoomAlignment")
    static let hostLayoutVouchedKeys: Set<String> = []
    #if canImport(CoreText)
    static let colorKey = NSAttributedString.Key("CTForegroundColor")
    #else
    static let colorKey = NSAttributedString.Key.foregroundColor
    #endif

    public static func line(_ text: String, font: LoomFont? = nil, ink: LoomColor? = nil, kern: CGFloat? = nil, fromContext: Bool = false) -> LoomShapedLine {
        Label(text, font: font ?? .systemFont(ofSize: 12), color: fromContext ? nil : ink, kern: kern).line
    }

    public static func fittedLine(_ text: String, font: LoomFont, ink: LoomColor? = nil, kern: CGFloat? = nil, width: CGFloat) -> LoomShapedLine {
        let full = Label(text, font: font, color: ink, kern: kern)
        return full.stacked(width: width, mode: .singleLine)?.lines.first ?? full.line
    }
}

extension LoomCoreTextBackend.Label {
    public init(_ text: String, font: LoomFont, color: LoomColor? = nil, alignment: LoomLabelAlignment? = nil, lineBreak: LoomLabelLineBreak? = nil, kern: CGFloat? = nil) {
        var span = Span(text, font: font, color: color)
        span.alignment = alignment
        span.kern = kern
        self.init(spans: [span], color: nil)
    }

    public init(input: NSAttributedString) {
        self.init(storage: LoomCoreTextBackend.shaped(input))
    }

    public init(spans: [Span]) { self.init(spans: spans, color: .black) }

    public init(spans: [Span], color: LoomColor?) {
        let result = NSMutableAttributedString(string: "")
        for span in spans where !span.text.isEmpty { result.append(NSAttributedString(string: span.text, attributes: span.fields(fallback: color))) }
        self.init(storage: result)
    }

    public var size: CGSize { stacked(width: .greatestFiniteMagnitude)?.size ?? .zero }
    public var typesetter: LoomTypesetter.Breaker { LoomTypesetter.breaker(storage) }
    public var line: LoomShapedLine { LoomTypesetter.line(storage) }

    public func foreground(at index: Int) -> LoomColor? {
        index >= 0 && index < length ? LoomColor.attribute(storage.attribute(LoomCoreTextBackend.colorKey, at: index, effectiveRange: nil)) : nil
    }

    public func replacingForeground(_ color: LoomColor) -> Self {
        let result = NSMutableAttributedString(attributedString: storage)
        result.addAttribute(LoomCoreTextBackend.colorKey, value: color, range: NSRange(location: 0, length: result.length))
        return Self(input: result)
    }

    public func layout(width: CGFloat, lineLimit: Int? = nil, alignment: LoomTextAlignment = .leading, truncation: LoomLineTruncation = LoomCoreTextBackend.truncation(.end)) -> LoomHostTextLayout? {
        host(stacked(width: width, lineLimit: lineLimit, alignment: alignment, truncation: truncation))
    }

    public func singleLine(maxWidth: CGFloat) -> LoomHostTextLayout? {
        host(stacked(width: maxWidth, alignment: .center, mode: .singleLine))
    }

    func shapeLayout(lineLimit: Int, truncation: LoomLineTruncation, width: CGFloat, alignment: LoomTextAlignment) -> LoomCoreTextBackend.Shaped? {
        stacked(width: width, lineLimit: lineLimit, alignment: alignment, truncation: truncation)
    }

    func stacked(width: CGFloat, lineLimit: Int? = nil, alignment: LoomTextAlignment = .leading, truncation: LoomLineTruncation = .end, mode: LoomTextLineMode = .standard, wrapsBeforeTruncating: Bool = false) -> LoomCoreTextBackend.Shaped? {
        LoomCoreTextBackend.stacked(storage, width: width, lineLimit: lineLimit, alignment: alignment, truncation: truncation, mode: mode, wrapsBeforeTruncating: wrapsBeforeTruncating)
    }

    private func host(_ stacked: LoomCoreTextBackend.Shaped?) -> LoomHostTextLayout? {
        stacked.flatMap {
            LoomHostTextLayout(lines: $0.lines, origins: $0.origins, size: $0.size, lineHeight: $0.lineHeight, string: string, paletteIdentity: 0, supported: true)
        }
    }

    public struct Span {
        public var text: String
        public var font: LoomFont?
        public var color: LoomColor?
        public var background: LoomColor?
        public var underline = false
        public var strikethrough = false
        public var baseline: Double?
        public var link: String?
        public var linkValue: Any?
        public var spacer: Spacer?
        public var alignment: LoomLabelAlignment?
        public var underlineStyle: Int?
        public var strikeStyle: Int?
        public var inkFromContext = false
        public var identity: Int?
        public var kern: CGFloat?

        public init(_ text: String, font: LoomFont?, color: LoomColor? = nil, underline: Bool = false) {
            self.color = color
            self.underline = underline
            self.text = text
            self.font = font
        }

        fileprivate func fields(fallback: LoomColor?) -> [NSAttributedString.Key: Any] {
            var fields: [NSAttributedString.Key: Any] = [:]
            fields[.font] = font
            fields[LoomCoreTextBackend.colorKey] = inkFromContext ? nil : color ?? fallback
            fields[.init("LoomSpanIdentity")] = identity
            fields[LoomCoreTextBackend.alignmentKey] = alignment?.rawValue
            fields[.underlineStyle] = underline ? 1 : underlineStyle
            fields[.strikethroughStyle] = strikethrough ? 1 : strikeStyle
            fields[.backgroundColor] = background
            fields[.baselineOffset] = baseline
            fields[.link] = (linkValue ?? link).map(LoomAttributeValue.stored)
            fields[LoomTypesetter.spacerKey] = spacer.flatMap(LoomTypesetter.field)
            fields[.kern] = kern.map(Double.init)
            return fields
        }
    }
}
#endif
