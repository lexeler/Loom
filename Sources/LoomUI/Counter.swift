import Foundation
import LoomCore

extension CounterSweeper {
    static let shared = CounterSweeper(now: { CounterLayer.clock() })
}

final class CounterLayer: LoomLayer, CounterSweepTarget {
    typealias Glyph = LoomCounterGlyph

    #if DEBUG
    static var clock: () -> CFTimeInterval = LoomCounterGlyph.now
    #else
    @inline(__always) static func clock() -> CFTimeInterval { LoomCounterGlyph.now() }
    #endif

    let clip = LoomCounterGlyph.clip()
    private var current: [Glyph] = []
    private var outgoing: [Glyph] = []
    private var box: CounterBox?
    private var color: CGColor?
    private var origin: CGPoint = .zero
    private var inset = Insets()
    private var align: Align = .start
    private var placed: CGPoint?
    private weak var placedHost: AnyObject?
    private var slides = 0
    private var sweep = CounterSweep()

    var glyphCount: Int { current.count }
    var outgoingCount: Int { outgoing.filter { $0.superlayer != nil }.count }

    override func commonInit() {
        super.commonInit()
        addSublayer(clip)
    }

    func reset() {
        for g in current { g.removeFromSuperlayer() }
        for g in outgoing { g.removeFromSuperlayer() }
        clip.removeAllAnimations()
        current = []
        outgoing = []
        box = nil
        color = nil
        placed = nil
        sweep = CounterSweep()
    }

    func rerasterize() {
        guard let box = box, current.count == box.segments.count else { return }
        for (i, g) in current.enumerated() {
            g.rendered = nil
            render(g, box, i)
        }
    }

    private static func departure(_ g: Glyph, _ now: CFTimeInterval) -> CounterDeparture {
        CounterDeparture(end: g.leaveEnd, begin: g.fadeBegin, time: g.convertTime(now, from: nil))
    }

    private static func discard(_ g: Glyph) {
        g.removeAllAnimations()
        g.removeFromSuperlayer()
    }

    func sweepIfDue(_ now: CFTimeInterval) -> CFTimeInterval? {
        sweep.run(&outgoing, at: now, departure: { CounterLayer.departure($0, now) }, remove: CounterLayer.discard)
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        guard let next = e.textLayout as? CounterBox else {
            reset()
            return
        }
        let style = e.style
        show(next, color: theme.color(e.effectiveForeground, default: "text"), inset: style.padding, align: style.textAlign, reversed: style.counterReversed)
    }

    func show(_ next: CounterBox, color c: CGColor, inset nextInset: Insets, align nextAlign: Align, reversed: Bool) {
        let recolor = color.map { $0 != c } ?? false
        color = c
        let previous = box
        let changed = previous.map { $0.segments != next.segments } ?? false
        let animated = changed && !recolor && previous?.key.font == next.key.font
        let settles = !animated && (changed || recolor || previous.map { $0.key.font != next.key.font } ?? false)
        inset = nextInset
        align = nextAlign
        origin = place(next, in: inset, align: align)
        let absolute = CGPoint(x: frame.minX + origin.x, y: frame.minY + origin.y)
        if animated, curve == nil, let p = placed, placedHost === superlayer {
            if let dx = LoomCounterRoll.slide(from: p.x, to: absolute.x, widest: max(previous?.size.width ?? 0, next.size.width)) {
                Glyph.slide(clip, by: CGPoint(x: dx, y: 0), key: nextSlideKey())
            }
        }
        placed = absolute
        placedHost = superlayer
        clip.frame = CGRect(origin: origin, size: next.size)
        let now = animated ? CounterLayer.clock() : 0
        outgoing.removeAll { g in
            guard settles || animated && CounterLayer.departure(g, now).isOver(at: now) else { return false }
            CounterLayer.discard(g)
            return true
        }
        if settles {
            clip.removeAllAnimations()
            for g in current { g.settle() }
        }
        update(next, animated: animated, reversed: reversed, now: now)
        box = next
    }

    override func layoutContent() {
        guard let box = box else { return }
        let o = place(box, in: inset, align: align)
        placed = CGPoint(x: frame.minX + o.x, y: frame.minY + o.y)
        placedHost = superlayer
        guard o != origin else { return }
        origin = o
        clip.frame = CGRect(origin: o, size: box.size)
    }

    private func place(_ box: CounterBox, in inset: Insets, align: Align) -> CGPoint {
        CounterGlyphLayout.origin(of: box.size, in: bounds.inset(by: inset), align: align)
    }

    private func nextSlideKey() -> String {
        slides &+= 1
        return "slide\(slides)"
    }

