import CLoomHost
import Foundation
import LoomCore

extension Canvas {
    var place: Affine { frame.map { t.then($0) } ?? t }

    var unturned: Canvas {
        var canvas = self
        (canvas.t, canvas.frame, canvas.isFlat) = (place, nil, false)
        (canvas.alpha, canvas.fade) = (alpha * fade, 1)
        return canvas
    }

    func reaches(_ visible: Area, _ bounds: CGRect, _ bend: Homography?) -> Bool {
        guard let bend else { return false }
        return Homography(t).then(bend).seen(Area(bounds), in: visible) != nil
    }

    func tilted(_ visible: Area, _ bounds: CGRect, _ bend: Homography, _ body: (Canvas, Area) -> Bool) -> Bool {
        let whole = Homography(t).then(bend), box = Area(bounds), far = 1e5 + max(box.width, box.height)
        guard whole.isFinite else { return false }
        guard let shown = whole.seen(Area(left: -far, top: -far, right: far, bottom: far), in: visible) else { return true }
        let near = shown.part.shared(box), most = min((Self.tiltedArea / (box.width * box.height)).squareRoot(), Self.tiltedSide / max(box.width, box.height)) / scale
        let size = min(most, max(0.25, (whole.stretch(box.isEmpty ? box : near.isEmpty ? shown.part : near) * 4).rounded(.up) / 4))
        let turn = Homography(.scale(1 / size, 1 / size)).then(whole)
        guard turn.isFinite else { return false }
        let flat = Affine.scale(1 / size, 1 / size).then(t), part = Affine.scale(size, size).area(shown.part.rect)
        guard frame != nil, whole.nearsEye(box) else { return captured(size, flat, turn, part, body) }
        var done = false
        clipped(to: visible) { done = $0.captured(size, flat, turn, part, body) }
        return done
    }

    private static var tiltedArea: Double { 8e6 }

    private static var tiltedSide: Double { 4000 }

    func turned(_ visible: Area, scale raster: Double? = nil, clip: (rect: CGRect, radii: Radii)? = nil, _ body: (Canvas, Area) -> Void) -> Bool {
        let even = t.isUniform
        guard !even || !t.isStraight || isBetween, let back = t.inverse else { return false }
        let size = even || raster != nil ? max(1 / 4096, ((raster ?? t.magnitude) * 4096).rounded() / 4096) : max(1 / 16, (t.detail * 16).rounded() / 16)
        guard let shown = back.then(.scale(size, size)).finite, let turn = Affine.scale(1 / size, 1 / size).then(t).finite else { return false }
        return captured(size, turn, Homography(turn), shown.area(visible.rect), clip: clip) { canvas, visible in
            body(canvas, visible)
            return true
        }
    }

    private func captured(_ size: Double, _ flat: Affine, _ turn: Homography, _ visible: Area, clip: (rect: CGRect, radii: Radii)? = nil, _ body: (Canvas, Area) -> Bool) -> Bool {
        guard loom_turn_begin() else { return false }
        var canvas = self
        let isDeep = turn.p != 0 || turn.q != 0 || turn.r != 1
        (canvas.alpha, canvas.fade, canvas.isFlat) = (1, fade * alpha, isFlat || isDeep || !t.isStraight)
        (canvas.t, canvas.frame, canvas.clips) = (.scale(size, size), frame.map { flat.then($0) } ?? flat, [])
        (canvas.isBetween, canvas.isShifted) = (false, false)
        let kept = body(canvas, visible)
        func cut(_ area: Area, _ radii: Radii) {
            loom_turn_clip(Float(area.left), Float(area.top), Float(area.width), Float(area.height), Float(radii.tl), Float(radii.tr), Float(radii.br), Float(radii.bl))
        }
        for clip in clips { cut(points(clip.rect), clip.radii.map { $0 / scale }) }
        if let clip { cut(t.area(clip.rect), clip.radii.map { $0 * t.magnitude }) }
        if isDeep { loom_turn_depth(Float(turn.p), Float(turn.q), Float(turn.r)) }
        let done = loom_turn_end(Float(turn.a), Float(turn.b), Float(turn.c), Float(turn.d), Float(turn.tx), Float(turn.ty), kept ? Float(alpha) : .nan)
        return kept && done
    }
}

