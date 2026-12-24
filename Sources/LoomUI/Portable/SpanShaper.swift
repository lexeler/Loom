import Foundation
import LoomCore
import LoomGeometry

enum LoomTextInk {
    static let singleLine = 1

    #if !LOOM_PORTABLE
    static func value(_ color: LoomColor) -> Any { LoomNativeTextInk.value(color) }
    #else
    static func value(_ color: LoomColor) -> Any { color }
    #endif
}

extension LoomCoreTextBackend {
    public struct NativeFaces: Hashable {
        public let bold: LoomFont
        public let italic: LoomFont
        public let boldItalic: LoomFont
        public let mono: LoomFont
        public let inks: [String: LoomColor]
        public let named: [String: LoomFont]

        public init(bold: LoomFont, italic: LoomFont, boldItalic: LoomFont, mono: LoomFont, inks: [String: LoomColor] = [:], named: [String: LoomFont] = [:]) {
            self.bold = bold
            self.italic = italic
            self.boldItalic = boldItalic
            self.mono = mono
            self.inks = inks
            self.named = named
        }

        func ink(_ color: ColorRef?) -> LoomColor? {
            guard case let .token(name)? = color else { return nil }
            return inks[name]
        }

        func face(for run: LoomRun) -> LoomFont? {
            if let name = run.fontName, let face = named[name] { return face }
            if run.mono || run.code { return mono }
            if run.weight != nil { return run.italic ? boldItalic : bold }
            return run.italic ? italic : nil
        }
    }
}

enum LoomSpanShaper {
    struct Attributed {
        let text: NSAttributedString
        let links: [(range: NSRange, target: String)]
        let emojis: [(range: NSRange, id: String)]
    }

    static func supports(_ run: LoomRun, native: Bool, allowsQuotes: Bool) -> Bool {
        run.background == nil && run.image == nil && (allowsQuotes || run.quote == nil) && (native || !run.spoiler) && (native || !run.underline) && !run.badge && !run.block
    }

    static func attributed(_ rich: LoomRichText, font spec: FontSpec, color: ColorRef?, theme: LoomTheme, resolvesInk: Bool,
                           nativeFont: LoomFont? = nil, nativeInk: LoomColor? = nil, nativeFaces: LoomCoreTextBackend.NativeFaces? = nil, allowsQuotes: Bool = false) -> Attributed? {
        let length = rich.string.utf16.count
        let baseFont = nativeFont ?? LoomTextMetrics.font(spec, theme: theme)
        var base: [NSAttributedString.Key: Any] = [.font: baseFont]
        if resolvesInk { base[.foregroundColor] = LoomTextInk.value(nativeInk ?? theme.color(color, default: "text")) }
        if rich.runs.isEmpty || (rich.runs.count == 1 && rich.runs[0].isPlain) {
            return Attributed(text: NSAttributedString(string: rich.string, attributes: base), links: [], emojis: [])
        }
        let out = NSMutableAttributedString(string: rich.string, attributes: base)
        var links: [(range: NSRange, target: String)] = []
        var emojis: [(range: NSRange, id: String)] = []
        for run in rich.runs {
            guard supports(run, native: nativeFaces != nil, allowsQuotes: allowsQuotes) else { return nil }
            guard run.location >= 0, run.length > 0, run.length <= length - run.location else { continue }
            let range = run.range
            if let face = nativeFaces?.face(for: run) {
                out.addAttribute(.font, value: face, range: range)
            } else if run.weight != nil || run.mono || run.size != nil || run.code || run.rounded || run.italic || run.fontName != nil {
                var variant = spec
                if let weight = run.weight { variant.weight = weight }
                if run.mono { variant.monospaced = true; variant.digits = nil }
                if let size = run.size {
                    variant.size = CGFloat(size)
                } else if run.code {
                    variant.size = max(1, (variant.size ?? baseFont.pointSize) - 1)
                }
                var font = LoomTextMetrics.font(variant, theme: theme)
                if let name = run.fontName, let named = LoomFont.named(name, size: font.pointSize) {
                    font = named
                }
                if run.rounded, #available(macOS 10.15, *), let rounded = font.loomRounded(size: font.pointSize) {
                    font = rounded
                }
                if run.italic {
                    font = font.italicized()
                }
                if font !== baseFont { out.addAttribute(.font, value: font, range: range) }
            }
            if let kern = run.kern { out.addAttribute(.kern, value: CGFloat(kern), range: range) }
            if let id = run.emoji {
                emojis.append((range, id))
                if resolvesInk { out.addAttribute(.foregroundColor, value: LoomTextInk.value(.clear), range: range) }
            } else if let target = run.link {
                LoomMarkdown.appendLink(target, range: range, to: &links)
                if resolvesInk, let ink = nativeFaces?.ink(run.color ?? .token("link")) {
                    out.addAttribute(.foregroundColor, value: LoomTextInk.value(ink), range: range)
                } else if resolvesInk {
                    let ink = run.color.map { theme.color($0, default: "accent") } ?? theme.color(.token("link"), default: "accent")
                    out.addAttribute(.foregroundColor, value: LoomTextInk.value(ink), range: range)
                }
            } else if resolvesInk, let ink = nativeFaces?.ink(run.color) {
                out.addAttribute(.foregroundColor, value: LoomTextInk.value(ink), range: range)
            } else if let ink = run.color, resolvesInk {
                out.addAttribute(.foregroundColor, value: LoomTextInk.value(theme.color(ink, default: "text")), range: range)
            }
            if run.strike, nativeFaces == nil { out.addAttribute(.strikethroughStyle, value: LoomTextInk.singleLine, range: range) }
            if run.underline { out.addAttribute(.underlineStyle, value: LoomTextInk.singleLine, range: range) }
        }
        return Attributed(text: out, links: links, emojis: emojis)
    }
}
