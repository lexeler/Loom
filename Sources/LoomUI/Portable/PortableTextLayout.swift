#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomGeometry

public final class LoomCoreTextLayout: LoomTextLayout {
    public let host: LoomHostTextLayout
    public let lineGeometry: [LoomTextLine]
    public let truncated: Bool
    public let selectionText: NSAttributedString?
    public let paragraph: TextSystem.AttributedParagraphShape?

    init(host: LoomHostTextLayout, truncated: Bool, selectionText: NSAttributedString?, paragraph: TextSystem.AttributedParagraphShape?) {
        (self.host, self.truncated, self.selectionText, self.paragraph) = (host, truncated, selectionText, paragraph)
        lineGeometry = zip(host.lines, host.origins).map { line, origin in
            LoomTextLine(range: line.characterRange, origin: origin, width: line.metrics.inkWidth, rightToLeft: line.containsRightToLeft, glyphCount: line.glyphCount)
        }
    }

    public var size: CGSize { host.size }
    public var lineHeight: CGFloat { host.lineHeight }

    public func characterIndex(at point: CGPoint) -> Int? {
        guard !lineGeometry.isEmpty else { return nil }
        let index = (0 ..< lineGeometry.count - 1).first { point.y < (lineGeometry[$0].origin.y + lineGeometry[$0 + 1].origin.y) / 2 } ?? lineGeometry.count - 1
        return host.lines[index].character(at: CGPoint(x: point.x - lineGeometry[index].origin.x, y: 0))
    }

    public func offset(ofCharacter index: Int) -> CGPoint? {
        guard index >= 0, index <= host.string.length else { return nil }
        let inside = lineGeometry.firstIndex { NSLocationInRange(index, $0.range) }
        guard let line = inside ?? lineGeometry.lastIndex(where: { NSMaxRange($0.range) == index }) else { return nil }
        let origin = lineGeometry[line].origin
        return CGPoint(x: origin.x + host.lines[line].caret(at: index).primary, y: origin.y)
    }
}

extension LoomCoreTextBackend: LoomTextBackend {
    public static let shared = LoomCoreTextBackend()

    public func layout(_ request: LoomTextRequest, palette: LoomTextPalette) -> LoomTextLayout? {
        coreLayout(request, theme: palette as? LoomTheme ?? .light)
    }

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
