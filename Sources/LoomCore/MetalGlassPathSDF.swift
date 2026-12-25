import Foundation

public enum MetalGlassPathSDF {
    public static let normalSigmaPixels = 3.2
    public static let threshold: Float = 0.5

    public static let marginTable: [(t: Double, margin: Double)] = [
        (0, 8.890357668551713), (1.0 / 6, 8.890357668551713), (31.0 / 96, 13.50482282025848), (0.375, 15.20403615531149),
        (50.0 / 96, 20.28562952656624), (53.39189147949219 / 96, 21.53216791375664), (0.6875, 26.2473000454228),
        (86.0 / 96, 33.9567669781506), (1, 37.90279930729474),
    ]

    public static let darkMarginTable: [(m: Double, margin: Double)] = [
        (79.397, 8.890357668551713), (80, 9.108050347595269), (84, 10.55233872163963),
        (86, 11.28155120366447), (90, 12.75407376036804), (95, 14.62043122145985),
        (100, 16.51394288682274), (104, 18.04720109831908), (108, 19.5959636229923),
        (112, 21.15945097432702), (118, 23.53071199123908), (122, 25.12794171889977),
        (126, 26.73757728463126), (130, 28.35906798674353), (134, 29.99190449532945),
        (138, 31.6356164888688), (142, 33.28976861216415), (146, 34.8158951514297),
        (150, 36.24367288349053), (154, 37.67537878239997), (157, 38.75173620680967),
        (160, 39.83030308810147),
    ]

    public static func margin(m: Double, dark: Bool = false) -> Double {
        dark ? margin(at: m, darkMarginTable.map { ($0.m, $0.margin) }) : margin(at: min(max((m - 64) / 96, 0), 1), marginTable.map { ($0.t, $0.margin) })
    }

    private static func margin(at x: Double, _ table: [(x: Double, margin: Double)]) -> Double {
        if x <= table[0].x { return table[0].margin }
        for k in 1..<table.count where x <= table[k].x {
            let a = table[k - 1], b = table[k]
            return a.margin + (b.margin - a.margin) * (x - a.x) / (b.x - a.x)
        }
        return table[table.count - 1].margin
    }

    public static func imageRect(box: [Double], dark: Bool = false) -> [Double] {
        let M = margin(m: min(box[2], box[3]), dark: dark)
        let x0 = (box[0] - M).rounded(.down), y0 = (box[1] - M).rounded(.down)
        let x1 = (box[0] + box[2] + M).rounded(.up), y1 = (box[1] + box[3] + M).rounded(.up)
        return [x0, y0, x1 - x0, y1 - y0]
    }

    public static func groupClamp(m: Double, spacing s: Double, dark: Bool = false) -> Double { max(margin(m: m, dark: dark), s) + 4 }

    public static func groupImageRect(box: [Double], m: Double, spacing s: Double, dark: Bool = false) -> [Double] {
        let g = groupClamp(m: m, spacing: s, dark: dark) - 4
        let x0 = (box[0] - g).rounded(.down), y0 = (box[1] - g).rounded(.down)
        let x1 = (box[0] + box[2] + g).rounded(.up), y1 = (box[1] + box[3] + g).rounded(.up)
        return [x0, y0, x1 - x0, y1 - y0]
    }

    public enum Step: Equatable {
        case move([Double])
        case line([Double])
        case quad([Double], [Double])
        case cubic([Double], [Double], [Double])
        case close
    }

    public static let segmentLimit = 2048
    public static let coordinateLimit = 1e6
    public static let workLimit = 200_000_000
    public static let elementLimit = 1 << 15
    public static let analysisSegmentLimit = 1 << 14
    public static let intersectionLimit = 1000
    public static let pairLimit = 1_000_000
    public static let cachedFields = 16
    public static let cachedFieldPixels = 1 << 24

    public static func fillable(_ steps: [Step], scale: Double) -> Bool {
        guard let s = segments(steps, tolerance: 0.5 / scale, limit: analysisSegmentLimit) else { return false }
        return intersections(s, stoppingAt: intersectionLimit) != nil
    }

    public static func intersections(_ s: [Float], stoppingAt limit: Int) -> Int? {
        let across = overlap(s, axis: 0), down = overlap(s, axis: 1)
        let sorted = across < down ? sweep(s, axis: 0) : sweep(s, axis: 1)
        var found = 0, pairs = 0
        for k in sorted.indices {
            let a = sorted[k], start = SIMD2(s[a.index], s[a.index + 1]), r = SIMD2(s[a.index + 2], s[a.index + 3]) - start
            var next = k + 1
            while next < sorted.count, sorted[next].low <= a.high {
                let b = sorted[next]
                next += 1
                if b.left > a.right || b.right < a.left { continue }
                let from = SIMD2(s[b.index], s[b.index + 1]), side = SIMD2(s[b.index + 2], s[b.index + 3]) - from
                let d = r.x * side.y - r.y * side.x
                if d == 0 { continue }
                let q = from - start
                let t = (q.x * side.y - q.y * side.x) / d, u = (q.x * r.y - q.y * r.x) / d
                if t > 1e-4, t < 1 - 1e-4, u > 1e-4, u < 1 - 1e-4 {
                    found += 1
                    if found > limit { return nil }
                }
            }
            pairs += next - k - 1
            if pairs > pairLimit { return nil }
        }
        return found
    }

    private struct Span {
        let low: Float, high: Float, left: Float, right: Float
        let index: Int
    }

    private static func overlap(_ s: [Float], axis: Int) -> Float {
        var first = Float.infinity, last = -Float.infinity, total: Float = 0
        for i in stride(from: axis, to: s.count / 4 * 4, by: 4) {
            let low = min(s[i], s[i + 2]), high = max(s[i], s[i + 2])
            first = min(first, low)
            last = max(last, high)
            total = total + high - low
        }
        return last > first ? total / (last - first) : .infinity
    }

