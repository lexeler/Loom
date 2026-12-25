import Foundation
import LoomCore

struct StreamedText {
    let plan: LoomTextStreamPlan
    let old: (placed: Typesetter.Placed, origin: CGPoint, suffix: CGRect)?
    private let start: Double

    init?(from old: (placed: Typesetter.Placed, frame: CGRect, origin: CGPoint), to new: Typesetter.Placed, size: CGSize, interrupting running: StreamedText?, _ type: Typesetter, at time: Double) {
        guard [old.placed, new].allSatisfy({ $0.block.lines <= 1 && $0.content.splits }) else { return nil }
        let isAligned = [old.placed, new].allSatisfy { $0.align == .start && !LoomTextDirection.containsRightToLeft($0.string) }
        let units = isAligned ? LoomStreamedText.sharedPrefix(old.placed.string, new.string) : 0
        let bytes = String(decoding: new.string.utf16.prefix(units), as: UTF16.self).utf8.count
        func advance(_ placed: Typesetter.Placed, _ width: CGFloat) -> CGFloat {
            guard bytes > 0, let caret = type.edges(placed.block, [bytes])?.first else { return -LoomTextOutset.standard.width }
            return LoomTextStreamPlan.advance(line: placed.origin.x + CGFloat(placed.block.lead(0, width: placed.width, align: placed.align)), caret: CGFloat(caret), width: width)
        }
        let shown = running?.visiblePrefix(at: time), prefix = advance(new, size.width)
        plan = LoomTextStreamPlan(size: size, outset: LoomTextOutset.standard, start: min(prefix, shown ?? prefix), interrupted: shown != nil)
        let leaves = running == nil && units < old.placed.string.utf16.count
        self.old = leaves ? (old.placed, old.origin, LoomTextStreamPlan.suffix(of: old.frame.size, from: advance(old.placed, old.frame.width), outset: LoomTextOutset.standard)) : nil
        start = time
    }

    func isRunning(at time: Double) -> Bool { plan.isRunning(at: time - start) }

    func outgoing(at time: Double) -> Double { LoomTextStreamPlan.outgoing(at: time - start) }

    func visiblePrefix(at time: Double) -> CGFloat { plan.visiblePrefix(at: time - start) }

    func strips(at time: Double, on c: Canvas) -> [MaskStrip] {
        let area = c.t.area(plan.cover), shown = visiblePrefix(at: time), scale = c.scale
        func place(_ x: CGFloat) -> Double { min(area.right, max(area.left, ((Double(x) * c.t.a + c.t.tx) * scale).rounded() / scale)) }
        func strip(_ left: Double, _ right: Double, _ alpha: Double) -> MaskStrip { MaskStrip(area: Area(left: left, top: area.top, right: right, bottom: area.bottom), alpha: alpha) }
        let width = LoomTextStreamPlan.edgeWidth / CGFloat(MaskStrip.steps)
        return [strip(area.left, place(shown), 1)] + (0..<MaskStrip.steps).map { step in
            let x = shown + CGFloat(step) * width
            return strip(place(x), place(x + width), plan.opacity(at: x + width / 2, elapsed: time - start))
        }.filter { $0.alpha > 0 }
    }
}

extension Painter {
    func draw(_ stream: StreamedText, _ placed: Typesetter.Placed, _ e: Element, _ frame: CGRect, _ c: Canvas, _ held: Canvas) {
        if let old = stream.old {
            let opacity = stream.outgoing(at: time), c = c.moved(Double(old.origin.x - frame.minX), Double(old.origin.y - frame.minY), opacity: opacity)
            if opacity > 0 { c.clipped(to: c.t.area(old.suffix)) { draw(old.placed, e, $0) } }
        }
        guard c.t.isStraight else { return draw(placed, e, held) }
        for strip in stream.strips(at: time, on: c) where !strip.area.isEmpty {
            held.clipped(to: strip.area) { clipped in
                var inner = clipped
                inner.alpha *= strip.alpha
                draw(placed, e, inner)
            }
        }
    }
}
