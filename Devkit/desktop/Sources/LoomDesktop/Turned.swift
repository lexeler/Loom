import CLoomHost
import Foundation

extension Canvas {
    var place: Affine { frame.map { t.then($0) } ?? t }

    var unturned: Canvas {
        var canvas = self
        (canvas.t, canvas.frame, canvas.isFlat) = (place, nil, false)
        (canvas.alpha, canvas.fade) = (alpha * fade, 1)
        return canvas
    }

    func upright(over bounds: CGRect) -> Canvas {
        guard !t.isPlain else { return self }
        var canvas = self
        canvas.t = t.upright(over: bounds)
        return canvas
    }

    func turned(_ visible: Area, scale raster: Double? = nil, over bounds: CGRect? = nil, _ body: (Canvas, Area) -> Void) -> Bool {
        guard t.isPlain else { return leaned(visible, over: bounds, body) }
        let even = t.isUniform
        guard !even || !t.isStraight, let back = t.inverse else { return false }
        let size = even || raster != nil ? max(1 / 4096, ((raster ?? t.magnitude) * 4096).rounded() / 4096) : max(1 / 16, (t.detail * 16).rounded() / 16)
        guard let shown = back.then(.scale(size, size)).finite, let turn = Affine.scale(1 / size, 1 / size).then(t).finite else { return false }
        return captured(size, turn, shown.area(visible.rect), body)
    }

    private func leaned(_ visible: Area, over bounds: CGRect?, _ body: (Canvas, Area) -> Void) -> Bool {
        guard let back = t.inverse else { return true }
        let shown = back.area(visible.rect)
        guard !shown.isEmpty else { return true }
        let seen = bounds.map { Area($0).shared(shown) } ?? shown
        guard let size = t.raster(over: seen.isEmpty ? shown : seen, scale: scale) else { return false }
        return captured(size, Affine.scale(1 / size, 1 / size).then(t), Affine.scale(size, size).area(shown.rect), body)
    }

    private func captured(_ size: Double, _ turn: Affine, _ shown: Area, _ body: (Canvas, Area) -> Void) -> Bool {
        guard loom_turn_begin() else { return false }
        var canvas = self
        (canvas.alpha, canvas.fade, canvas.isFlat) = (1, fade * alpha, isFlat || !t.isStraight)
        (canvas.t, canvas.frame, canvas.clips) = (.scale(size, size), frame.map { turn.then($0) } ?? turn, [])
        body(canvas, shown)
        for clip in clips {
            let area = points(clip.rect), radii = clip.radii.map { $0 / scale }
            loom_turn_clip(Float(area.left), Float(area.top), Float(area.width), Float(area.height), Float(radii.tl), Float(radii.tr), Float(radii.br), Float(radii.bl))
        }
        if !turn.isPlain { loom_turn_depth(turn.depth.u, turn.depth.v, turn.depth.w) }
        return loom_turn_end(Float(turn.a), Float(turn.b), Float(turn.c), Float(turn.d), Float(turn.tx), Float(turn.ty), Float(alpha))
    }
}

extension Affine {
    fileprivate var detail: Double { max(magnitude, min(1, max(hypot(a, b), hypot(c, d)))) }

    fileprivate var finite: Affine? { [a, b, c, d, tx, ty].allSatisfy { Float($0).isFinite } ? self : nil }
}
