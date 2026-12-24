import Foundation

struct MP3Synthesis {
    typealias Lines = SIMD16<Float>

    private static let halfWindow = [
        0, -1, -1, -1, -1, -1, -1, -2, -2, -2, -2, -3, -3, -4, -4, -5, -5, -6, -7, -7, -8, -9, -10, -11, -13, -14, -16, -17, -19, -21, -24, -26, -29, -31,
        -35, -38, -41, -45, -49, -53, -58, -63, -68, -73, -79, -85, -91, -97, -104, -111, -117, -125, -132, -139, -147, -154, -161, -169, -176, -183, -190,
        -196, -202, -208, 213, 218, 222, 225, 227, 228, 228, 227, 224, 221, 215, 208, 200, 189, 177, 163, 146, 127, 106, 83, 57, 29, -2, -36, -72, -111, -153,
        -197, -244, -294, -347, -401, -459, -519, -581, -645, -711, -779, -848, -919, -991, -1064, -1137, -1210, -1283, -1356, -1428, -1498, -1567, -1634,
        -1698, -1759, -1817, -1870, -1919, -1962, -2001, -2032, -2057, -2075, -2085, -2087, -2080, -2063, 2037, 2000, 1952, 1893, 1822, 1739, 1644, 1535,
        1414, 1280, 1131, 970, 794, 605, 402, 185, -45, -288, -545, -814, -1095, -1388, -1692, -2006, -2330, -2663, -3004, -3351, -3705, -4063, -4425, -4788,
        -5153, -5517, -5879, -6237, -6589, -6935, -7271, -7597, -7910, -8209, -8491, -8755, -8998, -9219, -9416, -9585, -9727, -9838, -9916, -9959, -9966,
        -9935, -9863, -9750, -9592, -9389, -9139, -8840, -8492, -8092, -7640, -7134, 6574, 5959, 5288, 4561, 3776, 2935, 2037, 1082, 70, -998, -2122, -3300,
        -4533, -5818, -7154, -8540, -9975, -11455, -12980, -14548, -16155, -17799, -19478, -21189, -22929, -24694, -26482, -28289, -30112, -31947, -33791,
        -35640, -37489, -39336, -41176, -43006, -44821, -46617, -48390, -50137, -51853, -53534, -55178, -56778, -58333, -59838, -61289, -62684, -64019,
        -65290, -66494, -67629, -68692, -69679, -70590, -71420, -72169, -72835, -73415, -73908, -74313, -74630, -74856, -74992, 75038
    ]

    private static func cosine(_ value: Int, _ whole: Int) -> Float { Float(cos(Double.pi * Double(value) / Double(whole))) }

    private static let longWaves = (0..<18).map { place in (0..<18).map { cosine((2 * place + 1) * (2 * $0 + 1), 72) } }
    private static let shortWaves = (0..<6).map { place in (0..<6).map { cosine((2 * place + 1) * (2 * $0 + 1), 24) } }
    private static let waves = (0..<4).flatMap { part in
        (0..<16).map { line in
            let first: Int = 16 + part % 2 + part / 2 * 32, turns: Int = 2 * line + 1
            return lines { cosine((first + 2 * $0) * turns, 64) }
        }
    }
    private static let shapes = (0..<4).map { kind in (0..<36).map { shape(kind, $0) } }
    private static let folds = (0..<8).map { kind in
        (0..<36).map { index in (0..<2).map { half in lines { line in (kind > 3 && half == 0 && line < 2 ? shapes[0][index] : kind == 6 ? 0 : shapes[kind % 4][index]) * (index < 9 ? 1 : -1) } } }
    }
    private static let shortFolds = (0..<2).map { mixed in (0..<12).map { index in (0..<2).map { half in lines { line in mixed == 1 && half == 0 && line < 2 ? 0 : shapes[2][index] * (index < 3 ? 1 : -1) } } } }
    private static let signs = lines { $0.isMultiple(of: 2) ? 1 : -1 }
    private static let window = (0..<32).map { part in lines { half(part / 2 * 32 + 2 * $0 + part % 2) } }

    private var tail = [Lines](repeating: .zero, count: 36)
    private var history = [Lines](repeating: .zero, count: 64)
    private var newest = 0

    private static func lines(_ value: (Int) -> Float) -> Lines {
        var lines = Lines.zero
        for index in lines.indices { lines[index] = value(index) }
        return lines
    }

    private static func shape(_ kind: Int, _ index: Int) -> Float { Float(curve(kind, index)) }

    private static func curve(_ kind: Int, _ index: Int) -> Double {
        let long = sin(Double.pi / 36 * (Double(index) + 0.5))
        switch kind {
        case 1: return index < 18 ? long : index < 24 ? 1 : index < 30 ? sin(Double.pi / 12 * (Double(index) - 17.5)) : 0
        case 2: return index < 12 ? sin(Double.pi / 12 * (Double(index) + 0.5)) : 0
        case 3: return curve(1, 35 - index)
        default: return long
        }
    }

    private static func half(_ place: Int) -> Float {
        Float(place <= 256 ? halfWindow[place] : place.isMultiple(of: 64) ? halfWindow[512 - place] : -halfWindow[512 - place]) / 65536
    }

