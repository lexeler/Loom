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

    func turned(_ visible: Area, scale raster: Double? = nil, _ body: (Canvas, Area) -> Void) -> Bool {
        let even = t.isUniform
        guard !even || !t.isStraight, let back = t.inverse else { return false }
        let size = even || raster != nil ? max(1 / 4096, ((raster ?? t.magnitude) * 4096).rounded() / 4096) : max(1 / 16, (t.detail * 16).rounded() / 16)
        guard let shown = back.then(.scale(size, size)).finite, let turn = Affine.scale(1 / size, 1 / size).then(t).finite else { return false }
        guard loom_turn_begin() else { return false }
        var canvas = self
        (canvas.alpha, canvas.fade, canvas.isFlat) = (1, fade * alpha, isFlat || !t.isStraight)
        (canvas.t, canvas.frame, canvas.clips) = (.scale(size, size), frame.map { turn.then($0) } ?? turn, [])
        body(canvas, shown.area(visible.rect))
        for clip in clips {
            let area = points(clip.rect), radii = clip.radii.map { $0 / scale }
            loom_turn_clip(Float(area.left), Float(area.top), Float(area.width), Float(area.height), Float(radii.tl), Float(radii.tr), Float(radii.br), Float(radii.bl))
        }
        return loom_turn_end(Float(turn.a), Float(turn.b), Float(turn.c), Float(turn.d), Float(turn.tx), Float(turn.ty), Float(alpha))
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

extension Affine {
    fileprivate var detail: Double { max(magnitude, min(1, max(hypot(a, b), hypot(c, d)))) }

    fileprivate var finite: Affine? { [a, b, c, d, tx, ty].allSatisfy { Float($0).isFinite } ? self : nil }
}
