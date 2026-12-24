import Foundation
import LoomGeometry

struct Depth: Equatable {
    static let near = 1.0 / 1024
    static let far = 1e7

    var u: Float = 0, v: Float = 0, w: Float = 1

    func at(_ x: Double, _ y: Double) -> Double { Double(u) * x + Double(v) * y + Double(w) }

    func divided(_ x: Double, _ y: Double, by k: Double) -> (x: Double, y: Double) {
        if k > Self.near * Self.near { return (x / k, y / k) }
        let most = max(abs(x), abs(y), 1e-9)
        return (x / most * Self.far, y / most * Self.far)
    }
}

extension Affine {
    static let mostSide = 4096.0
    static let mostArea = 4_194_304.0

    init?(leaning m: LoomTransform3D, over size: CGSize) {
        let lean = abs(m.m14) * max(1, size.width) + abs(m.m24) * max(1, size.height)
        guard lean > 1e-6, lean.isFinite else { return nil }
        self.init(a: Double(m.m11), b: Double(m.m12), c: Double(m.m21), d: Double(m.m22), tx: Double(m.m41), ty: Double(m.m42),
                  depth: Depth(u: Float(m.m14), v: Float(m.m24), w: Float(m.m44)))
    }

    private var row: (u: Double, v: Double, w: Double) { (Double(depth.u), Double(depth.v), Double(depth.w)) }

    var determinant: Double {
        let (u, v, w) = row
        let first = a * (d * w - v * ty), second = b * (c * w - v * tx), third = u * (c * ty - d * tx)
        return first - second + third
    }

    func projected(then t: Affine) -> Affine {
        let (u, v, w) = row, (tu, tv, tw) = t.row
        var out = Affine()
        out.a = a * t.a + b * t.c + u * t.tx
        out.b = a * t.b + b * t.d + u * t.ty
        out.c = c * t.a + d * t.c + v * t.tx
        out.d = c * t.b + d * t.d + v * t.ty
        out.tx = tx * t.a + ty * t.c + w * t.tx
        out.ty = tx * t.b + ty * t.d + w * t.ty
        let across = a * tu + b * tv + u * tw, down = c * tu + d * tv + v * tw, rest = tx * tu + ty * tv + w * tw
        return out.leaning(across, down, rest)
    }

    private func leaning(_ u: Double, _ v: Double, _ k: Double) -> Affine {
        if max(abs(u), abs(v)) > 1e-9 {
            var out = self
            out.depth = Depth(u: Float(u), v: Float(v), w: Float(k))
            return out
        }
        guard k > 0 else { return Affine(a: 0, d: 0) }
        return Affine(a: a / k, b: b / k, c: c / k, d: d / k, tx: tx / k, ty: ty / k)
    }

    var projectedInverse: Affine? {
        let (u, v, w) = row, k = determinant
        guard k.isFinite, abs(k) > 1e-9 else { return nil }
        var out = Affine()
        out.a = (d * w - v * ty) / k
        out.b = (u * ty - b * w) / k
        out.c = (v * tx - c * w) / k
        out.d = (a * w - u * tx) / k
        out.tx = (c * ty - d * tx) / k
        out.ty = (b * tx - a * ty) / k
        let rest = (a * d - b * c) / k
        return out.leaning((b * v - u * d) / k, (u * c - a * v) / k, rest)
    }

    func reaches(_ p: CGPoint) -> Bool { isPlain || depth.at(Double(p.x), Double(p.y)) > Depth.near * Depth.near }

    private func front(_ r: Area) -> [(x: Double, y: Double)] {
        let corners = [(x: r.left, y: r.top), (x: r.right, y: r.top), (x: r.right, y: r.bottom), (x: r.left, y: r.bottom)]
        var out: [(x: Double, y: Double)] = []
        for (i, p) in corners.enumerated() {
            let q = corners[(i + 1) % 4], from = depth.at(p.x, p.y) - Depth.near, to = depth.at(q.x, q.y) - Depth.near
            if from >= 0 { out.append(p) }
            guard (from >= 0) != (to >= 0) else { continue }
            let part = from / (from - to)
            out.append((p.x + (q.x - p.x) * part, p.y + (q.y - p.y) * part))
        }
        return out
    }

    func projectedArea(_ r: Area) -> Area {
        front(r).reduce(Area.nowhere) { area, corner in
            let p = apply(corner.x, corner.y)
            return Area(left: min(area.left, p.x), top: min(area.top, p.y), right: max(area.right, p.x), bottom: max(area.bottom, p.y))
        }
    }

    func raster(over area: Area, scale: Double) -> Double? {
        let detail = front(area).map { stretch(at: $0) }.max() ?? 0
        let width = area.width * scale, height = area.height * scale
        guard detail.isFinite, detail > 0, width.isFinite, height.isFinite else { return nil }
        let fitting = min(Self.mostSide / max(width, height), (Self.mostArea / (width * height)).squareRoot())
        let most = fitting < 1 ? fitting : (fitting * 8).rounded(.down) / 8
        let size = min((detail * 8 - 0.01).rounded(.up) / 8, most)
        return size.isFinite && size > 0 ? size : nil
    }

    private func stretch(at corner: (x: Double, y: Double)) -> Double {
        let k = depth.at(corner.x, corner.y), p = apply(corner.x, corner.y), (u, v, _) = row
        let across = hypot(a - p.x * u, b - p.y * u), down = hypot(c - p.x * v, d - p.y * v)
        return max(across, down) / k
    }

    func upright(over r: CGRect) -> Affine {
        let area = projectedArea(Area(r)), width = max(1e-9, Double(r.width)), height = max(1e-9, Double(r.height))
        guard !area.isEmpty else { return Affine(a: 0, d: 0) }
        let x = Double(r.minX), y = Double(r.minY)
        let corner = apply(x, y), across = apply(x + width, y), down = apply(x, y + height), last = apply(x + width, y + height)
        var out = Affine()
        (out.a, out.b) = ((across.x + last.x - corner.x - down.x) / (2 * width), (across.y + last.y - corner.y - down.y) / (2 * width))
        (out.c, out.d) = ((down.x + last.x - corner.x - across.x) / (2 * height), (down.y + last.y - corner.y - across.y) / (2 * height))
        out.tx = (corner.x + across.x + down.x + last.x) / 4 - out.a * (x + width / 2) - out.c * (y + height / 2)
        out.ty = (corner.y + across.y + down.y + last.y) / 4 - out.b * (x + width / 2) - out.d * (y + height / 2)
        return out
    }
}