    mutating func render(_ spectrum: [Lines], kind: Int, isMixed: Bool, into sound: inout [Float]) {
        var block = [Lines](repeating: .zero, count: 72)
        for half in 0..<2 {
            if kind == 2 { addShort(spectrum, half, isMixed: isMixed, &block) }
            if kind != 2 || isMixed { addLong(spectrum, half, kind: kind, isMixed: isMixed, &block) }
        }
        for time in 0..<18 {
            let first: Int = 2 * time, second: Int = first + 1
            var low: Lines = block[first] + tail[first], high: Lines = block[second] + tail[second]
            if !time.isMultiple(of: 2) { (low, high) = (low * Self.signs, high * Self.signs) }
            (tail[first], tail[second]) = (block[36 + first], block[36 + second])
            synthesize(low, high, into: &sound, at: 32 * time)
        }
    }

    private func addLong(_ spectrum: [Lines], _ half: Int, kind: Int, isMixed: Bool, _ block: inout [Lines]) {
        let folds = Self.folds[kind + (isMixed ? 4 : 0)]
        for place in 0..<18 {
            let waves = Self.longWaves[place]
            var sum = Lines.zero
            for line in 0..<18 { sum += spectrum[2 * line + half] * waves[line] }
            for index in [place < 9 ? 27 + place : place - 9, 26 - place] { block[2 * index + half] += sum * folds[index][half] }
        }
    }

    private func addShort(_ spectrum: [Lines], _ half: Int, isMixed: Bool, _ block: inout [Lines]) {
        let folds = Self.shortFolds[isMixed ? 1 : 0]
        for window in 0..<3 {
            for place in 0..<6 {
                let waves = Self.shortWaves[place]
                var sum = Lines.zero
                for line in 0..<6 { sum += spectrum[2 * (3 * line + window) + half] * waves[line] }
                for index in [place < 3 ? 9 + place : place - 3, 8 - place] { block[2 * (6 + 6 * window + index) + half] += sum * folds[index][half] }
            }
        }
    }

    @inline(__always)
    private static func turn(_ lines: Lines, _ part: Int) -> Lines {
        let waves = waves, place = 16 * part
        var sum = Lines.zero
        precondition(place + 16 <= waves.count)
        add(waves, place, lines.lowHalf.lowHalf, &sum)
        add(waves, place + 4, lines.lowHalf.highHalf, &sum)
        add(waves, place + 8, lines.highHalf.lowHalf, &sum)
        add(waves, place + 12, lines.highHalf.highHalf, &sum)
        return sum
    }

    @inline(__always)
    private static func add(_ waves: [Lines], _ place: Int, _ lines: SIMD4<Float>, _ sum: inout Lines) {
        sum += waves[place] * lines[0]
        sum += waves[place + 1] * lines[1]
        sum += waves[place + 2] * lines[2]
        sum += waves[place + 3] * lines[3]
    }

    private mutating func synthesize(_ low: Lines, _ high: Lines, into output: inout [Float], at place: Int) {
        let mirrored = Lines(
            high[15], high[14], high[13], high[12], high[11], high[10], high[9], high[8], high[7], high[6], high[5], high[4], high[3], high[2], high[1], high[0]
        )
        let window = Self.window
        newest = (newest + 60) & 63
        history[newest] = Self.turn(low + mirrored, 0)
        history[newest + 1] = Self.turn(low - mirrored, 1)
        history[newest + 2] = Self.turn(low + mirrored, 2)
        history[newest + 3] = Self.turn(low - mirrored, 3)
        var (left, right) = (Lines.zero, Lines.zero)
        for part in 0..<16 {
            let slot = (newest + 4 * part) & 63 + (part & 1) * 2
            left += history[slot] * window[2 * part]
            right += history[slot + 1] * window[2 * part + 1]
        }
        output[eight: place] = SIMD8(left[0], right[0], left[1], right[1], left[2], right[2], left[3], right[3])
        output[eight: place + 8] = SIMD8(left[4], right[4], left[5], right[5], left[6], right[6], left[7], right[7])
        output[eight: place + 16] = SIMD8(left[8], right[8], left[9], right[9], left[10], right[10], left[11], right[11])
        output[eight: place + 24] = SIMD8(left[12], right[12], left[13], right[13], left[14], right[14], left[15], right[15])
    }
}

extension [Float] {
    @inline(__always)
    subscript(eight start: Int) -> SIMD8<Float> {
        get {
            precondition(start >= 0 && start < count - 7)
            return SIMD8(self[start], self[start &+ 1], self[start &+ 2], self[start &+ 3], self[start &+ 4], self[start &+ 5], self[start &+ 6], self[start &+ 7])
        }
        set {
            precondition(start >= 0 && start < count - 7)
            self[start] = newValue[0]
            self[start &+ 1] = newValue[1]
            self[start &+ 2] = newValue[2]
            self[start &+ 3] = newValue[3]
            self[start &+ 4] = newValue[4]
            self[start &+ 5] = newValue[5]
            self[start &+ 6] = newValue[6]
            self[start &+ 7] = newValue[7]
        }
    }
}
