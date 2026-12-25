import CLoomHost
import Foundation
import LoomGeometry

struct ScrollBend {
    let head: Area
    let edge: Area
    let source: Area
    public let fade: Float
    let geometry: [Float]

    private static let alphas = LoomScrollBendLayout.maskAlphas.map { Float($0) }
    private static let band = LoomScrollBendLayout.depth - LoomScrollBendLayout.lead
    private static let profile: (length: CGFloat, points: [(Double, Float)])? = {
        let layout = LoomScrollBendLayout(size: CGSize(width: band, height: band))
        var points = [(Double, Float)]()
        for strip in layout.strips {
            let m = strip.transform
            let offset = layout.edgeFrame.minY + strip.position.y - layout.clipFrame.maxY
            for y in [strip.bounds.minY, strip.bounds.maxY] {
                let w = m.m24 * y + m.m44
                guard w.isFinite, w > 0 else { return nil }
                let projected = (m.m22 * y + m.m42) / w
                points.append((Double(offset + projected), Float(m.m11 / w)))
            }
            if let last = points.last, last.0 >= Double(band) {
                return (CGFloat(points.count / 2) * layout.stripLength, points)
            }
        }
        return nil
    }()

    init?(_ size: CGSize, _ canvas: Canvas, _ clips: [RoundedClip]) {
        #if os(Android)
        return nil
        #else
        let t = canvas.t
        guard size.width.isFinite, size.height.isFinite,
              size.width >= Self.band, size.height >= Self.band,
              t.isStraight, t.b == 0, t.c == 0,
              t.a.isFinite, t.d.isFinite, t.tx.isFinite, t.ty.isFinite,
              let profile = Self.profile else { return nil }

        let start = size.height - Self.band
        head = t.area(CGRect(x: 0, y: 0, width: size.width, height: start))
        edge = t.area(CGRect(x: 0, y: start, width: size.width, height: Self.band))
        source = t.area(CGRect(x: 0, y: start, width: size.width, height: profile.length))
        fade = Float(Double(LoomScrollBendLayout.fade) * t.d)
        guard !edge.isEmpty, !source.isEmpty, fade.isFinite,
              [head.left, head.top, head.width, head.height, edge.top, edge.height, source.height, source.bottom, source.right]
                .allSatisfy({ Float($0).isFinite }) else { return nil }

        var values = [Float]()
        let view = canvas.pixels(t.area(CGRect(origin: .zero, size: size)))
        var radii = Radii()
        for clip in clips {
            let shape = clip.quad(view, radii)
            guard shape.isExact, shape.rect == view else { return nil }
            radii = shape.radii
        }
        _ = radii.map { radius in
            values.append(Float(radius / canvas.scale))
            return radius
        }
        guard values.count == 4 else { return nil }

        for (y, scale) in profile.points {
            values.append(Float(y * t.d))
            values.append(scale)
        }
        guard values.allSatisfy({ $0.isFinite }) else { return nil }
        geometry = values
        #endif
    }

    func finish(cancelled: Bool) -> Bool {
        loom_bend_finish(
            cancelled ? 0 : Float(edge.height), fade, Float(head.height),
            geometry, geometry.count, Self.alphas, Self.alphas.count
        )
    }
}
