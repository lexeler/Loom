import Foundation

enum SBRWindow {
    static let values: [Float] = {
        let half = HEAACTables.window
        guard half.count == 321 else { return [Float](repeating: 0, count: 640) }
        return (0..<640).map { index in
            let sign: Float = (index / 128).isMultiple(of: 2) ? 1 : -1
            return sign * half[min(index, 640 - index)]
        }
    }()
}

struct SBRAnalysis {
    private static let cosine: [Float] = (0..<(32 * 64)).map { entry in
        let band = Double(entry / 64) + 0.5, tap = Double(entry % 64)
        return Float(65536 * cos(Double.pi / 64 * band * (tap * 2 - 0.5)))
    }

    private static let sine: [Float] = (0..<(32 * 64)).map { entry in
        let band = Double(entry / 64) + 0.5, tap = Double(entry % 64)
        return Float(65536 * sin(Double.pi / 64 * band * (tap * 2 - 0.5)))
    }

    private static let window: [Float] = (0..<320).map { SBRWindow.values[$0 * 2] }

    private var history = [Float](repeating: 0, count: 320)
    private var folded = [Float](repeating: 0, count: 64)

    mutating func slot(_ samples: [Float], at offset: Int, real: inout [Float], imaginary: inout [Float], into place: Int) {
        for index in stride(from: 319, through: 32, by: -1) { history[index] = history[index - 32] }
        for index in 0..<32 { history[31 - index] = samples[offset + index] }
        for tap in 0..<64 {
            var sum: Float = 0
            for part in 0..<5 { sum += history[tap + part * 64] * Self.window[tap + part * 64] }
            folded[tap] = sum
        }
        for band in 0..<32 {
            var cosines: Float = 0, sines: Float = 0
            let base = band * 64
            for tap in 0..<64 {
                cosines += folded[tap] * Self.cosine[base + tap]
                sines += folded[tap] * Self.sine[base + tap]
            }
            real[place + band] = cosines
            imaginary[place + band] = sines
        }
    }
}

struct SBRSynthesis {
    private static let cosine: [Float] = (0..<(128 * 64)).map { entry in
        let tap = Double(entry / 64), band = Double(entry % 64) + 0.5
        return Float(cos(Double.pi / 128 * band * (tap * 2 - 255)) / 2_097_152)
    }

    private static let sine: [Float] = (0..<(128 * 64)).map { entry in
        let tap = Double(entry / 64), band = Double(entry % 64) + 0.5
        return Float(sin(Double.pi / 128 * band * (tap * 2 - 255)) / 2_097_152)
    }

    private var history = [Float](repeating: 0, count: 1280)
    private var windowed = [Float](repeating: 0, count: 640)

    mutating func slot(real: [Float], imaginary: [Float], at place: Int, bands: Int, into output: inout [Float]) {
        for index in stride(from: 1279, through: 128, by: -1) { history[index] = history[index - 128] }
        for tap in 0..<128 {
            var sum: Float = 0
            let base = tap * 64
            for band in 0..<bands {
                let first = real[place + band] * Self.cosine[base + band]
                let second = imaginary[place + band] * Self.sine[base + band]
                sum += first - second
            }
            history[tap] = sum
        }
        for part in 0..<5 {
            for index in 0..<64 {
                windowed[128 * part + index] = history[256 * part + index]
                windowed[128 * part + 64 + index] = history[256 * part + 192 + index]
            }
        }
        for index in 0..<64 {
            var sum: Float = 0
            for part in 0..<10 { sum += windowed[index + 64 * part] * SBRWindow.values[index + 64 * part] }
            output.append(sum)
        }
    }
}
