import Foundation
import LoomCore

extension TextSystem {
    static let quoteRadius = TextQuoteMetrics.radius
    static let quoteBar = TextQuoteMetrics.bar
    static let quoteHeaderBar = TextQuoteMetrics.headerBar
    static let quoteHeaderInset = TextQuoteMetrics.headerInset

    static func quotedLines(_ breaker: LoomTypesetter.Breaker, text: NSAttributedString, width: CGFloat, limit: Int, quotes: [(range: NSRange, quote: LoomQuote)], lineHeight: CGFloat, spacing: CGFloat, truncation: Int, attrs: LoomCoreTextBackend.Style, font: FontSpec, theme: LoomTheme) -> (lines: [LoomShapedLine], origins: [CGPoint], width: CGFloat, height: CGFloat, truncated: Bool, boxes: [TextQuote], source: LoomShapedLine?) {
        let headers = quoteHeaderLines(quotes, font: font, theme: theme)
        let lift = attrs.font.map { LoomTextBaseline.lift($0, lineHeight: lineHeight, spacing: spacing) } ?? 0
        let mode: LoomLineTruncation = truncation == 1 ? .middle : (truncation == 2 ? .start : .end)
        let layout = TextQuoteLayout(breaker, length: breaker.length, width: width, limit: limit, quotes: quotes, headerWidths: headers.map { $0?.width },
                                     lineHeight: lineHeight, spacing: spacing, lift: lift, clips: truncation == Int(TextKey.clip)) { start, original, room in
            breaker.paragraphEndLine(text, from: start, maxWidth: room, truncation: mode) { attrs.truncationToken }.map { ($0, true) }
                ?? LoomTypesetter.truncate(original, maxWidth: room, truncation: mode) { attrs.truncationToken }
        }
        let boxes = layout.boxes.map { rect in
            let quote = quotes[rect.quote].quote
            let header = headers[rect.quote]
            return TextQuote(frame: rect.frame, color: theme.color(quote.color, default: "accent"), secondary: quote.secondary.map { theme.color($0, default: "accent") }, tertiary: quote.tertiary.map { theme.color($0, default: "accent") }, icon: quote.icon.flatMap { theme.images?($0) },
                             code: quote.code, header: header?.line, headerText: quote.header, headerAscent: header?.ascent ?? 0, headerHeight: header?.height ?? 0, link: quote.link)
        }
        return (layout.lines, layout.origins, layout.width, layout.height, layout.truncated, boxes, layout.source)
    }

    static func quoteHeaderLines(_ quotes: [(range: NSRange, quote: LoomQuote)], font: FontSpec, theme: LoomTheme) -> [(line: LoomShapedLine, width: CGFloat, ascent: CGFloat, height: CGFloat)?] {
        guard quotes.contains(where: { $0.quote.header != nil }) else { return Array(repeating: nil, count: quotes.count) }
        var spec = font
        spec.weight = "medium"
        let font = theme.font(spec)
        return quotes.map { entry in
            guard let title = entry.quote.header, !title.isEmpty else { return nil }
            let line = LoomCoreTextBackend.line(title, font: font, ink: theme.color(entry.quote.color, default: "accent"))
            return (line, ceil(line.metrics.width), font.ascender, ceil(font.ascender - font.descender))
        }
    }
}