    private func render(_ g: Glyph, _ box: CounterBox, _ i: Int) {
        guard let color = color else { return }
        let b = box.boxes[i]
        let cs = contentsScale
        let layout = CounterGlyphLayout(text: b.size, offset: box.offsets[i], advance: box.advances[i], mid: box.mid, scale: cs)
        let size = layout.size, inset = layout.inset
        if g.bounds.size != size {
            g.bounds = CGRect(origin: .zero, size: size)
        }
        if g.anchorPoint != layout.anchor { g.anchorPoint = layout.anchor }
        if g.contentsScale != cs { g.contentsScale = cs; g.rendered = nil }
        if let r = g.rendered, r.0 == b.serial, r.1 == color, r.2 == layout.phase { return }
        g.rendered = (b.serial, color, layout.phase)
        if let image = TextRasterizer.shared.cached(b, color: color, size: size, scale: cs, inset: inset, align: .start, space: rasterSpace) {
            g.contents = image
            return
        }
        TextRasterizer.shared.render(b, color: color, size: size, scale: cs, inset: inset, align: .start, space: rasterSpace, async: false) { image in
            g.contents = image
        }
    }

    private static func position(_ box: CounterBox, _ i: Int) -> CGPoint {
        CGPoint(x: box.offsets[i] + box.advances[i] / 2, y: box.mid)
    }

    @inline(__always)
    static func morph(_ distance: CGFloat, height: CGFloat) -> LoomCounterPose {
        let (transform, opacity) = TextRoll.morph(distance, height: height)
        return LoomCounterPose(transform, opacity)
    }

    private func update(_ next: CounterBox, animated: Bool, reversed: Bool, now: CFTimeInterval) {
        let old = current
        guard !old.isEmpty else {
            current = next.segments.indices.map { make(next, $0) }
            return
        }
        let height = next.morphHeight
        let places = next.segments.enumerated().map { LoomCounterRoll.Plan.Glyph(segment: $1, position: CounterLayer.position(next, $0)) }
        let plan = LoomCounterRoll.Plan(from: old.map { .init(segment: $0.segment, position: $0.position, animates: $0.rollEnd > now) },
                                   leaving: outgoing.map { .init(segment: $0.segment, position: $0.position, animates: $0.isFading) },
                                   to: places, animated: animated, reversed: reversed)
        func replace(_ i: Int?, at position: CGPoint) {
            if let i { leave(old[i], direction: plan.direction, height: height, animated: animated, to: position, now: now) }
        }
        for i in plan.removed { leave(old[i], direction: plan.direction, height: height, animated: animated, to: nil, now: now) }
        current = zip(plan.steps, places).enumerated().map { j, entry in
            let (step, place) = entry
            let g: Glyph
            switch step {
            case let .keep(i):
                g = old[i]
                g.segment = place.segment
                render(g, next, j)
                move(g, to: place.position, animated: animated)
                return g
            case let .revive(i, replaced):
                replace(replaced, at: place.position)
                g = outgoing.remove(at: i)
                render(g, next, j)
            case let .enter(replaced):
                replace(replaced, at: place.position)
                g = make(next, j)
                guard animated else { return g }
                g.place(CounterLayer.morph(plan.direction, height: height))
            }
            g.roll(to: .rest, at: now)
            g.rollEnd = now + Glyph.duration
            return g
        }
    }

    private func make(_ box: CounterBox, _ i: Int) -> Glyph {
        let g = Glyph(segment: box.segments[i])
        g.contentsScale = contentsScale
        render(g, box, i)
        g.position = CounterLayer.position(box, i)
        clip.addSublayer(g)
        return g
    }

    private func move(_ g: Glyph, to pos: CGPoint, animated: Bool) {
        let from = g.position
        guard from != pos else { return }
        g.position = pos
        if animated {
            Glyph.slide(g, by: CGPoint(x: from.x - pos.x, y: from.y - pos.y), key: nextSlideKey())
        }
    }

    private func leave(_ g: Glyph, direction: CGFloat, height: CGFloat, animated: Bool, to pos: CGPoint?, now: CFTimeInterval) {
        guard animated else {
            g.removeFromSuperlayer()
            return
        }
        if let pos = pos { move(g, to: pos, animated: true) }
        g.rollEnd = 0
        g.leaveEnd = now + Glyph.duration
        g.roll(to: LoomCounterPose(CounterLayer.morph(-direction, height: height).transform, 0), at: now)
        outgoing.append(g)
        let time = g.leaveEnd + CounterSweep.slack
        if sweep.plan(at: time) { CounterSweeper.shared.add(self, at: time) }
    }
}