    private static func sweep(_ s: [Float], axis: Int) -> [Span] {
        var spans: [Span] = []
        spans.reserveCapacity(s.count / 4)
        for i in stride(from: 0, to: s.count / 4 * 4, by: 4) {
            let a = s[i + axis], b = s[i + axis + 2], c = s[i + 1 - axis], d = s[i + 3 - axis]
            spans.append(Span(low: min(a, b), high: max(a, b), left: min(c, d), right: max(c, d), index: i))
        }
        spans.sort { $0.low < $1.low }
        return spans
    }

    public static func usable(_ values: [Double]) -> Bool { values.allSatisfy { abs($0) <= coordinateLimit } }

    public static func pixelSize(width: Double, height: Double, scale: Double) -> (width: Int, height: Int)? {
        let w = (width * scale).rounded(), h = (height * scale).rounded()
        guard w > 2, h > 2, w <= 4096, h <= 4096 else { return nil }
        return (Int(w), Int(h))
    }

    public static func affordable(width: Int, height: Int, segments: Int) -> Bool { width * height * segments <= workLimit }

    public static func segments(_ steps: [Step], tolerance: Double = 0.02, limit: Int = segmentLimit) -> [Float]? {
        var outline = Outline(tolerance: tolerance, limit: limit)
        for step in steps {
            let drawn: Bool
            switch step {
            case let .move(p): drawn = outline.move(to: Outline.point(p))
            case let .line(p): drawn = outline.at == nil || outline.line(to: Outline.point(p))
            case let .quad(b, c): drawn = outline.quad(Outline.point(b), Outline.point(c))
            case let .cubic(b, c, d): drawn = outline.cubic(Outline.point(b), Outline.point(c), Outline.point(d))
            case .close: drawn = outline.close()
            }
            if !drawn { return nil }
        }
        return outline.close() && !outline.segments.isEmpty ? outline.segments : nil
    }

    private struct Outline {
        typealias Point = SIMD2<Double>
        let tolerance: Double
        let limit: Int
        private(set) var segments: [Float] = []
        private(set) var at: Point?
        private var start = Point.zero

        init(tolerance: Double, limit: Int) {
            self.tolerance = tolerance
            self.limit = limit
        }

        static func point(_ p: [Double]) -> Point { Point(p[0], p[1]) }

        private func usable(_ p: Point) -> Bool { abs(p.x) <= coordinateLimit && abs(p.y) <= coordinateLimit }

        mutating func move(to p: Point) -> Bool {
            guard close(), usable(p) else { return false }
            start = p
            at = p
            return true
        }

        mutating func close() -> Bool { at == nil || line(to: start) }

        mutating func line(to p: Point) -> Bool {
            guard usable(p), segments.count < limit * 4 else { return false }
            if let from = at, p != from {
                segments.append(Float(from.x))
                segments.append(Float(from.y))
                segments.append(Float(p.x))
                segments.append(Float(p.y))
            }
            at = p
            return true
        }

        private func bend(_ a: Point, _ b: Point, _ c: Point) -> Double { hypot(a.x - 2 * b.x + c.x, a.y - 2 * b.y + c.y) }

        private func pieces(_ deviation: Double) -> Int? {
            let count = (deviation / tolerance).squareRoot().rounded(.up)
            return count <= Double(limit) ? max(1, Int(count)) : nil
        }

        mutating func quad(_ b: Point, _ c: Point) -> Bool {
            guard let a = at else { return true }
            guard usable(b), usable(c), let n = pieces(bend(a, b, c) / 4) else { return false }
            for i in 1...n {
                let t = Double(i) / Double(n), u = 1 - t, p = u * u, q = 2 * u * t, r = t * t
                let sum: Point = p * a + q * b
                guard line(to: sum + r * c) else { return false }
            }
            return true
        }

        mutating func cubic(_ b: Point, _ c: Point, _ d: Point) -> Bool {
            guard let a = at else { return true }
            guard usable(b), usable(c), usable(d), let n = pieces(max(bend(a, b, c), bend(b, c, d)) * 0.75) else { return false }
            for i in 1...n {
                let t = Double(i) / Double(n), u = 1 - t
                let p = u * u * u, q = 3 * u * u * t, r = 3 * u * t * t, s = t * t * t
                let first: Point = p * a + q * b, second: Point = first + r * c
                guard line(to: second + s * d) else { return false }
            }
            return true
        }
    }

    public static func jumps(width: Int, height: Int) -> [Int] {
        var jump = 1
        while jump * 2 < max(width, height) { jump *= 2 }
        var out: [Int] = []
        while jump >= 1 {
            out.append(jump)
            jump /= 2
        }
        return out
    }

    public static func halves(_ v: [Float]) -> [UInt8] {
        v.flatMap { x -> [UInt8] in
            let b = MetalGlassPathSDF.halfBits(x)
            return [UInt8(b & 0xff), UInt8(b >> 8)]
        }
    }

    public static func halfBits(_ x: Float) -> UInt16 {
        if x.isNaN { return 0x7e00 }
        let r = MetalGlassHalf.round(x)
        if r == 0 { return r.sign == .minus ? 0x8000 : 0 }
        if r.isInfinite { return r < 0 ? 0xfc00 : 0x7c00 }
        let sign: UInt16 = r < 0 ? 0x8000 : 0
        let a = abs(r)
        if a < 6.103515625e-05 { return sign | UInt16((a / 5.960464477539063e-08).rounded()) }
        let e = UInt16(a.exponent + 15)
        let m = UInt16(((a.significand - 1) * 1024).rounded())
        return sign | (e << 10) | m
    }
}
