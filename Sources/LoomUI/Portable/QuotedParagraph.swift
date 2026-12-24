import Foundation
import LoomCore

extension LoomCoreTextBackend {
    public struct QuotedParagraph {
        public struct Quote {
            public let range: NSRange
            public let style: LoomQuote
            public let main: LoomColor
            public let secondary: LoomColor?
            public let tertiary: LoomColor?
            public let header: LabelLayout?
        }

        public static let headerHeight: CGFloat = 20
        public static let trailingGap: CGFloat = 20

        public let label: Label
        public let quotes: [Quote]
        public let emojis: [(range: NSRange, id: String)]
        public let links: [(range: NSRange, target: String)]

        public var blocks: [TextSystem.AttributedParagraphBlock] {
            quotes.enumerated().map { index, quote in
                let header = quote.header.map { CGSize(width: $0.size.width, height: Self.headerHeight) } ?? .zero
                return .init(range: quote.range, padding: CGFloat(quote.style.space), trailingInset: Self.trailingGap, headerSize: header, id: index)
            }
        }

        public var paragraph: TextSystem.AttributedParagraph {
            let embedded = emojis.map(\.range)
            return TextSystem.AttributedParagraph(label, blocks: blocks, embeddedRanges: embedded, undecoratedRanges: embedded)
        }
    }

    public static func quotedParagraph(_ spans: LoomParsedSpans, font: LoomFont, ink: LoomColor, faces: NativeFaces, headerFont: LoomFont) -> QuotedParagraph? {
        let rich = spans.rich
        var stripped = rich
        stripped.runs = rich.runs.map { run in
            var copy = run
            copy.quote = nil
            return copy
        }
        guard let attributed = LoomSpanShaper.attributed(stripped, font: FontSpec(size: font.pointSize), color: nil, theme: .light, resolvesInk: true,
                                                         nativeFont: font, nativeInk: ink, nativeFaces: faces) else { return nil }
        let length = attributed.text.length
        let struck = rich.runs.filter { $0.strike && $0.emoji == nil && $0.location >= 0 && $0.length > 0 && NSMaxRange($0.range) <= length }
        let text: NSAttributedString
        if struck.isEmpty {
            text = attributed.text
        } else {
            let marked = NSMutableAttributedString(attributedString: attributed.text)
            for run in struck { marked.addAttribute(.strikethroughStyle, value: true, range: run.range) }
            text = marked
        }
        let quotes = rich.quotes.compactMap { item -> QuotedParagraph.Quote? in
            guard item.range.location >= 0, item.range.length > 0, NSMaxRange(item.range) <= length else { return nil }
            let main = faces.ink(item.quote.color) ?? ink
            let header = item.quote.header.map { LabelLayout(Label($0, font: headerFont, color: main)) }
            return .init(range: item.range, style: item.quote, main: main, secondary: item.quote.secondary.flatMap { faces.ink($0) },
                         tertiary: item.quote.tertiary.flatMap { faces.ink($0) }, header: header)
        }
        return QuotedParagraph(label: Label(input: text), quotes: quotes, emojis: attributed.emojis, links: attributed.links)
    }
}
