import Foundation
import LoomCore

extension LoomTheme: LoomTextPalette {}

extension LoomTextMetrics {
    public static func width(_ text: String, font spec: FontSpec, trailingWhitespace: Bool = true) -> CGFloat {
        TextSystem.backend.width(text, font: spec, trailingWhitespace: trailingWhitespace, palette: LoomTheme.light)
    }

    public static func drawingSize(_ text: String, font spec: FontSpec) -> CGSize {
        LoomCoreTextBackend.Label(text, font: font(spec)).size
    }

    public static func hostSize(_ text: String, font spec: FontSpec, maxWidth: CGFloat = .greatestFiniteMagnitude, lineLimit: Int? = nil) -> CGSize {
        TextSystem.backend.layout(LoomTextRequest(text, font: spec, maxWidth: maxWidth, lineLimit: lineLimit ?? 0), palette: LoomTheme.light)?.size ?? .zero
    }

    public static func lineHeight(_ spec: FontSpec) -> CGFloat {
        TextSystem.backend.lineHeight(spec, palette: LoomTheme.light)
    }

    public static func lineFrames(_ text: LoomRichText, font spec: FontSpec, width: CGFloat, lineLimit: Int? = nil) -> [CGRect] {
        guard let string = LoomSpanShaper.attributed(text, font: spec, color: nil, theme: .light, resolvesInk: false) else { return [] }
        return TextSystem.shapeAttributedParagraph(LoomCoreTextBackend.Label(input: string.text), width: width, lineLimit: lineLimit).lines.map(\.frame)
    }

    #if LOOM_PORTABLE
    public static func containerSize(_ text: String, font spec: FontSpec, width: CGFloat = .greatestFiniteMagnitude) -> CGSize {
        LoomTypesetter.Text(text, font: font(spec)).containerSize(width: width)
    }

    public static func singleLineHeight(_ spec: FontSpec) -> CGFloat {
        TextSystem.singleLineHeight(for: font(spec))
    }

    public static func lineFrames(_ text: String, font spec: FontSpec, width: CGFloat, lineLimit: Int? = nil) -> [CGRect] {
        lineFrames(LoomRichText(string: text, runs: []), font: spec, width: width, lineLimit: lineLimit)
    }
    #endif
}

extension TextSystem {

    #if LOOM_PORTABLE
    public static func singleLineHeight(for font: LoomFont) -> CGFloat {
        let height = LoomTextBaseline.lineHeight(font)
        return height + LoomTextBaseline.spacing(lineHeight: height)
    }
    #endif

    private static let backendLock = NSLock()
    private static var activeBackend: LoomTextBackend = LoomCoreTextBackend.shared

    public static var backend: LoomTextBackend {
        get {
            backendLock.lock()
            defer { backendLock.unlock() }
            return activeBackend
        }
        set {
            backendLock.lock()
            let previous = activeBackend
            activeBackend = newValue
            backendLock.unlock()
            withExtendedLifetime(previous) {}
        }
    }

    public static func layout(_ request: LoomTextRequest, palette: LoomTextPalette) -> LoomTextLayout? {
        backend.layout(request, palette: palette)
    }

    public static func shapeSpans(_ request: LoomTextRequest, theme: LoomTheme) -> LoomHostTextLayout? {
        (layout(request, palette: theme) as? LoomCoreTextLayout)?.host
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
