#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomGeometry

extension LoomCoreTextBackend: LoomTextBackend {
    public func lineHeight(_ font: FontSpec, palette: LoomTextPalette) -> CGFloat {
        let resolved = LoomTextMetrics.font(font, theme: palette as? LoomTheme)
        return floor(resolved.ascender - resolved.descender)
    }

    public func width(_ text: String, font: FontSpec, trailingWhitespace: Bool, palette: LoomTextPalette) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let metrics = Label(text, font: LoomTextMetrics.font(font, theme: palette as? LoomTheme)).line.metrics
        return trailingWhitespace ? metrics.width : metrics.inkWidth
    }

    public func coreLayout(_ request: LoomTextRequest, theme: LoomTheme, nativeFont: LoomFont? = nil, nativeInk: LoomColor? = nil,
                           nativeFaces: NativeFaces? = nil) -> LoomCoreTextLayout? {
        guard !request.text.string.isEmpty, request.maxWidth.isFinite, request.maxWidth > 0,
              let attributed = LoomSpanShaper.attributed(request.text.rich, font: request.font, color: request.color, theme: theme, resolvesInk: true, nativeFont: nativeFont,
                                                         nativeInk: nativeInk, nativeFaces: nativeFaces, allowsQuotes: request.lineMode == .standard) else { return nil }
        let label = Label(input: attributed.text), lineLimit = request.lineLimit == 0 ? nil : request.lineLimit
        var emojis: [(range: NSRange, id: String, rect: CGRect)]
        var paragraph: TextSystem.AttributedParagraphShape?
        let lines: [LoomShapedLine], origins: [CGPoint], size: CGSize, lineHeight: CGFloat, truncated: Bool
        if request.lineMode == .textView || !request.text.rich.quotes.isEmpty {
            var options = TextSystem.AttributedParagraphOptions()
            options.rules = .textView
            options.lineLimit = lineLimit
            options.truncation = Self.truncation(request.truncation)
            options.penFlush = request.alignment == .center ? 0.5 : request.alignment == .trailing ? 1 : 0
            options.embeddedPixelScale = request.pixelScale
            let blocks = request.text.rich.quotes.enumerated().map { index, item in
                TextSystem.AttributedParagraphBlock(range: item.range, padding: CGFloat(item.quote.space), trailingInset: QuotedParagraph.trailingGap, headerSize: .zero, id: index)
            }
            let embedded = attributed.emojis.map(\.range)
            let shape = TextSystem.AttributedParagraph(label, blocks: blocks, embeddedRanges: embedded, undecoratedRanges: embedded).shape(width: request.maxWidth, options: options)
            guard !shape.lines.isEmpty else { return nil }
            (lines, origins, size, lineHeight, truncated) = (shape.lines.map(\.line), shape.glyphOrigins(), shape.size, shape.lineHeight, shape.truncated)
            emojis = shape.embeddedItems.compactMap { attributed.emojis.indices.contains($0.index) ? ($0.range, attributed.emojis[$0.index].id, $0.rect) : nil }
            paragraph = shape
        } else {
            guard let stacked = label.stacked(width: request.maxWidth, lineLimit: lineLimit, alignment: request.alignment, truncation: Self.truncation(request.truncation), mode: request.lineMode, wrapsBeforeTruncating: request.wrapsBeforeTruncating) else { return nil }
            (lines, origins, size, lineHeight, truncated) = (stacked.lines, stacked.origins, stacked.size, stacked.lineHeight, stacked.truncated)
            let placed = attributed.emojis.filter { $0.range.location >= 0 && $0.range.length > 0 && NSMaxRange($0.range) <= label.length }
            let rects = placed.isEmpty ? [] : LoomEmbeddedText.rects(placed.map(\.range), lines: lines, origins: origins)
            emojis = zip(placed, rects).compactMap { emoji, rect in rect.map { (emoji.range, emoji.id, $0) } }
        }
        guard var host = LoomHostTextLayout(lines: lines, origins: origins, size: size, lineHeight: lineHeight, string: attributed.text.string,
                                            paletteIdentity: theme.identity, supported: true, emojis: emojis) else { return nil }
        if !request.text.isPlain { host.attach(request.text, quotes: [], scale: theme.resolvedImageScale(fallback: request.pixelScale ?? 2)) }
        if !attributed.links.isEmpty { host = host.withLinks(attributed.links, paletteIdentity: theme.identity) }
        return LoomCoreTextLayout(host: host, truncated: truncated, selectionText: nativeFont == nil ? nil : attributed.text, paragraph: paragraph)
    }
}
#endif
