import Foundation
import LoomCore

struct Quoted: Hashable {
    let range: NSRange
    let quote: LoomQuote
    let title: Span?
}

struct QuoteBox {
    let frame: CGRect
    let quote: LoomQuote
    let title: TextBlock?

    var header: CGRect? { TextQuoteMetrics.headerFrame(in: frame, hasHeader: title != nil) }
}

extension LoomRun {
    var opensHeader: Bool { quote.map { TextQuoteMetrics.opensHeader(link: $0.link, header: $0.header) } ?? false }
}

extension TextBlock {
    func shift(width: Double, align: Align) -> Double {
        let free = max(0, width - Double(size.width))
        switch align {
        case .center: return smooth ? free / 2 : (free / 2).rounded()
        case .end: return free
        default: return 0
        }
    }
}

extension Typesetter.Content {
    var hasLinks: Bool { marks.contains { $0.link != nil } || quotes.contains { $0.title != nil && $0.quote.link != nil } }
}

extension Typesetter.Placed {
    var corner: CGPoint { CGPoint(x: Double(origin.x) + block.shift(width: width, align: align), y: Double(origin.y)) }

    func isHeader(_ p: CGPoint) -> Bool { block.quotes.contains { $0.header?.offsetBy(dx: corner.x, dy: corner.y).contains(p) ?? false } }

    var headers: [(text: String, target: String, frame: CGRect)] {
        block.quotes.compactMap { box in
            guard let target = box.quote.link, let frame = box.header else { return nil }
            return (box.quote.header ?? "", target, frame.offsetBy(dx: corner.x, dy: corner.y))
        }
    }
}

extension Typesetter {
    func quoted(_ rich: LoomRichText, _ font: FontSpec) -> [Quoted] {
        var font = font
        font.weight = "medium"
        return rich.quotes.map { range, quote in
            Quoted(range: range, quote: quote, title: quote.header.flatMap { $0.isEmpty ? nil : Span(text: $0, face: palette.face(font)) })
        }
    }
}

extension Painter {
    private func bar(_ quote: LoomQuote, _ frame: CGRect, _ color: Ink, _ tertiary: Ink?, _ c: Canvas) {
        let bar = TextQuoteMetrics.barFrame(in: frame), radius = TextQuoteStripes.radius(bar)
        func whole(_ ink: Ink) {
            if c.t.isStraight { return c.clipping(bar, Radii()) { $0.fill(frame, Radii(Double(radius)), ink) } }
            var corners = Radii()
            corners.tl = Double(radius)
            corners.bl = Double(radius)
            c.fill(bar, corners, ink)
        }
        guard let secondary = quote.secondary.map({ palette.ink($0, "accent") }) else { return whole(color) }
        let stripes = TextQuoteStripes(secondaryAlpha: CGFloat(secondary.a), hasTertiary: tertiary != nil)
        whole(stripes.isMonochrome ? color.faded(Double(TextQuoteStripes.monochromeBaseAlpha)) : color)
        func fill(_ ink: Ink, isTertiary: Bool) {
            for top in stripes.tops(in: bar, isTertiary: isTertiary) { c.fill(stripes.shape(top, in: bar), ink) }
        }
        fill(stripes.isMonochrome ? color : secondary, isTertiary: false)
        if let tertiary { fill(stripes.isMonochrome ? color.opaque(Double(TextQuoteStripes.monochromeTertiaryAlpha)) : tertiary, isTertiary: true) }
    }

    func quotes(_ placed: Typesetter.Placed, _ c: Canvas) {
        let radii = Radii(Double(TextQuoteMetrics.radius))
        for box in placed.block.quotes {
            let frame = box.frame.offsetBy(dx: placed.corner.x, dy: placed.corner.y), color = palette.ink(box.quote.color, "accent")
            let tertiary = box.quote.tertiary.map { palette.ink($0, "accent") }
            let fill = box.quote.code ? tertiary ?? color : color
            c.fill(frame, radii, fill.faded(Double(TextQuoteMetrics.backgroundAlpha(code: box.quote.code))))
            if let title = box.title, let header = box.header {
                var corners = radii
                corners.bl = 0
                corners.br = 0
                c.fill(CGRect(origin: frame.origin, size: header.size), corners, color.faded(Double(TextQuoteMetrics.headerFillAlpha)))
                let origin = TextQuoteMetrics.headerOrigin(in: frame, ascent: CGFloat(title.ascent), height: ceil(CGFloat(title.ascent + title.descent)))
                c.text(title, x: Double(origin.x), y: Double(origin.y) - (title.baselines.first ?? 0), width: Double(title.size.width), align: .start, tint: color)
            }
            if let icon = box.quote.icon, let size = images.size(icon) {
                draw(icon, c, TextQuoteMetrics.icon(size, in: frame, hasHeader: box.title != nil), Radii(), mode: "stretch", current: color, tint: color)
            }
            bar(box.quote, frame, color, tertiary, c)
        }
    }
}
