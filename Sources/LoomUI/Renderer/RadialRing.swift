import CLoomHost
import Foundation
import LoomCore
import LoomGeometry

final class RadialRing {
    private struct Shape: Equatable {
        let diameter: CGFloat
        let lineWidth: CGFloat
        let twist: Bool
        let clockwise: Bool
        let hasCancelIcon: Bool
    }

    private(set) var model = RadialProgressModel()
    private var requests = RadialRequests<Shape>()
    private var spin: RadialSpin?

    static func of(_ e: Element) -> RadialRing {
        let ring = e.renderObject as? RadialRing ?? RadialRing()
        e.renderObject = ring
        return ring
    }

    func update(_ e: Element, scale: CGFloat, at time: Double, reducesMotion: Bool) {
        let s = e.style
        let shape = Shape(diameter: e.frame.width, lineWidth: s.lineWidth ?? 2, twist: s.twist, clockwise: s.clockwise, hasCancelIcon: !s.cancelIcon.isEmpty)
        let state = RadialState(s.text, icon: s.image, progress: s.progress ?? s.value, force: s.force)
        let change = requests.apply(state, named: [s.text, s.image], updateID: s.progressUpdateID, paint: shape, animated: s.animated)
        model.finishRingFadeOnUpdate = s.finishRingFadeOnUpdate
        model.scale = max(1, scale)
        guard change != .none else { return }
        model.diameter = shape.diameter
        model.lineWidth = shape.lineWidth
        model.twist = shape.twist
        model.clockwise = shape.clockwise
        model.hasCancelIcon = shape.hasCancelIcon
        if case let .show(animated) = change {
            model.set(state, animated: animated, at: time, reduceMotion: animated && reducesMotion)
        } else {
            model.advance(to: time)
        }
        spin = RadialSpin(model.frames(from: time))
    }

    func moves(at time: Double) -> Bool { time < model.horizon || spin.map { time < $0.begin + $0.duration } == true }

    func angle(at time: Double) -> Double { spin?.angle(at: time) ?? 0 }
}

final class InfiniteRing {
    private(set) var motion = InfiniteProgressMotion()

    static func of(_ e: Element) -> InfiniteRing {
        let ring = e.renderObject as? InfiniteRing ?? InfiniteRing()
        e.renderObject = ring
        return ring
    }

    func update(_ e: Element, at time: Double) {
        let s = e.style
        if motion.apply(InfiniteProgressMotion.Style(progress: s.progress, lineWidth: s.lineWidth, inset: s.inset)) != .none { _ = motion.sweep(at: time, moving: true) }
    }
}

extension Painter {
    func infinite(_ e: Element, _ c: Canvas, _ bounds: CGRect, _ visible: Area) {
        let s = e.style, ring = InfiniteRing.of(e), now = animations.clock(e, at: time)
        ring.update(e, at: animations.clock(e, at: time + animations.lag))
        let circle = InfiniteProgressRing(size: bounds.size, style: ring.motion.style), arc = ring.motion.arc(at: now), top = Double(arc.turn) - .pi / 2
        let ink = palette.ink(s.foreground ?? s.tint, "accent")
        guard circle.radius > 0, circle.lineWidth > 0, ink.a * c.alpha > 0 else { return }
        c.arc(circle.center, Double(circle.radius), top + Double(arc.start) * 2 * .pi, top + Double(arc.end) * 2 * .pi, width: Double(circle.lineWidth), ink)
        if ring.motion.moves(at: now), !animations.stands(e), !c.t.area(bounds).shared(visible).isEmpty, !RenderWindows.current.isOccluded { again(1.0 / 60) }
    }

