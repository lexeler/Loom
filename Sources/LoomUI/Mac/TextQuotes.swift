import Foundation
import LoomCore

extension TextBox {
    func drawQuotes(in ctx: CGContext, fills: LoomTextFills = LoomTextFills()) {
        let radius = TextSystem.quoteRadius
        for q in quotes {
            let frame = q.frame
            let fill = q.code ? (q.tertiary ?? q.color) : q.color
            ctx.setFillColor(fill.copy(alpha: fill.alpha * (q.code ? 0.25 : 0.1)) ?? fill)
            fills.roundedRect(frame, radius: radius, in: ctx)
            if let line = q.header, let bar = q.headerFrame {
                let path = CGMutablePath()
                path.move(to: CGPoint(x: bar.minX, y: bar.maxY))
                path.addLine(to: CGPoint(x: bar.minX, y: bar.minY + radius))
                path.addArc(tangent1End: CGPoint(x: bar.minX, y: bar.minY), tangent2End: CGPoint(x: bar.minX + radius, y: bar.minY), radius: radius)
                path.addLine(to: CGPoint(x: bar.maxX - radius, y: bar.minY))
                path.addArc(tangent1End: CGPoint(x: bar.maxX, y: bar.minY), tangent2End: CGPoint(x: bar.maxX, y: bar.minY + radius), radius: radius)
                path.addLine(to: CGPoint(x: bar.maxX, y: bar.maxY))
                path.closeSubpath()
                ctx.setFillColor(q.color.copy(alpha: q.color.alpha * 0.2) ?? q.color)
                ctx.addPath(path)
                ctx.fillPath()
                line.draw(in: ctx, at: CGPoint(x: bar.minX + TextSystem.quoteHeaderInset, y: bar.minY + TextQuoteMetrics.headerBaseline(ascent: q.headerAscent, height: q.headerHeight)))
            }
            if let icon = q.icon {
                let size = CGSize(width: CGFloat(icon.width) / imageScale, height: CGFloat(icon.height) / imageScale)
                let rect = TextQuoteMetrics.icon(size, in: frame, hasHeader: q.header != nil)
                ctx.saveGState()
                ctx.translateBy(x: rect.midX, y: rect.midY)
                ctx.scaleBy(x: 1, y: -1)
                ctx.translateBy(x: -rect.midX, y: -rect.midY)
                ctx.clip(to: rect, mask: icon)
                ctx.setFillColor(q.color)
                ctx.fill(rect)
                ctx.restoreGState()
            }
            ctx.saveGState()
            LoomHostTextLayout.drawQuoteBar(ctx, frame: frame, radius: radius, lineWidth: TextSystem.quoteBar, tint: q.color, secondary: q.secondary, tertiary: q.tertiary)
            ctx.restoreGState()
        }
    }
}

public extension LoomHostTextLayout {
    static func drawQuoteBar(_ ctx: CGContext, frame: CGRect, radius: CGFloat, lineWidth: CGFloat, tint: CGColor, secondary: CGColor?, tertiary: CGColor?) {
        let bar = CGRect(x: frame.minX, y: frame.minY, width: lineWidth, height: frame.height)
        ctx.move(to: CGPoint(x: bar.minX, y: bar.minY + radius))
        ctx.addArc(tangent1End: CGPoint(x: bar.minX, y: bar.minY), tangent2End: CGPoint(x: bar.minX + radius, y: bar.minY), radius: radius)
        ctx.addLine(to: CGPoint(x: bar.minX + radius, y: bar.maxY))
        ctx.addArc(tangent1End: CGPoint(x: bar.minX, y: bar.maxY), tangent2End: CGPoint(x: bar.minX, y: bar.maxY - radius), radius: radius)
        ctx.closePath()
        ctx.clip()
        guard let secondary else {
            ctx.setFillColor(tint)
            ctx.fill(bar)
            return
        }
        let stripes = TextQuoteStripes(secondaryAlpha: secondary.alpha, hasTertiary: tertiary != nil), monochrome = stripes.isMonochrome
        if monochrome {
            ctx.setFillColor(tint.copy(alpha: tint.alpha * 0.2) ?? tint)
            ctx.fill(bar)
            ctx.setFillColor(tint)
        } else {
            ctx.setFillColor(tint)
            ctx.fill(bar)
            ctx.setFillColor(secondary)
        }
        func dashes(isTertiary: Bool) {
            for top in stripes.tops(in: bar, isTertiary: isTertiary) {
                ctx.move(to: CGPoint(x: bar.minX, y: top + TextQuoteStripes.slant))
                ctx.addLine(to: CGPoint(x: bar.maxX, y: top))
                ctx.addLine(to: CGPoint(x: bar.maxX, y: top + stripes.height))
                ctx.addLine(to: CGPoint(x: bar.minX, y: top + stripes.height + TextQuoteStripes.slant))
                ctx.closePath()
                ctx.fillPath()
            }
        }
        dashes(isTertiary: false)
        if let tertiary {
            ctx.setFillColor(monochrome ? (tint.copy(alpha: 0.4) ?? tint) : tertiary)
            dashes(isTertiary: true)
        }
    }
}
