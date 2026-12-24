import Foundation
import LoomGeometry

struct Area {
    static let nowhere = Area(left: .infinity, top: .infinity, right: -.infinity, bottom: -.infinity)
    static let everywhere = Area(left: -.infinity, top: -.infinity, right: .infinity, bottom: .infinity)

    var left: Double, top: Double, right: Double, bottom: Double

    init(left: Double, top: Double, right: Double, bottom: Double) {
        (self.left, self.top, self.right, self.bottom) = (left, top, right, bottom)
    }

    init(_ r: CGRect) {
        let x = r.origin.x.native, y = r.origin.y.native, w = r.size.width.native, h = r.size.height.native
        (left, right) = w < 0 ? (x + w, x) : (x, x + w)
        (top, bottom) = h < 0 ? (y + h, y) : (y, y + h)
    }

    var width: Double { right - left }
    var height: Double { bottom - top }
    var isEmpty: Bool { !(width > 0 && height > 0) }
    var rect: CGRect { CGRect(x: left, y: top, width: width, height: height) }

    func isInside(_ o: Area) -> Bool { left >= o.left && top >= o.top && right <= o.right && bottom <= o.bottom }

    func touches(_ o: Area, within margin: Double = 0) -> Bool {
        left - margin <= o.right && right + margin >= o.left && top - margin <= o.bottom && bottom + margin >= o.top
    }

    func shared(_ o: Area) -> Area {
        guard touches(o) else { return .nowhere }
        return Area(left: max(left, o.left), top: max(top, o.top), right: min(right, o.right), bottom: min(bottom, o.bottom))
    }
}

struct Affine: Equatable {
    var a = 1.0, b = 0.0, c = 0.0, d = 1.0, tx = 0.0, ty = 0.0
    var depth = Depth()

    static func translation(_ x: Double, _ y: Double) -> Affine { Affine(tx: x, ty: y) }
    static func scale(_ x: Double, _ y: Double) -> Affine { Affine(a: x, d: y) }
    static func rotation(_ angle: Double) -> Affine { Affine(a: cos(angle), b: sin(angle), c: -sin(angle), d: cos(angle)) }

    @inline(__always)
    func then(_ t: Affine) -> Affine {
        guard isPlain, t.isPlain else { return projected(then: t) }
        return Affine(a: a * t.a + b * t.c, b: a * t.b + b * t.d, c: c * t.a + d * t.c, d: c * t.b + d * t.d,
               tx: tx * t.a + ty * t.c + t.tx, ty: tx * t.b + ty * t.d + t.ty)
    }

    func apply(_ x: Double, _ y: Double) -> (x: Double, y: Double) {
        let p = (x: a * x + c * y + tx, y: b * x + d * y + ty)
        return isPlain ? p : depth.divided(p.x, p.y, by: depth.at(x, y))
    }

    func apply(_ p: CGPoint) -> CGPoint {
        let q = apply(Double(p.x), Double(p.y))
        return CGPoint(x: q.x, y: q.y)
    }

    @inline(__always) var isPlain: Bool { depth.u.bitPattern | depth.v.bitPattern == 0 }
    var isStraight: Bool { isPlain && abs(b) < 1e-9 && abs(c) < 1e-9 && a > 0 && d > 0 }
    @inline(__always) var isEven: Bool { isPlain && abs(b) < 1e-9 && abs(c) < 1e-9 && a > 0 && abs(a - d) <= a * 1e-4 }
    var isMirrored: Bool { isPlain ? a * d < b * c : determinant < 0 }
    var magnitude: Double { abs(a * d - b * c).squareRoot() }

    var zoom: Double? {
        guard isPlain, a > 1e-3, abs(a - d) < 1e-6, abs(b) < 1e-6, abs(c) < 1e-6 else { return nil }
        return abs(a - 1) < 1e-6 ? 1 : a
    }

    func unzoomed(_ zoom: Double) -> Affine { zoom == 1 ? self : then(.scale(1 / zoom, 1 / zoom)) }

    func line(_ x: Double, _ y: Double, width: Double, rise: Double) -> (x: Double, y: Double, scale: Double) {
        let across = hypot(a, b), down = hypot(c, d)
        guard isMirrored || abs(across - down) > 1e-9 * max(across, down) else {
            let p = apply(x, y)
            return (p.x, p.y, magnitude)
        }
        let scale = min(across, down), middle = apply(x + width / 2, y - rise)
        return (middle.x - scale * width / 2, middle.y + scale * rise, scale)
    }

    var inverse: Affine? {
        guard isPlain else { return projectedInverse }
        let k = a * d - b * c
        guard abs(k) > 1e-12 else { return nil }
        return Affine(a: d / k, b: -b / k, c: -c / k, d: a / k, tx: (c * ty - d * tx) / k, ty: (b * tx - a * ty) / k)
    }

    @inline(__always)
    func moved(_ x: Double, _ y: Double) -> Affine {
        var t = self
        (t.tx, t.ty) = (x * a + y * c + tx, x * b + y * d + ty)
        if !isPlain { t.depth.w = Float(depth.at(x, y)) }
        return t
    }

    func area(_ r: CGRect) -> Area {
        let r = Area(r)
        guard isPlain else { return projectedArea(r) }
        if b == 0, c == 0, a >= 0, d >= 0 { return Area(left: a * r.left + tx, top: d * r.top + ty, right: a * r.right + tx, bottom: d * r.bottom + ty) }
        let p = apply(r.left, r.top), q = apply(r.right, r.top), u = apply(r.left, r.bottom), v = apply(r.right, r.bottom)
        return Area(left: min(p.x, q.x, u.x, v.x), top: min(p.y, q.y, u.y, v.y), right: max(p.x, q.x, u.x, v.x), bottom: max(p.y, q.y, u.y, v.y))
    }

    func bounds(_ r: CGRect) -> CGRect { area(r).rect }
}

extension Affine {
    init(flat t: LoomTransform) {
        self.init(a: Double(t.a), b: Double(t.b), c: Double(t.c), d: Double(t.d), tx: Double(t.tx), ty: Double(t.ty))
    }
}
