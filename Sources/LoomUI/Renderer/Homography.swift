import Foundation
import LoomGeometry

struct Homography: Equatable {
    static let near = 1e-6

    var a = 1.0, b = 0.0, p = 0.0
    var c = 0.0, d = 1.0, q = 0.0
    var tx = 0.0, ty = 0.0, r = 1.0

    init() {}

    init(_ t: Affine) { (a, b, c, d, tx, ty) = (t.a, t.b, t.c, t.d, t.tx, t.ty) }

    init(_ m: LoomTransform3D) {
        (a, b, p) = (Double(m.m11), Double(m.m12), Double(m.m14))
        (c, d, q) = (Double(m.m21), Double(m.m22), Double(m.m24))
        (tx, ty, r) = (Double(m.m41), Double(m.m42), Double(m.m44))
    }

    init?(tilted m: LoomTransform3D) {
        guard m.m14 != 0 || m.m24 != 0 || m.m44 <= 0 else { return nil }
        self.init(m)
    }

    static func bend(_ flat: Affine, _ whole: Homography?, before t: Affine, _ bend: Homography? = nil) -> Homography? {
        guard let whole, let back = flat.then(t).inverse else { return bend }
        let placed = Homography(back).then(whole).then(Homography(t))
        return bend.map { placed.then($0) } ?? placed
    }

    var affine: Affine? {
        guard p == 0, q == 0, r > 0 else { return nil }
        return r == 1 ? Affine(a: a, b: b, c: c, d: d, tx: tx, ty: ty) : Affine(a: a / r, b: b / r, c: c / r, d: d / r, tx: tx / r, ty: ty / r)
    }

    var isFinite: Bool { [a, b, p, c, d, q, tx, ty, r].allSatisfy { Float($0).isFinite } }

    var determinant: Double { a * (d * r - q * ty) - b * (c * r - q * tx) + p * (c * ty - d * tx) }

    func nearsEye(_ part: Area) -> Bool {
        let depths = [depth(part.left, part.top), depth(part.right, part.top), depth(part.right, part.bottom), depth(part.left, part.bottom)]
        return depths.min()! < 0.05 * depths.max()!
    }

    var facesAway: Bool { determinant < 0 }

    func then(_ o: Homography) -> Homography {
        var out = Homography()
        (out.a, out.b, out.p) = (a * o.a + b * o.c + p * o.tx, a * o.b + b * o.d + p * o.ty, a * o.p + b * o.q + p * o.r)
        (out.c, out.d, out.q) = (c * o.a + d * o.c + q * o.tx, c * o.b + d * o.d + q * o.ty, c * o.p + d * o.q + q * o.r)
        (out.tx, out.ty, out.r) = (tx * o.a + ty * o.c + r * o.tx, tx * o.b + ty * o.d + r * o.ty, tx * o.p + ty * o.q + r * o.r)
        return out
    }

    func around(_ x: Double, _ y: Double) -> Homography {
        Homography(.translation(-x, -y)).then(self).then(Homography(.translation(x, y)))
    }

    func depth(_ x: Double, _ y: Double) -> Double { x * p + y * q + r }

    func apply(_ x: Double, _ y: Double) -> (x: Double, y: Double)? {
        let w = depth(x, y)
        guard w >= Self.near else { return nil }
        return ((x * a + y * c + tx) / w, (x * b + y * d + ty) / w)
    }

    var inverse: Homography? {
        let k = determinant, largest = max(abs(a), abs(b), abs(c), abs(d))
        guard k.isFinite, abs(k) > 1e-12 * largest * largest * abs(r) else { return nil }
        var out = Homography()
        (out.a, out.b, out.p) = ((d * r - q * ty) / k, (p * ty - b * r) / k, (b * q - p * d) / k)
        (out.c, out.d, out.q) = ((q * tx - c * r) / k, (a * r - p * tx) / k, (p * c - a * q) / k)
        (out.tx, out.ty, out.r) = ((c * ty - d * tx) / k, (b * tx - a * ty) / k, (a * d - b * c) / k)
        return out
    }

    func back(_ x: Double, _ y: Double) -> (x: Double, y: Double)? {
        guard let inverse else { return nil }
        let w = inverse.depth(x, y)
        guard w > 0, w <= 1 / Self.near else { return nil }
        return ((x * inverse.a + y * inverse.c + inverse.tx) / w, (x * inverse.b + y * inverse.d + inverse.ty) / w)
    }

    func area(_ part: Area) -> Area {
        guard !part.isEmpty else { return .nowhere }
        let corners = [(part.left, part.top), (part.right, part.top), (part.right, part.bottom), (part.left, part.bottom)].compactMap { apply($0.0, $0.1) }
        guard corners.count == 4 else { return .everywhere }
        let x = corners.map(\.x), y = corners.map(\.y)
        return Area(left: x.min()!, top: y.min()!, right: x.max()!, bottom: y.max()!)
    }

    func seen(_ part: Area, in window: Area) -> (part: Area, shown: Area)? {
        guard !part.isEmpty, !window.isEmpty else { return nil }
        var corners = [(part.left, part.top), (part.right, part.top), (part.right, part.bottom), (part.left, part.bottom)]
        func cut(_ x: Double, _ y: Double, _ one: Double) {
            func side(_ point: (Double, Double)) -> Double { point.0 * x + point.1 * y + one }
            var kept: [(Double, Double)] = []
            for i in corners.indices {
                let from = corners[i], to = corners[(i + 1) % corners.count], start = side(from), end = side(to)
                if start >= 0 { kept.append(from) }
                if start >= 0 && end < 0 || start < 0 && end >= 0 {
                    let t = start / (start - end)
                    kept.append((from.0 + (to.0 - from.0) * t, from.1 + (to.1 - from.1) * t))
                }
            }
            corners = kept
        }
        cut(p, q, r - Self.near)
        if window.left.isFinite { cut(a - window.left * p, c - window.left * q, tx - window.left * r) }
        if window.right.isFinite { cut(window.right * p - a, window.right * q - c, window.right * r - tx) }
        if window.top.isFinite { cut(b - window.top * p, d - window.top * q, ty - window.top * r) }
        if window.bottom.isFinite { cut(window.bottom * p - b, window.bottom * q - d, window.bottom * r - ty) }
        guard corners.count > 2 else { return nil }
        var inner = Area.nowhere, outer = Area.nowhere
        for (x, y) in corners {
            let w = max(Self.near, depth(x, y))
            inner.reach(x, y)
            outer.reach((x * a + y * c + tx) / w, (x * b + y * d + ty) / w)
        }
        inner = inner.shared(part)
        outer = outer.shared(window)
        return inner.isEmpty || outer.isEmpty ? nil : (inner, outer)
    }

    func stretch(_ part: Area) -> Double {
        [(part.left, part.top), (part.right, part.top), (part.right, part.bottom), (part.left, part.bottom)].reduce(0) { most, corner in
            let w = max(Self.near, depth(corner.0, corner.1))
            let x = (corner.0 * a + corner.1 * c + tx) / w, y = (corner.0 * b + corner.1 * d + ty) / w
            return max(most, hypot(a - x * p, b - y * p) / w, hypot(c - x * q, d - y * q) / w)
        }
    }
}

extension Area {
    fileprivate mutating func reach(_ x: Double, _ y: Double) {
        self = Area(left: min(left, x), top: min(top, y), right: max(right, x), bottom: max(bottom, y))
    }
}
