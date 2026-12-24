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
    private static let waves = (0..<4).map { part in
        (0..<16).map { line in lines { cosine((16 + part % 2 + part / 2 * 32 + 2 * $0) * (2 * line + 1), 64) } }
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
    private var sound = [Float](repeating: 0, count: 32)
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

    mutating func render(_ spectrum: [Lines], kind: Int, isMixed: Bool, into output: inout [Float]) {
        var block = [Lines](repeating: .zero, count: 72)
        for half in 0..<2 {
            if kind == 2 { addShort(spectrum, half, isMixed: isMixed, &block) }
            if kind != 2 || isMixed { addLong(spectrum, half, kind: kind, isMixed: isMixed, &block) }
        }
        for time in 0..<18 {
            for half in 0..<2 {
                let lines = (block[2 * time + half] + tail[2 * time + half]) * (time.isMultiple(of: 2) ? Lines(repeating: 1) : Self.signs)
                tail[2 * time + half] = block[36 + 2 * time + half]
                for line in 0..<16 { sound[16 * half + line] = lines[line] }
            }
            synthesize(into: &output)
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

    private mutating func synthesize(into output: inout [Float]) {
        newest = (newest + 60) & 63
        for part in 0..<4 {
            let waves = Self.waves[part]
            var sum = Lines.zero
            for line in 0..<16 { sum += waves[line] * (part.isMultiple(of: 2) ? sound[line] + sound[31 - line] : sound[line] - sound[31 - line]) }
            history[newest + part] = sum
        }
        var (left, right) = (Lines.zero, Lines.zero)
        for part in 0..<16 {
            let place = (newest + 4 * part) & 63 + (part & 1) * 2
            left += history[place] * Self.window[2 * part]
            right += history[place + 1] * Self.window[2 * part + 1]
        }
        for index in 0..<16 {
            output.append(left[index])
            output.append(right[index])
        }
    }
}
