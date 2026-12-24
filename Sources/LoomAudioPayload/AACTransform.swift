import Foundation

struct AACTransform {
    let size: Int
    private let quarter: Int
    private let twiddles: (real: [SoundLanes], imaginary: [SoundLanes])
    private let roots: [SIMD8<Float>]
    private let order: [Int]
    private let middle: SIMD2<Float>
    private let first = SIMD2<Float>(1, 0)
    private var turned: (real: [SoundLanes], imaginary: [SoundLanes])
    private var points: [SIMD8<Float>]

    init(size: Int) {
        self.size = size
        quarter = size / 2
        let quarter = quarter, scale = 1 / (Double(size) * 32768).squareRoot()
        let angles = (0..<quarter).map { Double.pi / Double(size) * (Double($0) + 0.125) }
        twiddles = (angles.map { Float(cos($0) * scale) }.lanes, angles.map { Float(sin($0) * scale) }.lanes)
        let circle = (0..<(quarter / 2)).map { index in
            let angle = 2 * Double.pi * Double(index) / Double(quarter)
            return SIMD2(Float(cos(angle)), Float(sin(angle)))
        }
        let steps = (2..<quarter.trailingZeroBitCount).flatMap { width in (0..<(1 << width)).map { circle[$0 * quarter >> (width + 1)] } }
        roots = zip(steps.map(\.x).lanes, steps.map(\.y).lanes).map { SIMD8(lowHalf: $0, highHalf: $1) }
        middle = circle[quarter / 4]
        let width = quarter.trailingZeroBitCount
        func mirrored(_ value: Int, _ width: Int) -> Int { (0..<width).reduce(0) { $0 | (value >> $1 & 1) << (width - 1 - $1) } }
        order = (0..<(quarter / 64)).flatMap { group in
            (0..<16).map { mirrored($0 >> 2, 2) << (width - 4) | mirrored($0 & 3, 2) << (width - 6) | mirrored(group, width - 6) }
        }
        let empty = [SoundLanes](repeating: .zero, count: quarter / 4)
        (turned, points) = ((empty, empty), [SIMD8<Float>](repeating: .zero, count: quarter / 4))
    }

    mutating func inverse(_ spectrum: [Float], at start: Int, into output: inout [SoundLanes]) {
        for index in 0..<(quarter / 4) {
            let near = spectrum[eight: start + 8 * index], far = spectrum[eight: start + size - 8 - 8 * index]
            let low = near.evenHalf, high = SoundLanes(far[7], far[5], far[3], far[1])
            let real = twiddles.real[index], imaginary = twiddles.imaginary[index]
            turned.real[index] = high * real - low * imaginary
            turned.imaginary[index] = low * real + high * imaginary
        }
        gather()
        fold()
        for index in 0..<(quarter / 4) {
            let point = points[index], (x, y) = (point.lowHalf, point.highHalf), real = twiddles.real[index], imaginary = twiddles.imaginary[index]
            let turnedX: SoundLanes = x * real - y * imaginary, turnedY: SoundLanes = y * real + x * imaginary
            points[index] = SIMD8(lowHalf: turnedX, highHalf: turnedY)
        }
        let half = quarter / 8, part = quarter / 4, whole = size / 4
        for index in 0..<half {
            let inner = points[half + index], mirrored = points[half - 1 - index], outer = points[index], last = points[part - 1 - index]
            Self.weave(inner.highHalf, Self.opposite(mirrored.lowHalf), into: &output, at: 2 * index)
            Self.weave(outer.lowHalf, Self.opposite(last.highHalf), into: &output, at: part + 2 * index)
            Self.weave(inner.lowHalf, Self.opposite(mirrored.highHalf), into: &output, at: whole + 2 * index)
            Self.weave(Self.opposite(outer.highHalf), last.lowHalf, into: &output, at: whole + part + 2 * index)
        }
    }

    @inline(__always)
    private static func opposite(_ lanes: SoundLanes) -> SoundLanes { SoundLanes(-lanes[0], -lanes[1], -lanes[2], -lanes[3]) }

    @inline(__always)
    private static func weave(_ even: SoundLanes, _ odd: SoundLanes, into output: inout [SoundLanes], at index: Int) {
        output[index] = SoundLanes(even[0], odd[3], even[1], odd[2])
        output[index + 1] = SoundLanes(even[2], odd[1], even[3], odd[0])
    }

    private typealias Square = (SoundLanes, SoundLanes, SoundLanes, SoundLanes)

    @inline(__always)
    private static func flip(_ rows: Square) -> Square {
        let (a, b, c, d) = rows
        return (
            SoundLanes(a[0], b[0], c[0], d[0]), SoundLanes(a[1], b[1], c[1], d[1]),
            SoundLanes(a[2], b[2], c[2], d[2]), SoundLanes(a[3], b[3], c[3], d[3])
        )
    }

    @inline(__always)
    private static func cross(_ low: (SoundLanes, SoundLanes), _ high: (SoundLanes, SoundLanes), _ root: SIMD2<Float>) -> (SoundLanes, SoundLanes, SoundLanes, SoundLanes) {
        let real: SoundLanes = high.0 * root.x - high.1 * root.y
        let imaginary: SoundLanes = high.0 * root.y + high.1 * root.x
        return (low.0 + real, low.1 + imaginary, low.0 - real, low.1 - imaginary)
    }