    func radial(_ e: Element, _ c: Canvas, _ bounds: CGRect) {
        let s = e.style, d = bounds.width, half = Double(d) / 2, ring = RadialRing.of(e)
        ring.update(e, scale: scale, at: time, reducesMotion: reducesMotion)
        let frame = ring.model.frame(at: time), body = frame.body, arc = frame.ring
        let ink = palette.ink(s.foreground ?? s.tint, "white"), lineWidth = s.lineWidth ?? 2
        let disc = CGRect(x: 0, y: 0, width: d, height: d)

        func placed(_ c: Canvas, _ alpha: CGFloat, _ scale: CGFloat) -> Canvas {
            var placed = c
            placed.alpha *= Double(alpha)
            if scale != 1 { placed.t = Affine.translation(-half, -half).then(.scale(Double(scale), Double(scale))).then(.translation(half, half)).then(c.t) }
            return placed
        }
        func stroke(_ points: [LoomPoint], _ width: CGFloat, _ ink: Ink, _ c: Canvas) {
            guard let first = points.first else { return }
            loom_path_begin()
            c.move(Double(first.x), Double(first.y))
            for p in points.dropFirst() { c.line(Double(p.x), Double(p.y)) }
            loom_path_stroke(ink.faded(c.alpha).packed, Float(Double(width) * c.t.magnitude), 1, 1)
        }
        func icon(_ name: String, _ ink: Ink?, _ c: Canvas) {
            guard let size = images.size(name) else { return }
            var face = face(e, name)
            if let ink { face.tint = ink }
            image(e, face, c, RadialProgressGlyphGeometry.iconFrame(diameter: d, size: size, offset: s.iconOffset), Radii())
        }
        func play(_ origin: LoomPoint, _ scale: CGFloat, _ ink: Ink, _ c: Canvas) {
            let size = RadialProgressPlayShape.size, x = Double(size.width) / 2, y = Double(size.height) / 2, start = RadialProgressPlayShape.start
            var inner = c
            inner.t = Affine.translation(-x, -y).then(.scale(Double(scale), Double(scale))).then(.translation(Double(origin.x) + x, Double(origin.y) + y)).then(c.t)
            loom_path_begin()
            inner.move(Double(start.x), Double(start.y))
            for step in RadialProgressPlayShape.steps {
                switch step {
                case let .line(to: p): inner.line(Double(p.x), Double(p.y))
                case let .curve(to: p, control1: a, control2: b): inner.cubic(Double(a.x), Double(a.y), Double(b.x), Double(b.y), Double(p.x), Double(p.y))
                }
            }
            loom_path_close()
            loom_path_fill(ink.faded(c.alpha).packed, false)
        }
        func glyphs(_ c: Canvas, stencil: Ink?) {
            let ink = stencil ?? ink
            for mark in body.marks(diameter: d, lineWidth: lineWidth, twist: s.twist, scale: ring.model.scale, hasCancelIcon: !s.cancelIcon.isEmpty, minStemLength: 0.01) {
                let c = placed(c, mark.alpha, mark.scale)
                switch mark.drawing {
                case .none: break
                case let .strokes(lines, width): for line in lines { stroke(line, width, ink, c) }
                case let .play(origin, scale): play(origin, scale, ink, c)
                case let .icon(name): icon(name, stencil, c)
                case .cancelIcon: icon(s.cancelIcon, stencil, c)
                }
            }
            if arc.alpha > 0, arc.progress > 0 {
                let radius = Double(ring.model.ringRadius), center = ring.model.ringCenter, turn = ring.angle(at: time) - .pi / 2, end = Double(arc.progress) * 2 * .pi
                c.arc(CGPoint(x: center.x, y: center.y), radius, turn + (s.clockwise ? 0 : end), turn + (s.clockwise ? end : 2 * .pi), width: Double(lineWidth), ink.faded(Double(arc.alpha)))
            }
        }
        func ellipse(_ r: CGRect, _ ink: Ink, _ c: Canvas) {
            guard r.width > 0, r.height > 0 else { return }
            let x = Double(r.midX), y = Double(r.midY), rx = Double(r.width) / 2, ry = Double(r.height) / 2, bend = 0.5522847498
            loom_path_begin()
            c.move(x + rx, y)
            for (px, py) in [(1.0, 0.0), (0, 1), (-1, 0), (0, -1)] {
                let (nx, ny) = (-py, px)
                c.cubic(x + rx * (px + nx * bend), y + ry * (py + ny * bend), x + rx * (nx + px * bend), y + ry * (ny + py * bend), x + rx * nx, y + ry * ny)
            }
            loom_path_close()
            loom_path_fill(ink.packed, false)
        }
        func whole(_ c: Canvas) {
            c.fill(disc, Radii(half), palette.ink(s.background))
            glyphs(c, stencil: nil)
        }
        func holed() -> Bool {
            guard s.cutout || s.badge != nil, c.supportsBlendCapture else { return false }
            return c.grouped(c.t.area(disc), clears: true) {
                var solid = c
                solid.alpha = 1
                if s.cutout { solid.fill(disc, Radii(half), palette.ink(s.background)) } else { whole(solid) }
                loom_group_next()
                solid.clips = []
                let stencil = Ink(0, 0, 0)
                if s.cutout { glyphs(solid, stencil: stencil) }
                if let badge = s.badge { ellipse(badge, stencil, solid) }
                return solid.finish(.erase) && solid.finish(.over, opacity: c.alpha)
            }
        }

        if !holed() { whole(c) }
        if ring.moves(at: time) { again(1.0 / 60) }
    }
}
