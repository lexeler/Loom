import Foundation
import LoomCore

struct LayerPart {
    var picture: UInt32?
    var leaving: UInt32?
    var arrival = 1.0
    var fill: Ink?
    var tint: Ink?
    var shape: CGRect
    var pictureFrame: CGRect
    var radii = Radii()
    var opacity = 1.0
    var turn = 0.0
    var blend: Blend?
    var dust: ((Canvas, CGRect) -> Bool)?
    var cuts: [(rect: CGRect, radii: Radii)] = []

    func draw(on canvas: Canvas, at origin: CGPoint, in window: CGRect, time: Double) -> Bool {
        var c = canvas
        c.alpha *= opacity
        c.t = Affine.translation(Double(origin.x), Double(origin.y)).then(c.t)
        return draw(on: c, inside: cuts[...], in: window, time: time)
    }

    private func draw(on canvas: Canvas, inside cuts: ArraySlice<(rect: CGRect, radii: Radii)>, in window: CGRect, time: Double) -> Bool {
        var moves = false
        if let cut = cuts.first {
            canvas.clipping(cut.rect, cut.radii, mixes: blend != nil) { moves = draw(on: $0, inside: cuts.dropFirst(), in: window, time: time) }
            return moves
        }
        var c = canvas
        if turn != 0 {
            let x = Double(shape.midX), y = Double(shape.midY)
            c.t = Affine.translation(-x, -y).then(.rotation(turn * .pi / 180)).then(.translation(x, y)).then(c.t)
        }
        if let blend, c.mixed(nil, blend, { moves = paint(on: $0, in: window, time: time); return true }) { return moves }
        return paint(on: c, in: window, time: time)
    }

    private func paint(on canvas: Canvas, in window: CGRect, time: Double) -> Bool {
        var c = canvas, moves = false
        c.fill(shape, radii, fill)
        if let leaving { _ = c.image(leaving, shape, picture: pictureFrame, radii, time: time, tint: nil) }
        if let dust { c.clipping(shape, radii) { moves = dust($0, window) } }
        guard let picture else { return moves }
        c.alpha *= arrival
        _ = c.image(picture, shape, picture: pictureFrame, radii, time: time, tint: tint)
        return moves
    }
}
