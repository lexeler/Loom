import Foundation
import LoomCore

extension LoomCoreTextBackend {
    static func markdown(_ md: LoomMarkdown, key k: TextKey, style: Style, theme: LoomTheme, inks: inout [TextInk]) -> Label {
        let hasColor = !md.links.isEmpty || (k.boldInk != nil && !md.bold.isEmpty)
        var base = style
        if hasColor { base.setInk(TextSystem.ink(k.ink, "text", &inks), color: theme.color(k.ink, default: "text")) }
        let rich = base.text(md.string)
        rich.beginEditing()
        if !md.bold.isEmpty {
            var spec = k.font
            spec.weight = k.markdown
            let bold = theme.font(spec)
            for r in md.bold { rich.addAttribute(.font, value: bold, range: r) }
        }
        if !k.linkWeight.isEmpty, !md.links.isEmpty {
            var spec = k.font
            spec.weight = k.linkWeight
            let font = theme.font(spec)
            for l in md.links { rich.addAttribute(.font, value: font, range: l.range) }
        }
        if hasColor {
            if let boldInk = k.boldInk {
                let color = theme.color(boldInk, default: "text"), index = TextSystem.ink(boldInk, "text", &inks)
                for r in md.bold { rich.paint(color, ink: index, r) }
            }
            if !md.links.isEmpty {
                let linkInk = k.linkInk ?? .token("link")
                let color = theme.color(linkInk, default: "accent"), index = TextSystem.ink(linkInk, "accent", &inks)
                for l in md.links { rich.paint(color, ink: index, l.range) }
            }
        }
        if k.strike { rich.useNativeColors() }
        rich.endEditing()
        return Label(storage: rich)
    }

