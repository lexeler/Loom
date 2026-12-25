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

    private static let c4 = Float(cos(Double.pi / 4))
    private static let c8 = Float(cos(Double.pi / 8))
    private static let s8 = Float(sin(Double.pi / 8))
    private static let c12 = Float(cos(Double.pi / 12))
    private static let s12 = Float(sin(Double.pi / 12))
    private static let rt3 = Float(3.0.squareRoot() / 2)
    private static let c16 = (cosine(1, 16), cosine(3, 16))
    private static let s16 = (Float(sin(Double.pi / 16)), Float(sin(3 * Double.pi / 16)))
    private static let c32 = (cosine(1, 32), cosine(3, 32), cosine(5, 32), cosine(7, 32))
    private static let s32 = (
        Float(sin(Double.pi / 32)), Float(sin(3 * Double.pi / 32)),
        Float(sin(5 * Double.pi / 32)), Float(sin(7 * Double.pi / 32))
    )
    private static let c36 = (cosine(1, 36), cosine(3, 36), cosine(5, 36), cosine(7, 36), cosine(9, 36), cosine(11, 36))
    private static let s36 = (
        Float(sin(Double.pi / 36)), Float(sin(3 * Double.pi / 36)), Float(sin(5 * Double.pi / 36)),
        Float(sin(7 * Double.pi / 36)), Float(sin(9 * Double.pi / 36)), Float(sin(11 * Double.pi / 36))
    )
    private static let c64 = (
        cosine(1, 64), cosine(3, 64), cosine(5, 64), cosine(7, 64),
        cosine(9, 64), cosine(11, 64), cosine(13, 64), cosine(15, 64)
    )
    private static let s64 = (
        Float(sin(Double.pi / 64)), Float(sin(3 * Double.pi / 64)), Float(sin(5 * Double.pi / 64)), Float(sin(7 * Double.pi / 64)),
        Float(sin(9 * Double.pi / 64)), Float(sin(11 * Double.pi / 64)), Float(sin(13 * Double.pi / 64)), Float(sin(15 * Double.pi / 64))
    )
    private static let shapes = (0..<4).map { kind in (0..<36).map { shape(kind, $0) } }
    private static let longFoldsScalar = (0..<4).flatMap { kind in
        (0..<36).map { index in shapes[kind][index] * (index < 9 ? 1 : -1) }
    }
    private static let shortFoldsScalar = (0..<12).map { index in shapes[2][index] * (index < 3 ? 1 : -1) }
    private static let folds: [Lines] = (0..<8).flatMap { (kind: Int) -> [Lines] in
        (0..<36).flatMap { (index: Int) -> [Lines] in (0..<2).map { half in lines { fold(kind, index, half, $0) } } }
    }
    private static func fold(_ kind: Int, _ index: Int, _ half: Int, _ line: Int) -> Float {
        let sign: Float = index < 9 ? 1 : -1
        if kind > 3, half == 0, line < 2 { return shapes[0][index] * sign }
        return kind == 6 ? 0 * sign : shapes[kind % 4][index] * sign
    }
    private static let shortFolds = (0..<2).flatMap { mixed in
        (0..<12).flatMap { index in (0..<2).map { half in lines { line in mixed == 1 && half == 0 && line < 2 ? 0 : shapes[2][index] * (index < 3 ? 1 : -1) } } }
    }
    private static let signs = lines { $0.isMultiple(of: 2) ? 1 : -1 }
    private static let window = (0..<32).map { part in lines { half(part / 2 * 32 + 2 * $0 + part % 2) } }

    private var tail = [Lines](repeating: .zero, count: 36)
    private var history = [Lines](repeating: .zero, count: 64)
    private var block = [Lines](repeating: .zero, count: 72)
    private var tmp = [Lines](repeating: .zero, count: 18)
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
        if kind == 2 {
            for index in 0..<72 { block[index] = .zero }
            for half in 0..<2 {
                addShort(spectrum, half, isMixed: isMixed)
                if isMixed { addLong(spectrum, half, kind: kind, isMixed: true, accumulating: true) }
            }
        } else {
            for half in 0..<2 {
                addLong(spectrum, half, kind: kind, isMixed: isMixed, accumulating: false)
            }
        }
        for time in 0..<18 {
            let first: Int = 2 * time, second: Int = first + 1
            var low: Lines = block[first] + tail[first], high: Lines = block[second] + tail[second]
            if !time.isMultiple(of: 2) { (low, high) = (low * Self.signs, high * Self.signs) }
            (tail[first], tail[second]) = (block[36 + first], block[36 + second])
            synthesize(low, high, into: &sound, at: 32 * time)
        }
    }

    @inline(__always)
    private static func dct4_6(
        _ x0: Lines, _ x1: Lines, _ x2: Lines, _ x3: Lines, _ x4: Lines, _ x5: Lines,
        _ out: inout [Lines], at offset: Int
    ) {
        let c8 = Self.c8, s8 = Self.s8
        let c1_0 = x1 * c8 + x4 * s8
        let c1_1 = x1 * s8 - x4 * c8
        let a0 = x0 + x2, a1 = x3 + x5
        let c2_0 = a0 * c8 + a1 * s8
        let c2_1 = a0 * s8 - a1 * c8
        let b0 = x0 - x2, b1 = x3 - x5
        let s2_0 = b0 * s8 + b1 * c8
        let s2_1 = b0 * c8 - b1 * s8

        let rt = Self.rt3
        let p0a = c2_0 * Self.c12 + s2_0 * Self.s12
        let p0b = s2_0 * Self.c12 - c2_0 * Self.s12
        let p0d = p0a * 0.5 - c1_0
        let p0e = p0b * rt
        out[offset] = c1_0 + p0a
        out[offset + 3] = p0d + p0e
        out[offset + 4] = p0d - p0e

        let p1a = (c2_1 + s2_1) * Self.c4
        let p1b = (s2_1 - c2_1) * Self.c4
        let p1d = p1a * 0.5 - c1_1
        let p1e = p1b * rt
        out[offset + 1] = c1_1 + p1a
        out[offset + 2] = p1d + p1e
        out[offset + 5] = p1d - p1e
    }

    @inline(__always)
    private mutating func storeLongScalar(_ half: Int, _ scalarBase: Int, _ place: Int, _ sum: Lines) {
        let folds = Self.longFoldsScalar
        let first = place < 9 ? 27 + place : place - 9
        let second = 26 - place
        block[2 * first + half] = sum * folds[scalarBase + first]
        block[2 * second + half] = sum * folds[scalarBase + second]
    }

    @inline(__always)
    private mutating func storeLongMixed(_ half: Int, _ foldBase: Int, _ place: Int, _ sum: Lines, _ accumulating: Bool) {
        let folds = Self.folds
        let first = place < 9 ? 27 + place : place - 9
        let second = 26 - place
        if accumulating {
            block[2 * first + half] += sum * folds[foldBase + first * 2]
            block[2 * second + half] += sum * folds[foldBase + second * 2]
        } else {
            block[2 * first + half] = sum * folds[foldBase + first * 2]
            block[2 * second + half] = sum * folds[foldBase + second * 2]
        }
    }

    private mutating func addLong(_ spectrum: [Lines], _ half: Int, kind: Int, isMixed: Bool, accumulating: Bool) {
        Self.dct4_6(
            spectrum[2 + half], spectrum[8 + half], spectrum[14 + half],
            spectrum[20 + half], spectrum[26 + half], spectrum[32 + half], &tmp, at: 0
        )
        Self.dct4_6(
            spectrum[half] + spectrum[4 + half], spectrum[6 + half] + spectrum[10 + half],
            spectrum[12 + half] + spectrum[16 + half], spectrum[18 + half] + spectrum[22 + half],
            spectrum[24 + half] + spectrum[28 + half], spectrum[30 + half] + spectrum[34 + half], &tmp, at: 6
        )
        Self.dct4_6(
            spectrum[half] - spectrum[4 + half], spectrum[10 + half] - spectrum[6 + half],
            spectrum[12 + half] - spectrum[16 + half], spectrum[22 + half] - spectrum[18 + half],
            spectrum[24 + half] - spectrum[28 + half], spectrum[34 + half] - spectrum[30 + half], &tmp, at: 12
        )
        let rt = Self.rt3
        if !accumulating && (!isMixed || half == 1) {
            let scalarBase = kind * 36
            @inline(__always)
            func emit(_ q: Int, _ c: Float, _ s: Float) {
                let c1q = tmp[q], c2q = tmp[6 + q], s2q = tmp[17 - q]
                let a = c2q * c + s2q * s
                let b = s2q * c - c2q * s
                let d = a * 0.5 - c1q
                let e = b * rt
                storeLongScalar(half, scalarBase, q, c1q + a)
                storeLongScalar(half, scalarBase, 11 - q, d + e)
                storeLongScalar(half, scalarBase, 12 + q, d - e)
            }
            emit(0, Self.c36.0, Self.s36.0)
            emit(1, Self.c36.1, Self.s36.1)
            emit(2, Self.c36.2, Self.s36.2)
            emit(3, Self.c36.3, Self.s36.3)
            emit(4, Self.c36.4, Self.s36.4)
            emit(5, Self.c36.5, Self.s36.5)
        } else {
            let foldBase = (kind + (isMixed ? 4 : 0)) * 72 + half
            @inline(__always)
            func emit(_ q: Int, _ c: Float, _ s: Float) {
                let c1q = tmp[q], c2q = tmp[6 + q], s2q = tmp[17 - q]
                let a = c2q * c + s2q * s
                let b = s2q * c - c2q * s
                let d = a * 0.5 - c1q
                let e = b * rt
                storeLongMixed(half, foldBase, q, c1q + a, accumulating)
                storeLongMixed(half, foldBase, 11 - q, d + e, accumulating)
                storeLongMixed(half, foldBase, 12 + q, d - e, accumulating)
            }
            emit(0, Self.c36.0, Self.s36.0)
            emit(1, Self.c36.1, Self.s36.1)
            emit(2, Self.c36.2, Self.s36.2)
            emit(3, Self.c36.3, Self.s36.3)
            emit(4, Self.c36.4, Self.s36.4)
            emit(5, Self.c36.5, Self.s36.5)
        }
    }

    private mutating func addShort(_ spectrum: [Lines], _ half: Int, isMixed: Bool) {
        let useScalar = !isMixed || half == 1
        let foldBase = (isMixed ? 24 : 0) + half
        let folds = Self.shortFolds
        let scalarFolds = Self.shortFoldsScalar
        for window in 0..<3 {
            let windowBase = 6 + 6 * window
            let w = 2 * window + half
            Self.dct4_6(spectrum[w], spectrum[w + 6], spectrum[w + 12], spectrum[w + 18], spectrum[w + 24], spectrum[w + 30], &tmp, at: 0)
            for place in 0..<6 {
                let sum = tmp[place]
                let first = place < 3 ? 9 + place : place - 3
                let second = 8 - place
                if useScalar {
                    block[2 * (windowBase + first) + half] += sum * scalarFolds[first]
                    block[2 * (windowBase + second) + half] += sum * scalarFolds[second]
                } else {
                    block[2 * (windowBase + first) + half] += sum * folds[foldBase + first * 2]
                    block[2 * (windowBase + second) + half] += sum * folds[foldBase + second * 2]
                }
            }
        }
    }

    @inline(__always)
    private static func dct3_4(_ x0: Float, _ x1: Float, _ x2: Float, _ x3: Float) -> SIMD4<Float> {
        let u0 = x0 + x3, u1 = x1 + x2
        let v0 = x0 - x3, v1 = x1 - x2
        let c4 = Self.c4, c8 = Self.c8, s8 = Self.s8
        return SIMD4(u0 + u1, v0 * c8 + v1 * s8, (u0 - u1) * c4, v0 * s8 - v1 * c8)
    }

    @inline(__always)
    private static func dct4_4(_ x0: Float, _ x1: Float, _ x2: Float, _ x3: Float) -> SIMD4<Float> {
        let c0 = Self.c16.0, s0 = Self.s16.0, c1 = Self.c16.1, s1 = Self.s16.1
        let u0 = x0 * c0 + x3 * s0
        let u1 = x1 * c1 + x2 * s1
        let v0 = x3 * c0 - x0 * s0
        let v1 = x1 * s1 - x2 * c1
        let c4 = Self.c4
        let U0 = u0 + u1, U1 = (u0 - u1) * c4
        let t0 = v0 + v1, t1 = (v0 - v1) * c4
        return SIMD4(U0, U1 - t1, U1 + t1, -t0)
    }

    @inline(__always)
    private static func dct3_8(_ a: SIMD4<Float>, _ b: SIMD4<Float>) -> (SIMD4<Float>, SIMD4<Float>) {
        let e = dct3_4(a[0] + b[3], a[1] + b[2], a[2] + b[1], a[3] + b[0])
        let o = dct4_4(a[0] - b[3], a[1] - b[2], a[2] - b[1], a[3] - b[0])
        return (SIMD4(e[0], o[0], e[1], o[1]), SIMD4(e[2], o[2], e[3], o[3]))
    }

    @inline(__always)
    private static func dct4_8(_ a: SIMD4<Float>, _ b: SIMD4<Float>) -> (SIMD4<Float>, SIMD4<Float>) {
        let br = SIMD4(b[3], b[2], b[1], b[0])
        let cv = SIMD4(c32.0, c32.1, c32.2, c32.3)
        let sv = SIMD4(s32.0, s32.1, s32.2, s32.3)
        let u = a * cv + br * sv
        let v = (br * cv - a * sv) * SIMD4<Float>(1, -1, 1, -1)
        let U = dct3_4(u[0], u[1], u[2], u[3])
        let t = dct3_4(v[0], v[1], v[2], v[3])
        return (
            SIMD4(U[0], U[1] - t[3], U[1] + t[3], U[2] - t[2]),
            SIMD4(U[2] + t[2], U[3] - t[1], U[3] + t[1], -t[0])
        )
    }

    @inline(__always)
    private static func dct3_16(_ x: Lines) -> Lines {
        let l0 = x.lowHalf.lowHalf, l1 = x.lowHalf.highHalf
        let h0 = x.highHalf.lowHalf, h1 = x.highHalf.highHalf
        let h0r = SIMD4(h0[3], h0[2], h0[1], h0[0])
        let h1r = SIMD4(h1[3], h1[2], h1[1], h1[0])
        let e = dct3_8(l0 + h1r, l1 + h0r)
        let o = dct4_8(l0 - h1r, l1 - h0r)
        return Lines(
            e.0[0], o.0[0], e.0[1], o.0[1], e.0[2], o.0[2], e.0[3], o.0[3],
            e.1[0], o.1[0], e.1[1], o.1[1], e.1[2], o.1[2], e.1[3], o.1[3]
        )
    }

    @inline(__always)
    private static func dct4_16(_ x: Lines) -> Lines {
        let a0 = x.lowHalf.lowHalf, a1 = x.lowHalf.highHalf
        let h0 = x.highHalf.lowHalf, h1 = x.highHalf.highHalf
        let b0 = SIMD4(h1[3], h1[2], h1[1], h1[0])
        let b1 = SIMD4(h0[3], h0[2], h0[1], h0[0])
        let cv0 = SIMD4(c64.0, c64.1, c64.2, c64.3)
        let sv0 = SIMD4(s64.0, s64.1, s64.2, s64.3)
        let cv1 = SIMD4(c64.4, c64.5, c64.6, c64.7)
        let sv1 = SIMD4(s64.4, s64.5, s64.6, s64.7)
        let sgn = SIMD4<Float>(1, -1, 1, -1)
        let u0 = a0 * cv0 + b0 * sv0, u1 = a1 * cv1 + b1 * sv1
        let v0 = (b0 * cv0 - a0 * sv0) * sgn, v1 = (b1 * cv1 - a1 * sv1) * sgn
        let U = dct3_8(u0, u1)
        let t = dct3_8(v0, v1)
        return Lines(
            U.0[0], U.0[1] - t.1[3], U.0[1] + t.1[3], U.0[2] - t.1[2],
            U.0[2] + t.1[2], U.0[3] - t.1[1], U.0[3] + t.1[1], U.1[0] - t.1[0],
            U.1[0] + t.1[0], U.1[1] - t.0[3], U.1[1] + t.0[3], U.1[2] - t.0[2],
            U.1[2] + t.0[2], U.1[3] - t.0[1], U.1[3] + t.0[1], -t.0[0]
        )
    }

    private mutating func synthesize(_ low: Lines, _ high: Lines, into output: inout [Float], at place: Int) {
        let mirrored = Lines(
            high[15], high[14], high[13], high[12], high[11], high[10], high[9], high[8], high[7], high[6], high[5], high[4], high[3], high[2], high[1], high[0]
        )
        let window = Self.window
        let e = Self.dct3_16(low + mirrored)
        let d = Self.dct4_16(low - mirrored)
        newest = (newest + 60) & 63
        history[newest] = Lines(
            e[8], e[9], e[10], e[11], e[12], e[13], e[14], e[15],
            0, -e[15], -e[14], -e[13], -e[12], -e[11], -e[10], -e[9]
        )
        history[newest + 1] = Lines(
            d[8], d[9], d[10], d[11], d[12], d[13], d[14], d[15],
            -d[15], -d[14], -d[13], -d[12], -d[11], -d[10], -d[9], -d[8]
        )
        history[newest + 2] = Lines(
            -e[8], -e[7], -e[6], -e[5], -e[4], -e[3], -e[2], -e[1],
            -e[0], -e[1], -e[2], -e[3], -e[4], -e[5], -e[6], -e[7]
        )
        history[newest + 3] = Lines(
            -d[7], -d[6], -d[5], -d[4], -d[3], -d[2], -d[1], -d[0],
            -d[0], -d[1], -d[2], -d[3], -d[4], -d[5], -d[6], -d[7]
        )
        var left0 = Lines.zero, right0 = Lines.zero, left1 = Lines.zero, right1 = Lines.zero
        for part in stride(from: 0, to: 16, by: 2) {
            let slot0 = (newest + 4 * part) & 63
            let slot1 = (newest + 4 * part + 4) & 63 + 2
            left0 += history[slot0] * window[2 * part]
            right0 += history[slot0 + 1] * window[2 * part + 1]
            left1 += history[slot1] * window[2 * part + 2]
            right1 += history[slot1 + 1] * window[2 * part + 3]
        }
        let left = left0 + left1, right = right0 + right1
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
