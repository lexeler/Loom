import Foundation
import LoomCore
import LoomGeometry

struct VectorGradientPlacement {
    let bounds: CGRect
    let transform: CGAffineTransform
    let start: CGPoint
    let end: CGPoint

    init?(_ gradient: VectorGradient, in content: VectorContent, box: CGRect, extent: CGRect, transform t: CGAffineTransform) {
        guard let placed = content.gradientTransform(gradient, box: { box }) else { return nil }
        let space = placed.concatenating(t)
        let det = space.a * space.d - space.b * space.c
        guard abs(det) > 1e-12, !extent.isNull, extent.width.isFinite else { return nil }
        let local = extent.insetBy(dx: -1, dy: -1).applying(space.inverted())
        let side = max(local.width, local.height)
        guard side > 0, side.isFinite else { return nil }
        let region = CGRect(x: local.midX - side / 2, y: local.midY - side / 2, width: side, height: side)
        let k = max(abs(det).squareRoot(), 1e-6)
        bounds = CGRect(x: 0, y: 0, width: side * k, height: side * k)
        transform = CGAffineTransform(scaleX: 1 / k, y: 1 / k).concatenating(CGAffineTransform(translationX: region.minX, y: region.minY)).concatenating(space)
        let co = gradient.coords.map { CGFloat($0) }
        func unit(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: (x - region.minX) / side, y: (y - region.minY) / side) }
        start = unit(co[0], co[1])
        end = gradient.radial ? unit(co[0] + co[2], co[1] + co[2]) : unit(co[2], co[3])
    }
}