    private mutating func gather() {
        let groups = quarter / 64
        for group in 0..<groups {
            func rows(_ values: [SoundLanes], _ row: Int) -> Square {
                let place: Int = 16 * group + 4 * row
                return (values[order[place]], values[order[place + 1]], values[order[place + 2]], values[order[place + 3]])
            }
            let real = (Self.flip(rows(turned.real, 0)), Self.flip(rows(turned.real, 1)), Self.flip(rows(turned.real, 2)), Self.flip(rows(turned.real, 3)))
            let imaginary = (Self.flip(rows(turned.imaginary, 0)), Self.flip(rows(turned.imaginary, 1)), Self.flip(rows(turned.imaginary, 2)), Self.flip(rows(turned.imaginary, 3)))
            start((real.0.0, real.1.0, real.2.0, real.3.0), (imaginary.0.0, imaginary.1.0, imaginary.2.0, imaginary.3.0), at: 4 * group)
            start((real.0.2, real.1.2, real.2.2, real.3.2), (imaginary.0.2, imaginary.1.2, imaginary.2.2, imaginary.3.2), at: 4 * (groups + group))
            start((real.0.1, real.1.1, real.2.1, real.3.1), (imaginary.0.1, imaginary.1.1, imaginary.2.1, imaginary.3.1), at: 4 * (2 * groups + group))
            start((real.0.3, real.1.3, real.2.3, real.3.3), (imaginary.0.3, imaginary.1.3, imaginary.2.3, imaginary.3.3), at: 4 * (3 * groups + group))
        }
    }

    @inline(__always)
    private mutating func start(_ real: Square, _ imaginary: Square, at index: Int) {
        let left = Self.cross((real.0, imaginary.0), (real.1, imaginary.1), first), right = Self.cross((real.2, imaginary.2), (real.3, imaginary.3), first)
        let outer = Self.cross((left.0, left.1), (right.0, right.1), first), inner = Self.cross((left.2, left.3), (right.2, right.3), middle)
        let x = Self.flip((outer.0, inner.0, outer.2, inner.2)), y = Self.flip((outer.1, inner.1, outer.3, inner.3))
        points[index] = SIMD8(lowHalf: x.0, highHalf: y.0)
        points[index + 1] = SIMD8(lowHalf: x.1, highHalf: y.1)
        points[index + 2] = SIMD8(lowHalf: x.2, highHalf: y.2)
        points[index + 3] = SIMD8(lowHalf: x.3, highHalf: y.3)
    }

    private mutating func fold() {
        var span = 1, place = 0
        while span < quarter / 4 {
            for start in stride(from: 0, to: quarter / 4, by: 2 * span) {
                for index in start..<(start + span) {
                    let root = roots[place &+ index &- start], near = points[index], far = points[index &+ span]
                    let real: SoundLanes = far.lowHalf * root.lowHalf - far.highHalf * root.highHalf
                    let imaginary: SoundLanes = far.lowHalf * root.highHalf + far.highHalf * root.lowHalf
                    points[index] = SIMD8(lowHalf: near.lowHalf + real, highHalf: near.highHalf + imaginary)
                    points[index &+ span] = SIMD8(lowHalf: near.lowHalf - real, highHalf: near.highHalf - imaginary)
                }
            }
            place += span
            span *= 2
        }
    }
}

enum AACWindowShapes {
    struct Shape {
        let rise: [SoundLanes]
        let fall: [SoundLanes]

        fileprivate init(_ values: [Float]) { (rise, fall) = (values.lanes, Array(values.reversed()).lanes) }
    }

    private static let longSine = Shape(sine(1024))
    private static let longKaiser = Shape(kaiser(1024, 4))
    private static let shortSine = Shape(sine(128))
    private static let shortKaiser = Shape(kaiser(128, 6))

    static func long(_ shape: Int) -> Shape { shape == 0 ? longSine : longKaiser }
    static func short(_ shape: Int) -> Shape { shape == 0 ? shortSine : shortKaiser }

    private static func sine(_ size: Int) -> [Float] {
        (0..<size).map { Float(sin(Double.pi / Double(2 * size) * (Double($0) + 0.5))) }
    }

    private static func kaiser(_ size: Int, _ alpha: Double) -> [Float] {
        let weights = (0...size).map { index in
            let offset = 2 * Double(index) / Double(size) - 1
            return bessel(Double.pi * alpha * (1 - offset * offset).squareRoot())
        }
        let total = weights.reduce(0, +)
        var sum = 0.0
        return weights.dropLast().map { weight in
            sum += weight
            return Float((sum / total).squareRoot())
        }
    }

    private static func bessel(_ value: Double) -> Double {
        var term = 1.0, sum = 1.0, index = 1.0
        while term > sum * 1e-17 {
            term *= (value / 2 / index) * (value / 2 / index)
            sum += term
            index += 1
        }
        return sum
    }
}