    static func richLabel(_ rich: LoomRichText, _ k: TextKey, _ style: Style, _ baseFont: LoomFont, theme: LoomTheme, scale: CGFloat) -> (label: Label, backgrounds: [LoomSpanBackground<LoomColor>], backgroundInks: [ColorRef], inks: [TextInk], hiddenBackground: Bool, hasStrike: Bool, usedInks: [Int]?) {
        var backgrounds: [LoomSpanBackground<LoomColor>] = []
        var backgroundInks: [ColorRef] = []
        var inks: [TextInk] = []
        var hiddenBackground = false
        var hasStrike = false
        let colored = rich.runs.contains { $0.color != nil || $0.link != nil || $0.emoji != nil || $0.image != nil }
        let emojiAttrs = rich.runs.contains { $0.emoji != nil } ? style.hidden : nil
        var base = style
        if colored { base.setInk(TextSystem.ink(k.ink, "text", &inks), color: theme.color(k.ink, default: "text")) }
        let out = base.text(rich.string)
        out.beginEditing()
        var lastEnd = 0
        var allDisjoint = true
        var overwrittenLength = 0
        var usedMask: UInt64 = 0
        var usedExtra: Set<Int>?
        var fontCache: [FontSpec: LoomFont] = [:]
        var italicCache: [ObjectIdentifier: LoomFont] = [:]
        var colorCache: [ColorRef: (LoomColor, Int)] = [:]
        var cachedLink: (LoomColor, Int)?
        var bgCache: [ColorRef: LoomColor?] = [:]
        func noteUsed(_ index: Int) {
            if index < 64 {
                usedMask |= 1 &<< index
            } else {
                if usedExtra == nil { usedExtra = [] }
                usedExtra?.insert(index)
            }
        }
        for run in rich.runs where NSMaxRange(run.range) <= out.length {
            let disjoint = run.location >= lastEnd
            if !disjoint { allDisjoint = false }
            lastEnd = max(lastEnd, NSMaxRange(run.range))
            var font = baseFont
            if let style = run.style, let styled = theme.nativeFont(FontSpec(style: style, size: run.size.map { CGFloat($0) }, weight: run.weight)) {
                font = styled
            } else if run.weight != nil || run.mono || run.size != nil || run.code {
                var spec = k.font
                if let w = run.weight { spec.weight = w }
                if run.mono { spec.monospaced = true; spec.digits = nil }
                if let size = run.size { spec.size = CGFloat(size) } else if run.code { spec.size = max(1, (spec.size ?? baseFont.pointSize) - 1) }
                if let cached = fontCache[spec] {
                    font = cached
                } else {
                    let resolved = theme.font(spec)
                    fontCache[spec] = resolved
                    font = resolved
                }
            }
            if let name = run.fontName, let named = LoomFont.named(name, size: font.pointSize) {
                font = named
            }
            if run.style == nil || font === baseFont, run.rounded, #available(macOS 10.15, *), let r = font.loomRounded(size: font.pointSize) {
                font = r
            }
            if run.style == nil || font === baseFont, run.italic {
                let id = ObjectIdentifier(font)
                if let cached = italicCache[id] {
                    font = cached
                } else {
                    let slanted = font.italicized()
                    italicCache[id] = slanted
                    font = slanted
                }
            }
            if font !== baseFont { out.addAttribute(.font, value: font, range: run.range) }
            if let kern = run.kern { out.addAttribute(.kern, value: Double(kern), range: run.range) }
            if let name = run.image {
                out.addAttribute(LoomCoreTextBackend.colorKey, value: LoomColor.clear, range: run.range)
                out.removeAttribute(LoomCoreTextBackend.inkKey, range: run.range)
                overwrittenLength += run.length
                if let image = theme.images?(name) {
                    let placeholder = LoomTypesetter.line(out.attributedSubstring(from: run.range)).metrics.width
                    out.addAttribute(.kern, value: Double(CGFloat(image.width) / theme.resolvedImageScale(fallback: scale) - placeholder), range: run.range)
                }
            } else if run.emoji != nil {
                overwrittenLength += run.length
                if let emojiAttrs, disjoint, font === baseFont, run.kern == nil, !run.strike, !run.underline {
                    out.replaceFields(emojiAttrs, run.range)
                } else {
                    out.addAttribute(LoomCoreTextBackend.colorKey, value: LoomColor.clear, range: run.range)
                    out.removeAttribute(LoomCoreTextBackend.inkKey, range: run.range)
                }
            } else if let c = run.color {
                let resolved: (LoomColor, Int)
                if let cached = colorCache[c] {
                    resolved = cached
                } else {
                    let fresh = (theme.color(c, default: "text"), TextSystem.ink(c, "text", &inks))
                    colorCache[c] = fresh
                    resolved = fresh
                }
                out.paint(resolved.0, ink: resolved.1, run.range)
                if run.length > 0 {
                    overwrittenLength += run.length
                    noteUsed(resolved.1)
                }
            } else if run.link != nil {
                let resolved: (LoomColor, Int)
                if let cachedLink {
                    resolved = cachedLink
                } else {
                    let linkInk = k.linkInk ?? .token("link")
                    let fresh = (theme.color(linkInk, default: "accent"), TextSystem.ink(linkInk, "accent", &inks))
                    cachedLink = fresh
                    resolved = fresh
                }
                out.paint(resolved.0, ink: resolved.1, run.range)
                if run.length > 0 {
                    overwrittenLength += run.length
                    noteUsed(resolved.1)
                }
            }
            if run.strike {
                if run.length > 0 { hasStrike = true }
                out.addAttribute(.strikethroughStyle, value: 1, range: run.range)
            }
            if run.underline { out.addAttribute(LoomCoreTextBackend.underlineKey, value: true, range: run.range) }
            if let bg = run.background {
                let resolved: LoomColor?
                if let cached = bgCache[bg] {
                    resolved = cached
                } else {
                    let fresh = theme.colorOrNil(bg)
                    bgCache.updateValue(fresh, forKey: bg)
                    resolved = fresh
                }
                guard let color = resolved, color.alpha > 0 else {
                    if !bg.isLiteral { hiddenBackground = true }
                    continue
                }
                let background = LoomSpanBackground(run, range: run.range, color: color, ascent: font.lineAscent, descent: font.lineDescent)
                let pad = background.textGap
                backgrounds.append(background)
                backgroundInks.append(bg)
                if pad == 0 { continue }
                let last = out.mutableString.rangeOfComposedCharacterSequence(at: NSMaxRange(run.range) - 1)
                out.addAttribute(.kern, value: Double((run.kern.map { CGFloat($0) } ?? k.kern) + pad), range: last)
                if run.location > 0 {
                    let before = out.mutableString.rangeOfComposedCharacterSequence(at: run.location - 1)
                    let k0 = (out.attribute(.kern, at: before.location, effectiveRange: nil) as? Double) ?? 0
                    out.addAttribute(.kern, value: k0 + Double(pad), range: before)
                }
            }
        }
        if k.strike { out.useNativeColors() }
        out.endEditing()
        let usedInks: [Int]?
        if !colored {
            usedInks = []
        } else if allDisjoint {
            if overwrittenLength < out.length { noteUsed(0) }
            var list: [Int] = []
            list.reserveCapacity(inks.count)
            var bits = usedMask
            while bits != 0 {
                let index = bits.trailingZeroBitCount
                if index < inks.count { list.append(index) }
                bits &= bits &- 1
            }
            if let usedExtra {
                list.append(contentsOf: usedExtra.filter { $0 < inks.count }.sorted())
            }
            usedInks = list
        } else {
            usedInks = nil
        }
        return (Label(storage: out), backgrounds, backgroundInks, inks, hiddenBackground, hasStrike, usedInks)
    }
}

