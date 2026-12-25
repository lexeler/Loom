import Foundation

struct LoomAudioFilter {
    static let phases = 128
    static let stepsPerOctave = 8.0
    static let fastest = 16.0
    static let nearlyOne = 1.0027
    static let transition = 5.4
    static let folding = 28_000 / LoomAudioEngine.sampleRate
    static let reach = 160
    static let fractionBits = 40
    static let whole = 1 << fractionBits
    private static let lock = NSLock()
    private static var made: [Int: LoomAudioFilter] = [:]

    let number: Int
    let half: Int
    let phases: Int
    let vectors: Int
    let rows: [SIMD16<Float>]

    static func step(_ ratio: Double, rate: Double) -> Double { min(fastest, ratio * (rate.isFinite ? max(0, rate) : 1)) }

    static func filter(for step: Double) -> LoomAudioFilter {
        let number = step > nearlyOne ? Int((log2(min(fastest, step)) * stepsPerOctave - 1e-9).rounded(.up)) : 0
        lock.lock()
        defer { lock.unlock() }
        if let filter = made[number] { return filter }
        let filter = LoomAudioFilter(number)
        made[number] = filter
        return filter
    }

    private init(_ number: Int) {
        let stretch = exp2(Double(number) / Self.stepsPerOctave)
        let width = Int(((number == 0 ? 16 : 20) * stretch / 8).rounded(.up)) * 8
        let cutoff = number == 0 ? 0.5 : min(0.5, Self.folding / stretch - Self.transition / Double(width) / 2)
        let phases = max(16, Int((Double(Self.phases) / stretch).rounded(.up)))
        let weights = (0...phases).map { Self.weights(width, at: Double($0) / Double(phases), cutoff: cutoff, sharpness: number == 0 ? 7.86 : 8.4) }
        var rows: [SIMD16<Float>] = []
        rows.reserveCapacity(phases * width / 8)
        for phase in 0..<phases {
            let (near, far) = (weights[phase], weights[phase + 1])
            for start in stride(from: 0, to: width, by: 8) {
                var (weight, slope) = (SIMD8<Float>(), SIMD8<Float>())
                for lane in 0..<8 {
                    weight[lane] = Float(near[start + lane])
                    slope[lane] = Float(far[start + lane] - near[start + lane])
                }
                rows.append(SIMD16(lowHalf: weight, highHalf: slope))
            }
        }
        (self.number, half, self.phases, vectors, self.rows) = (number, width / 2, phases, width / 8, rows)
    }

    private static func weights(_ width: Int, at fraction: Double, cutoff: Double, sharpness: Double) -> [Double] {
        let half = Double(width / 2)
        let weights = (0..<width).map { index -> Double in
            let distance = Double(index + 1) - half - fraction
            let part = distance / half, angle = 2 * Double.pi * cutoff * distance
            let window = bessel(sharpness * max(0, 1 - part * part).squareRoot())
            return abs(angle) < 1e-9 ? window : window * sin(angle) / angle
        }
        let sum = weights.reduce(0, +)
        return weights.map { $0 / sum }
    }

    private static func bessel(_ value: Double) -> Double {
        var (sum, term) = (1.0, 1.0)
        for index in 1...30 {
            let part = value / Double(2 * index)
            term *= part * part
            sum += term
        }
        return sum
    }

    @inline(__always)
    func value(_ left: [Float], _ right: [Float], isStereo: Bool, at position: Int, _ fraction: Int) -> SIMD2<Float> {
        let place = fraction &* phases
        let part = Float(place & (Self.whole - 1)) * (1 / Float(Self.whole))
        var row = (place >> Self.fractionBits) &* vectors, at = position &+ 1 &- half
        var (first, second) = (SIMD8<Float>(), SIMD8<Float>())
        for _ in 0..<vectors {
            let pair = rows[row]
            let weights = pair.lowHalf + pair.highHalf * part
            first += weights * Self.eight(left, at)
            if isStereo { second += weights * Self.eight(right, at) }
            row &+= 1
            at &+= 8
        }
        let one = Self.sum(first)
        return SIMD2(one, isStereo ? Self.sum(second) : one)
    }

    @inline(__always)
    private static func eight(_ samples: [Float], _ at: Int) -> SIMD8<Float> {
        guard at >= 0, at < samples.count - 7 else { return .zero }
        return SIMD8(samples[at], samples[at + 1], samples[at + 2], samples[at + 3], samples[at + 4], samples[at + 5], samples[at + 6], samples[at + 7])
    }

    @inline(__always)
    private static func sum(_ eight: SIMD8<Float>) -> Float {
        let four = eight.lowHalf + eight.highHalf
        let two = four.lowHalf + four.highHalf
        return two.x + two.y
    }

    @inline(__always)
    private func four(_ first: [Float], _ second: [Float], isStereo: Bool, at position: Int, _ fraction: Int, pace: Int) -> (left: SIMD4<Float>, right: SIMD4<Float>) {
        let rest = SIMD4(fraction, fraction &+ pace, fraction &+ pace &* 2, fraction &+ pace &* 3), mask = Self.whole - 1
        let a = value(first, second, isStereo: isStereo, at: position, rest[0])
        let b = value(first, second, isStereo: isStereo, at: position &+ rest[1] >> Self.fractionBits, rest[1] & mask)
        let c = value(first, second, isStereo: isStereo, at: position &+ rest[2] >> Self.fractionBits, rest[2] & mask)
        let d = value(first, second, isStereo: isStereo, at: position &+ rest[3] >> Self.fractionBits, rest[3] & mask)
        return (SIMD4(a.x, b.x, c.x, d.x), SIMD4(a.y, b.y, c.y, d.y))
    }

    @inline(__always)
    private func run(_ first: [Float], _ second: [Float], isStereo: Bool, from position: Int, _ fraction: Int, pace: Int, frames: Int,
                     _ left: inout [Float], _ right: inout [Float], at start: Int) {
        var (rest, done) = (fraction, 0)
        while done < frames {
            let sound = four(first, second, isStereo: isStereo, at: position &+ rest >> Self.fractionBits, rest & (Self.whole - 1), pace: pace)
            for lane in 0..<4 { left[start + done + lane] = sound.left[lane] }
            for lane in 0..<4 { right[start + done + lane] = sound.right[lane] }
            rest &+= pace &* 4
            done &+= 4
        }
    }

    func fours(_ first: [Float], _ second: [Float], isStereo: Bool, from position: Int, _ fraction: Int, pace: Int, frames: Int,
               _ left: inout [Float], _ right: inout [Float], at start: Int) {
        if isStereo {
            run(first, second, isStereo: true, from: position, fraction, pace: pace, frames: frames, &left, &right, at: start)
        } else {
            run(first, second, isStereo: false, from: position, fraction, pace: pace, frames: frames, &left, &right, at: start)
        }
    }
}