extension Canvas {
    var steady: (size: Double, move: Affine)? {
        guard clips.isEmpty, t.isEven, alpha > 0 else { return nil }
        let size = exp2((log2(t.magnitude) * 2 - 0.1).rounded(.up) / 2)
        return Affine.scale(1 / size, 1 / size).then(t).finite.map { (size, $0) }
    }

    func softened(_ blur: Double, _ bounds: CGRect, _ visible: Area, _ body: (Canvas, Area) -> Void) -> Bool? {
        guard let (size, move) = steady, let back = t.inverse?.then(.scale(size, size)).finite else { return nil }
        let sigma = Float(blur * size)
        guard loom_still_begin(sigma, Float(Double(bounds.width) * size), Float(Double(bounds.height) * size), Float(move.a), Float(move.tx), Float(move.ty)) else { return nil }
        var canvas = self
        (canvas.alpha, canvas.fade) = (1, fade * alpha)
        (canvas.t, canvas.frame) = (.scale(size, size), frame.map { move.then($0) } ?? move)
        body(canvas, back.area(visible.rect).widened(to: 64))
        return loom_still_end(sigma, Float(move.a), Float(move.tx), Float(move.ty), Float(alpha))
    }
}

extension Canvas {
    func isOnGrid(_ rect: CGRect) -> Bool {
        let area = t.area(rect)
        return [area.left, area.top, area.right, area.bottom].allSatisfy { abs($0 * scale - ($0 * scale).rounded()) < 0.01 }
    }

    var descended: Canvas {
        guard isBetween else { return self }
        var canvas = self
        (canvas.isBetween, canvas.isShifted) = (false, !isOnGrid(.zero))
        return canvas
    }

    func anchored(above e: Element) -> Canvas {
        guard t.isEven else { return self }
        let lead = e.leadInLayer, base = t.moved(-Double(lead.x), -Double(lead.y))
        let place = points(pixels(Area(left: base.tx, top: base.ty, right: base.tx, bottom: base.ty)))
        var canvas = self
        (canvas.t.tx, canvas.t.ty) = (t.tx + place.left - base.tx, t.ty + place.top - base.ty)
        return canvas
    }

    func snapped(_ e: Element) -> CGRect {
        guard e.needsLayer else { return e.layerFrame }
        let lead = e.leadInLayer, area = Area(e.layerFrame.offsetBy(dx: lead.x, dy: lead.y))
        func snap(_ edge: Double) -> Double { (edge * scale).rounded() / scale }
        return Area(left: snap(area.left), top: snap(area.top), right: snap(area.right), bottom: snap(area.bottom)).rect.offsetBy(dx: -lead.x, dy: -lead.y)
    }
}

extension Element {
    fileprivate var leadInLayer: CGPoint {
        var lead = CGPoint.zero, above = layoutParent
        while let parent = above, !parent.needsLayer {
            lead.x += parent.frame.minX
            lead.y += parent.frame.minY
            above = parent.layoutParent
        }
        return lead
    }
}

extension Painter {
    func turnsExactly(_ e: Element, _ look: Look, _ shown: Moving?) -> Bool {
        look.turnsExactly && look.children == nil && shown?.rectMask == nil && shown?.revealMask == nil && shown?.shadow == nil && (shown?.blur ?? 0) == 0 && e.children.allSatisfy { child in
            let look = self.look(child)
            return look.skipped || turnsExactly(child, look, nil)
        }
    }
}

extension Affine {
    fileprivate var detail: Double { max(magnitude, min(1, max(hypot(a, b), hypot(c, d)))) }

    fileprivate var finite: Affine? { [a, b, c, d, tx, ty].allSatisfy { Float($0).isFinite } ? self : nil }
}
