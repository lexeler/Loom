import Foundation
import LoomGeometry

private struct VectorPathExtent {
    var low = Double.infinity
    var high = -Double.infinity

    mutating func include(_ value: Double) {
        (low, high) = (min(low, value), max(high, value))
    }

    mutating func quad(_ p: Double, _ q: Double, _ r: Double) {
        let a = p - 2 * q + r
        guard a != 0 else { return }
        let t = (p - q) / a
        if t > 0, t < 1 { include(p + t * (2 * (q - p) + t * a)) }
    }

    mutating func cubic(_ p: Double, _ q: Double, _ r: Double, _ s: Double) {
        let a = s - p + 3 * (q - r), b = p - 2 * q + r, c = q - p
        func value(_ t: Double) -> Double { p + t * (3 * c + t * (3 * b + t * a)) }
        if a == 0 {
            guard b != 0 else { return }
            let t = -c / (2 * b)
            if t > 0, t < 1 { include(value(t)) }
        } else {
            let d = b * b - a * c
            guard d >= 0 else { return }
            let root = d.squareRoot(), k = b < 0 ? -b + root : -b - root
            guard k != 0 else { return }
            let t = k / a, u = c / k
            if t > 0, t < 1 { include(value(t)) }
            if u > 0, u < 1 { include(value(u)) }
        }
    }
}

public enum LoomVectorGeometry {
    public static func uniformScale(a: Double, b: Double, c: Double, d: Double) -> Double? {
        let sx = hypot(a, b), sy = hypot(c, d)
        guard sx > 0, abs(sx - sy) <= sx * 1e-4, abs(a * c + b * d) <= sx * sy * 1e-4 else { return nil }
        return sx
    }

    public static func uniformScale(_ transform: CGAffineTransform) -> CGFloat? {
        uniformScale(a: Double(transform.a), b: Double(transform.b), c: Double(transform.c), d: Double(transform.d)).map { CGFloat($0) }
    }

    public static func strokeReach(width: Double, miterLimit: Double, mitered: Bool) -> Double {
        width / 2 * max(mitered ? miterLimit : 1, 2.0.squareRoot())
    }
}

public extension VectorContent {
    func pathBounds(_ node: VectorNode, at transform: CGAffineTransform = .identity, moves: Bool = false) -> CGRect {
        let a = Double(transform.a), b = Double(transform.b), c = Double(transform.c)
        let d = Double(transform.d), tx = Double(transform.tx), ty = Double(transform.ty)
        var x = VectorPathExtent(), y = VectorPathExtent()
        var last = (x: 0.0, y: 0.0), start = last
        steps(node) { verb, p in
            func point(_ i: Int) -> (x: Double, y: Double) { (a * p[i].x + c * p[i].y + tx, b * p[i].x + d * p[i].y + ty) }
            let end: (x: Double, y: Double)
            switch verb {
            case .move:
                start = point(0)
                last = start
                if moves { x.include(start.x); y.include(start.y) }
                return
            case .line: end = point(0)
            case .quad:
                let control = point(0)
                end = point(1)
                x.quad(last.x, control.x, end.x)
                y.quad(last.y, control.y, end.y)
            case .cubic:
                let first = point(0), second = point(1)
                end = point(2)
                x.cubic(last.x, first.x, second.x, end.x)
                y.cubic(last.y, first.y, second.y, end.y)
            case .close:
                last = start
                return
            }
            x.include(last.x); y.include(last.y)
            x.include(end.x); y.include(end.y)
            last = end
        }
        guard x.low <= x.high else { return .null }
        return CGRect(x: x.low, y: y.low, width: x.high - x.low, height: y.high - y.low)
    }

    func objectBounds(_ index: Int, at transform: CGAffineTransform = .identity) -> CGRect {
        let node = nodes[index]
        if !node.group { return pathBounds(node, at: transform) }
        var bounds = CGRect.null
        var child = index + 1
        while child < Int(node.end) {
            let at = self.transform(nodes[child].transform).concatenating(transform)
            bounds = bounds.union(objectBounds(child, at: at))
            child = max(child + 1, Int(nodes[child].end))
        }
        return bounds
    }

    func unitTransform(userSpace: Bool, transform index: Int32, box: () -> CGRect?) -> CGAffineTransform? {
        let own = transform(index)
        if userSpace { return own }
        guard let rect = box(), !rect.isNull, rect.width > 0, rect.height > 0 else { return nil }
        return own.concatenating(CGAffineTransform(a: rect.width, b: 0, c: 0, d: rect.height, tx: rect.minX, ty: rect.minY))
    }

    func gradientTransform(_ gradient: VectorGradient, box: () -> CGRect?) -> CGAffineTransform? {
        unitTransform(userSpace: gradient.userSpace, transform: gradient.transform, box: box)
    }

    func clipTransform(_ index: Int32, of node: Int) -> CGAffineTransform? {
        let clip = clips[Int(index)]
        return unitTransform(userSpace: clip.userSpace, transform: clip.transform) { objectBounds(node) }
    }
}