extension LoomCoreTextBackend.Label {
    public func extractingLinks() -> (label: Self, links: [(range: NSRange, target: String)], values: [Any]) {
        var links: [(range: NSRange, target: String)] = []
        var values: [Any] = []
        let range = NSRange(location: 0, length: storage.length)
        storage.enumerateAttribute(.link, in: range) { value, linkRange, _ in
            guard let value else { return }
            links.append((linkRange, String(values.count)))
            values.append(LoomAttributeValue.restored(value))
        }
        guard !values.isEmpty else { return (self, [], []) }
        let stripped = NSMutableAttributedString(attributedString: storage)
        stripped.removeAttribute(.link, range: range)
        return (Self(input: stripped), links, values)
    }

    func truncationInk(near index: Int) -> Int {
        TextSystem.attributedTruncationInk(storage, near: index)
    }

    func extractingStrikes(base: LoomFont) -> (Self, [LoomLegacyStrike]) {
        let (result, strikes) = LoomLegacyStrike.extractStrikes(storage, base: base)
        return (Self(storage: result), strikes)
    }

    var hasStrike: Bool {
        var range = NSRange()
        while NSMaxRange(range) < storage.length {
            let index = NSMaxRange(range)
            if storage.attribute(.strikethroughStyle, at: index, effectiveRange: &range) != nil { return true }
        }
        return false
    }
}

extension TextSystem {
    static func attributedTruncationInk(_ text: NSAttributedString, near index: Int) -> Int {
        var range = NSRange()
        var position = index
        while position >= 0 {
            if let ink = text.attribute(LoomCoreTextBackend.inkKey, at: position, effectiveRange: &range) as? Int { return ink }
            position = range.location - 1
        }
        position = index + 1
        while position < text.length {
            if let ink = text.attribute(LoomCoreTextBackend.inkKey, at: position, effectiveRange: &range) as? Int { return ink }
            position = NSMaxRange(range)
        }
        return 0
    }
}

extension NSMutableAttributedString {
    func paint(_ color: LoomColor, ink: Int, _ range: NSRange) {
        addAttribute(LoomCoreTextBackend.colorKey, value: color, range: range)
        addAttribute(LoomCoreTextBackend.inkKey, value: ink, range: range)
    }
}
