import Foundation

struct AACTransform {
    let size: Int
    private let quarter: Int
    private let twiddles: [SIMD2<Float>]
    private let roots: [SIMD2<Float>]
    private let order: [Int]
    private var points: [SIMD2<Float>]

    init(size: Int) {
        self.size = size
        quarter = size / 2
        let quarter = quarter, scale = 1 / (Double(size) * 32768).squareRoot()
        twiddles = (0..<quarter).map { index in
            let angle = Double.pi / Double(size) * (Double(index) + 0.125)
            return SIMD2(Float(cos(angle) * scale), Float(sin(angle) * scale))
        }
        roots = (0..<(quarter / 2)).map { index in
            let angle = 2 * Double.pi * Double(index) / Double(quarter)
            return SIMD2(Float(cos(angle)), Float(sin(angle)))
        }
        let width = quarter.trailingZeroBitCount
        order = (0..<quarter).map { index in (0..<width).reduce(0) { $0 | (index >> $1 & 1) << (width - 1 - $1) } }
        points = [SIMD2<Float>](repeating: .zero, count: quarter)
    }

    mutating func inverse(_ spectrum: [Float], at start: Int, into output: inout [Float]) {
        for index in 0..<quarter {
            let low = spectrum[start + 2 * index], high = spectrum[start + size - 1 - 2 * index], twiddle = twiddles[index]
            points[order[index]] = SIMD2(high * twiddle.x - low * twiddle.y, low * twiddle.x + high * twiddle.y)
        }
        fold()
        let half = quarter / 2
        for index in 0..<quarter {
            let point = points[index], twiddle = twiddles[index]
            points[index] = SIMD2(point.x * twiddle.x - point.y * twiddle.y, point.y * twiddle.x + point.x * twiddle.y)
        }
        for index in 0..<half {
            let inner = points[half + index], mirrored = points[half - 1 - index], outer = points[index], last = points[quarter - 1 - index]
            output[2 * index] = inner.y
            output[2 * index + 1] = -mirrored.x
            output[quarter + 2 * index] = outer.x
            output[quarter + 2 * index + 1] = -last.y
            output[size + 2 * index] = inner.x
            output[size + 2 * index + 1] = -mirrored.y
            output[size + quarter + 2 * index] = -outer.y
            output[size + quarter + 2 * index + 1] = last.x
        }
    }

    private mutating func fold() {
        var span = 1
        while span < quarter {
            let step = quarter / (2 * span)
            for start in stride(from: 0, to: quarter, by: 2 * span) {
                for index in 0..<span {
                    let root = roots[index * step], low = points[start + index], high = points[start + index + span]
                    let turned = SIMD2(high.x * root.x - high.y * root.y, high.x * root.y + high.y * root.x)
                    points[start + index] = low + turned
                    points[start + index + span] = low - turned
                }
            }
            span *= 2
        }
    }
}

struct AACWindowShapes {
    let long: [[Float]]
    let short: [[Float]]

    init() {
        long = [Self.sine(1024), Self.kaiser(1024, 4)]
        short = [Self.sine(128), Self.kaiser(128, 6)]
    }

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
