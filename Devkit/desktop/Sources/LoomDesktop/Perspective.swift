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
        let first: Double = a * (d * w - v * ty)
        let second: Double = b * (c * w - v * tx)
        let third: Double = u * (c * ty - d * tx)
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
        let across: Double = a * tu + b * tv + u * tw
        let down: Double = c * tu + d * tv + v * tw
        let rest: Double = tx * tu + ty * tv + w * tw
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
        let across: Double = (b * v - u * d) / k
        let down: Double = (u * c - a * v) / k
        let rest: Double = (a * d - b * c) / k
        return out.leaning(across, down, rest)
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
        let across: Double = hypot(a - p.x * u, b - p.y * u)
        let down: Double = hypot(c - p.x * v, d - p.y * v)
        return max(across, down) / k
    }

    func upright(over r: CGRect) -> Affine {
        let area = projectedArea(Area(r)), width = max(1e-9, Double(r.width)), height = max(1e-9, Double(r.height))
        guard !area.isEmpty else { return Affine(a: 0, d: 0) }
        let x = Double(r.minX), y = Double(r.minY)
        let corner = apply(x, y), across = apply(x + width, y), down = apply(x, y + height), last = apply(x + width, y + height)
        let twiceWidth: Double = 2 * width, twiceHeight: Double = 2 * height
        let rightX: Double = across.x + last.x - corner.x, rightY: Double = across.y + last.y - corner.y
        let belowX: Double = down.x + last.x - corner.x, belowY: Double = down.y + last.y - corner.y
        let middleX: Double = x + width / 2, middleY: Double = y + height / 2
        let meanX: Double = (corner.x + across.x + down.x + last.x) / 4, meanY: Double = (corner.y + across.y + down.y + last.y) / 4
        var out = Affine()
        (out.a, out.b) = ((rightX - down.x) / twiceWidth, (rightY - down.y) / twiceWidth)
        (out.c, out.d) = ((belowX - across.x) / twiceHeight, (belowY - across.y) / twiceHeight)
        out.tx = meanX - out.a * middleX - out.c * middleY
        out.ty = meanY - out.b * middleX - out.d * middleY
        return out
    }
}
