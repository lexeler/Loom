import CLoomHost
import Foundation
import LoomCore

struct MaskStrip {
    static let steps = 12

    let area: Area
    let alpha: Double

    static func cut(_ mask: LoomMovingMask, _ area: Area, scale: Double, x: (Double) -> Double, place: (Double) -> Double) -> [MaskStrip] {
        guard !area.isEmpty else { return [] }
        let center = Double(mask.center), reach = Double(mask.reach)
        var edges = [area.left]
        for i in 0...2 * steps {
            let edge = (place(center + reach * (Double(i) / Double(steps) - 1)) * scale).rounded() / scale
            if edge > edges[edges.count - 1], edge < area.right { edges.append(edge) }
        }
        edges.append(area.right)
        return zip(edges, edges.dropFirst()).map { left, right in
            MaskStrip(area: Area(left: left, top: area.top, right: right, bottom: area.bottom), alpha: Double(mask.alpha(at: CGFloat(x((left + right) / 2)))))
        }
    }
}

extension Painter {
    func maskStrips(_ e: Element, _ c: Canvas, _ bounds: CGRect) -> [MaskStrip]? {
        guard c.t.isStraight else { return nil }
        let value = e.style.mask, shimmers = LoomMovingMask.isShimmer(value)
        let frame = shimmers && e.kind == .text ? bounds.insetBy(dx: -2, dy: -3) : bounds
        guard let mask = LoomMovingMask(value, width: frame.width, at: time) else { return nil }
        let origin = Double(frame.minX), t = c.t
        var area = t.area(frame)
        if !shimmers { (area.left, area.right) = (min(area.left, 0), max(area.right, Double(screen.width))) }
        return MaskStrip.cut(mask, area, scale: Double(max(1, scale)), x: { ($0 - t.tx) / t.a - origin }, place: { ($0 + origin) * t.a + t.tx })
    }
}

struct KeyframeMask {
    let rect: CGRect
    let radius: Double
    let inverted: Bool

    func draw(_ c: Canvas, visible: Area, _ body: (Canvas, Area) -> Void) {
        let area = c.t.area(rect)
        if rect.isEmpty || !area.touches(visible) {
            if inverted { body(c, visible) }
            return
        }
        if !inverted, radius == 0, c.t.isStraight {
            c.clipped(to: area) { body($0, visible.shared(area)) }
            return
        }
        let t = c.t, origin = t.apply(rect.origin)
        loom_reveal_begin()
        body(c, visible)
        _ = loom_reveal_end(Float(rect.width), Float(rect.height), Float(radius), inverted, Float(t.a), Float(t.b), Float(t.c), Float(t.d), Float(origin.x), Float(origin.y))
    }
}

struct TextReveal {
    let from: Double
    let to: Double
    let progress: Double

    func count(of total: Int) -> Int { LoomRevealSteps.count(from: from, to: to, total: total, at: progress) }
}

extension Typesetter.Placed {
    func bands(_ reveal: TextReveal, at place: CGPoint, in size: CGSize) -> [CGRect]? {
        let text = string, total = text.utf16.count, count = reveal.count(of: total)
        guard count > 0 else { return [] }
        guard count < total else { return nil }
        let letter = (text as NSString).rangeOfComposedCharacterSequence(at: count).location
        let end = Int(Typesetter.bytes(of: text, from: 0, to: letter).upperBound)
        var top: CGFloat = 0
        for line in 0..<block.lines {
            let isLast = line == block.lines - 1, metrics = block.lineMetrics[line]
            let bottom = isLast ? max(size.height, top) : place.y + origin.y + CGFloat(block.baselines[line]) + metrics.descent + max(2, metrics.leading)
            guard end < (isLast ? block.end(line) : block.start(line + 1)) else {
                top = bottom
                continue
            }
            let shown = rects(block.start(line)..<end).map { rect in
                let left = block.mirrored[line] ? place.x + rect.minX : 0
                return CGRect(x: left, y: top, width: max(0, place.x + rect.maxX - left), height: max(0, bottom - top))
            }
            return [CGRect(x: 0, y: 0, width: size.width, height: top)] + shown
        }
        return nil
    }
}

extension Painter {
    func keyframeMasks(_ e: Element, _ shown: Moving?, _ bounds: CGRect) -> [KeyframeMask]? {
        if let mask = shown?.revealMask { return [mask] }
        guard let reveal = shown?.reveal else { return nil }
        return type.placed(e).bands(reveal, at: contentBounds(e, bounds).origin, in: bounds.size)?.map { KeyframeMask(rect: $0, radius: 0, inverted: false) }
    }
}
