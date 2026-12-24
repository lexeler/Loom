import Foundation
import LoomCore

extension TextQuote {
    var fill: CGColor {
        let fill = code ? (tertiary ?? color) : color
        return fill.copy(alpha: fill.alpha * (code ? 0.25 : 0.1)) ?? fill
    }

    var headerFill: CGColor { color.copy(alpha: color.alpha * 0.2) ?? color }

    var headerOrigin: CGPoint {
        CGPoint(x: frame.minX + TextSystem.quoteHeaderInset, y: frame.minY + TextQuoteMetrics.headerBaseline(ascent: headerAscent, height: headerHeight))
    }

    var bar: CGRect { CGRect(x: frame.minX, y: frame.minY, width: TextSystem.quoteBar, height: frame.height) }

    func drawBar(in ctx: CGContext) {
        ctx.saveGState()
        LoomHostTextLayout.drawQuoteBar(ctx, frame: frame, radius: TextSystem.quoteRadius, lineWidth: TextSystem.quoteBar, tint: color, secondary: secondary, tertiary: tertiary)
        ctx.restoreGState()
    }

    func drawIcon(_ icon: LoomPixelImage, at rect: CGRect, in ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.midX, y: rect.midY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -rect.midX, y: -rect.midY)
        ctx.clip(to: rect, mask: icon)
        ctx.setFillColor(color)
        ctx.fill(rect)
        ctx.restoreGState()
    }
}

extension TextBox {
    func iconFrame(_ icon: LoomPixelImage, of quote: TextQuote) -> CGRect {
        TextQuoteMetrics.icon(CGSize(width: CGFloat(icon.width) / imageScale, height: CGFloat(icon.height) / imageScale), in: quote.frame, hasHeader: quote.header != nil)
    }

    func drawQuotes(in ctx: CGContext, fills: LoomTextFills = LoomTextFills()) {
        let radius = TextSystem.quoteRadius
        for q in quotes {
            ctx.setFillColor(q.fill)
            fills.roundedRect(q.frame, radius: radius, in: ctx)
            if let line = q.header, let bar = q.headerFrame {
                let path = CGMutablePath()
                path.move(to: CGPoint(x: bar.minX, y: bar.maxY))
                path.addLine(to: CGPoint(x: bar.minX, y: bar.minY + radius))
                path.addArc(tangent1End: CGPoint(x: bar.minX, y: bar.minY), tangent2End: CGPoint(x: bar.minX + radius, y: bar.minY), radius: radius)
                path.addLine(to: CGPoint(x: bar.maxX - radius, y: bar.minY))
                path.addArc(tangent1End: CGPoint(x: bar.maxX, y: bar.minY), tangent2End: CGPoint(x: bar.maxX, y: bar.minY + radius), radius: radius)
                path.addLine(to: CGPoint(x: bar.maxX, y: bar.maxY))
                path.closeSubpath()
                ctx.setFillColor(q.headerFill)
                ctx.addPath(path)
                ctx.fillPath()
                line.draw(in: ctx, at: q.headerOrigin)
            }
            if let icon = q.icon { q.drawIcon(icon, at: iconFrame(icon, of: q), in: ctx) }
            q.drawBar(in: ctx)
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
