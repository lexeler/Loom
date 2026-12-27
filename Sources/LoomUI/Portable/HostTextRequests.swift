import Foundation
import LoomCore

private struct LineFrameKey: Hashable {
    let bytes: [UInt8]
    let font: FontSpec
    let width: CGFloat
    let limit: Int?
}

private enum LineFrames {
    private static let lock = NSLock()
    private static var revision = 0
    private static var frames = LoomTextMeasure.MeasureCache<LineFrameKey, [CGRect]>(limit: 256)

    static func value(for key: LineFrameKey, revision wanted: Int) -> [CGRect]? {
        lock.withLock { revision == wanted ? frames[key] : nil }
    }

    static func insert(_ value: [CGRect], for key: LineFrameKey, revision current: Int) {
        lock.withLock {
            guard current >= revision else { return }
            if current != revision {
                frames = .init(limit: 256)
                revision = current
            }
            frames.insert(value, for: key)
        }
    }
}

extension LoomTextMetrics {
    public static func width(_ text: String, font spec: FontSpec, trailingWhitespace: Bool = true) -> CGFloat {
        LoomCoreTextBackend.shared.width(text, font: spec, trailingWhitespace: trailingWhitespace, palette: .light)
    }

    public static func drawingSize(_ text: String, font spec: FontSpec) -> CGSize {
        LoomCoreTextBackend.Label(text, font: font(spec)).size
    }

    public static func hostSize(_ text: String, font spec: FontSpec, maxWidth: CGFloat = .greatestFiniteMagnitude, lineLimit: Int? = nil) -> CGSize {
        LoomCoreTextBackend.shared.coreLayout(LoomTextRequest(text, font: spec, maxWidth: maxWidth, lineLimit: lineLimit ?? 0), theme: .light)?.size ?? .zero
    }

    public static func lineHeight(_ spec: FontSpec) -> CGFloat {
        LoomTextBaseline.lineHeight(font(spec, theme: .light))
    }

    public static func containerSize(_ text: String, font spec: FontSpec, width: CGFloat = .greatestFiniteMagnitude) -> CGSize {
        LoomTypesetter.Text(text, font: font(spec)).containerSize(width: width)
    }

    public static func singleLineHeight(_ spec: FontSpec) -> CGFloat {
        TextSystem.singleLineHeight(for: font(spec))
    }

    public static func lineFrames(_ text: LoomRichText, font spec: FontSpec, width: CGFloat, lineLimit: Int? = nil) -> [CGRect] {
        guard let string = LoomSpanShaper.attributed(text, font: spec, color: nil, theme: .light, resolvesInk: false) else { return [] }
        return TextSystem.shapeAttributedParagraph(LoomCoreTextBackend.Label(input: string.source), width: width, lineLimit: lineLimit).lines.map(\.frame)
    }

    public static func lineFrames(_ text: String, font spec: FontSpec, width: CGFloat, lineLimit: Int? = nil) -> [CGRect] {
        func measure() -> [CGRect] {
            lineFrames(LoomRichText(string: text, runs: []), font: spec, width: width, lineLimit: lineLimit)
        }
        guard text.utf8.count <= 256, width.isFinite else { return measure() }
        let key = LineFrameKey(bytes: Array(text.utf8), font: spec, width: width, limit: lineLimit)
        let epoch = fontsRevision
        if let cached = LineFrames.value(for: key, revision: epoch) { return cached }
        let result = measure()
        if fontsRevision == epoch { LineFrames.insert(result, for: key, revision: epoch) }
        return result
    }
}

extension TextSystem {
    public static func singleLineHeight(for font: LoomFont) -> CGFloat {
        let height = LoomTextBaseline.lineHeight(font)
        return height + LoomTextBaseline.spacing(lineHeight: height)
    }

    public static func shapeSpans(_ request: LoomTextRequest, theme: LoomTheme) -> LoomHostTextLayout? {
        LoomCoreTextBackend.shared.coreLayout(request, theme: theme)?.host
    }

    public static func shapeSpans(_ text: LoomRichText, font: FontSpec, color: ColorRef? = nil, theme: LoomTheme, maxWidth: CGFloat,
                                  alignment: LoomTextAlignment = .natural, lineLimit: Int? = nil,
                                  truncation: LoomTextTruncation = .end) -> LoomHostTextLayout? {
        shapeSpans(text.runs.isEmpty ? LoomParsedSpans(plain: text.string) : LoomParsedSpans(text), font: font, color: color, theme: theme,
                   maxWidth: maxWidth, alignment: alignment, lineLimit: lineLimit, truncation: truncation)
    }

    public static func shapeSpans(_ text: LoomParsedSpans, font: FontSpec, color: ColorRef? = nil, theme: LoomTheme, maxWidth: CGFloat,
                                  alignment: LoomTextAlignment = .natural, lineLimit: Int? = nil,
                                  truncation: LoomTextTruncation = .end) -> LoomHostTextLayout? {
        let request = LoomTextRequest(text: text, font: font, color: color, maxWidth: maxWidth, lineLimit: lineLimit ?? 0,
                                      alignment: alignment, truncation: truncation)
        return shapeSpans(request, theme: theme)
    }

    public static func shapeSpans(_ text: String, font: FontSpec, color: ColorRef? = nil, theme: LoomTheme, maxWidth: CGFloat,
                                  alignment: LoomTextAlignment = .natural, lineLimit: Int? = nil,
                                  truncation: LoomTextTruncation = .end) -> LoomHostTextLayout? {
        shapeSpans(LoomParsedSpans(plain: text), font: font, color: color, theme: theme, maxWidth: maxWidth, alignment: alignment,
                   lineLimit: lineLimit, truncation: truncation)
    }
}
