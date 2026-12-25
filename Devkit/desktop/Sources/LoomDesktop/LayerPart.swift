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

    func draw(on canvas: Canvas, at origin: CGPoint, time: Double) {
        var c = canvas
        c.alpha *= opacity
        c.t = Affine.translation(Double(origin.x), Double(origin.y)).then(c.t)
        if turn != 0 {
            let x = Double(shape.midX), y = Double(shape.midY)
            c.t = Affine.translation(-x, -y).then(.rotation(turn * .pi / 180)).then(.translation(x, y)).then(c.t)
        }
        if let blend, c.mixed(nil, blend, { paint(on: $0, time: time); return true }) { return }
        paint(on: c, time: time)
    }

    private func paint(on canvas: Canvas, time: Double) {
        var c = canvas
        c.fill(shape, radii, fill)
        if let leaving { _ = c.image(leaving, shape, picture: pictureFrame, radii, time: time, tint: nil) }
        guard let picture else { return }
        c.alpha *= arrival
        _ = c.image(picture, shape, picture: pictureFrame, radii, time: time, tint: tint)
    }
}
