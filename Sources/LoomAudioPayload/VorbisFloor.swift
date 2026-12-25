import Foundation

enum VorbisFloor {
    case curve(VorbisCurve)
    case lines(VorbisLines)

    init(_ bits: inout VorbisBits, books: [VorbisBook], sizes: [Int]) throws {
        switch bits.read(16) {
        case 0: self = .curve(try VorbisCurve(&bits, books: books, sizes: sizes))
        case 1: self = .lines(try VorbisLines(&bits, books: books))
        default: throw LoomAudioPayloadError.badFormat
        }
    }

    func decode(_ bits: inout VorbisBits, books: [VorbisBook]) -> [Float]? {
        switch self {
        case .curve(let floor): return floor.decode(&bits, books: books)
        case .lines(let floor): return floor.decode(&bits, books: books)
        }
    }

    func apply(_ shape: [Float], to spectrum: inout [Float], count: Int) {
        switch self {
        case .curve(let floor): floor.apply(shape, to: &spectrum, count: count)
        case .lines(let floor): floor.apply(shape, to: &spectrum, count: count)
        }
    }
}

struct VorbisCurve {
    private let order: Int
    private let amplitudeWidth: Int
    private let loudest: Int
    private let choices: [Int]
    private let maps: [(places: [UInt16], cosines: [SIMD8<Double>])]

    init(_ bits: inout VorbisBits, books: [VorbisBook], sizes: [Int]) throws {
        let rate: Int, mapSize: Int
        (order, rate, mapSize, amplitudeWidth, loudest) = (bits.read(8), bits.read(16), bits.read(16), bits.read(6), bits.read(8))
        choices = (0..<(bits.read(4) + 1)).map { _ in bits.read(8) }
        guard order > 0, rate > 0, mapSize > 0, (1...32).contains(amplitudeWidth), choices.allSatisfy({ books.indices.contains($0) && books[$0].hasValues }) else {
            throw LoomAudioPayloadError.badFormat
        }
        func bark(_ value: Double) -> Double { 13.1 * atan(0.00074 * value) + 2.24 * atan(0.0000000185 * value * value) + 0.0001 * value }
        let scale = Double(mapSize) / bark(Double(rate) / 2)
        maps = sizes.map { size in
            var places: [UInt16] = [], cosines: [SIMD8<Double>] = [], last = -1, count = 0
            for index in 0..<(size / 2) {
                let place = min(mapSize - 1, Int(bark(Double(rate) * Double(index) / Double(size)) * scale))
                if place != last {
                    if count.isMultiple(of: 8) { cosines.append(.zero) }
                    cosines[count / 8][count % 8] = cos(Double.pi * Double(place) / Double(mapSize))
                    (last, count) = (place, count + 1)
                }
                places.append(UInt16(count - 1))
            }
            return (places, cosines)
        }
    }

    func decode(_ bits: inout VorbisBits, books: [VorbisBook]) -> [Float]? {
        let amplitude = bits.read(amplitudeWidth)
        guard amplitude > 0, bits.left >= 0 else { return nil }
        let choice = bits.read(VorbisBits.width(choices.count))
        guard choices.indices.contains(choice) else { return nil }
        let book = books[choices[choice]]
        var shape = [Float(amplitude) * Float(loudest) / Float(1 << amplitudeWidth - 1)], last: Float = 0
        while shape.count <= order {
            guard let entry = book.decode(&bits) else { return nil }
            let start = entry * book.dimensions
            for index in start..<(start + min(book.dimensions, order + 1 - shape.count)) { shape.append(book.values[index] + last) }
            last = shape[shape.count - 1]
        }
        return shape
    }

    func apply(_ shape: [Float], to spectrum: inout [Float], count: Int) {
        guard let map = maps.first(where: { $0.places.count == count }) else { return }
        let gains = gains(at: map.cosines, shape.dropFirst().map { cos(Double($0)) }, amplitude: Double(shape[0]))
        for index in 0..<count { spectrum[index] *= gains[Int(map.places[index])] }
    }

    private func gains(at cosines: [SIMD8<Double>], _ roots: [Double], amplitude: Double) -> [Float] {
        var gains: [Float] = []
        gains.reserveCapacity(cosines.count * 8)
        for places in cosines {
            var parts = (SIMD8<Double>(repeating: 0.25), SIMD8<Double>(repeating: 0.25))
            for index in stride(from: 0, to: order - 1, by: 2) {
                let even = roots[index] - places, odd = roots[index + 1] - places
                parts = (parts.0 * even * even * 4, parts.1 * odd * odd * 4)
            }
            if order.isMultiple(of: 2) {
                parts = (parts.0 * (1 + places) * 2, parts.1 * (1 - places) * 2)
            } else {
                let even = roots[order - 1] - places
                parts = (parts.0 * even * even * 4, parts.1 * (1 - places * places) * 4)
            }
            let levels = amplitude / (parts.0 + parts.1).squareRoot() - Double(loudest)
            for lane in 0..<8 { gains.append(Float(exp(0.11512925 * levels[lane]))) }
        }
        return gains
    }
}

struct VorbisLines {
    private struct Group {
        let count: Int
        let width: Int
        let master: Int
        let books: [Int?]
    }

    private static let mostPoints = 65
    private static let ranges = [256, 128, 86, 64]
    private static let levels = (0..<256).map { Float(pow(10, (Double($0) - 255) * 140 / 256 / 20)) }

    private let parts: [Group]
    private let step: Int
    private let points: [Int]
    private let order: [Int]
    private let neighbors: [(low: Int, high: Int)]

    init(_ bits: inout VorbisBits, books: [VorbisBook]) throws {
        let kinds = (0..<bits.read(5)).map { _ in bits.read(4) }
        var groups: [Group] = []
        for _ in 0..<((kinds.max() ?? -1) + 1) {
            let count = bits.read(3) + 1, width = bits.read(2), master = width > 0 ? bits.read(8) : 0
            let choices = (0..<(1 << width)).map { _ -> Int? in
                let book = bits.read(8)
                return book > 0 ? book - 1 : nil
            }
            guard width == 0 || books.indices.contains(master), choices.allSatisfy({ $0.map(books.indices.contains) ?? true }) else { throw LoomAudioPayloadError.badFormat }
            groups.append(Group(count: count, width: width, master: master, books: choices))
        }
        parts = kinds.map { groups[$0] }
        step = bits.read(2) + 1
        let width = bits.read(4)
        var points = [0, 1 << width]
        for part in parts { for _ in 0..<part.count { points.append(bits.read(width)) } }
        guard points.count <= Self.mostPoints, Set(points).count == points.count, bits.left >= 0 else { throw LoomAudioPayloadError.badFormat }
        self.points = points
        order = points.indices.sorted { points[$0] < points[$1] }
        neighbors = points.indices.map { index in
            let earlier = points.indices.prefix(index)
            return (earlier.filter { points[$0] < points[index] }.max { points[$0] < points[$1] } ?? 0,
                    earlier.filter { points[$0] > points[index] }.min { points[$0] < points[$1] } ?? 0)
        }
    }

    func decode(_ bits: inout VorbisBits, books: [VorbisBook]) -> [Float]? {
        guard bits.flag() else { return nil }
        let range = Self.ranges[step - 1], width = VorbisBits.width(range - 1)
        var heights = [bits.read(width), bits.read(width)]
        for part in parts {
            var choice = 0
            if part.width > 0 {
                guard let entry = books[part.master].decode(&bits) else { return nil }
                choice = entry
            }
            for _ in 0..<part.count {
                guard let book = part.books[choice & (1 << part.width - 1)] else {
                    heights.append(0)
                    choice >>= part.width
                    continue
                }
                choice >>= part.width
                guard let height = books[book].decode(&bits) else { return nil }
                heights.append(height)
            }
        }
        guard bits.left >= 0 else { return nil }
        return unwrapped(heights, range)
    }

    private func unwrapped(_ heights: [Int], _ range: Int) -> [Float] {
        var values = heights, isUsed = [Bool](repeating: false, count: heights.count)
        (isUsed[0], isUsed[1]) = (true, true)
        for index in values.indices.dropFirst(2) {
            let (low, high) = neighbors[index], change = heights[index]
            let expected = Self.height(points[low], values[low], points[high], values[high], at: points[index])
            values[index] = expected
            guard change > 0 else { continue }
            (isUsed[low], isUsed[high], isUsed[index]) = (true, true, true)
            let above = range - expected, room = 2 * min(above, expected)
            if change >= room {
                values[index] = above > expected ? change : range - 1 - change
            } else {
                values[index] = change & 1 == 0 ? expected + change / 2 : expected - (change + 1) / 2
            }
            values[index] &= 0x7fff
        }
        return values.indices.map { isUsed[$0] ? Float(min(values[$0] * step, 255)) : -1 }
    }

    private static func height(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int, at x: Int) -> Int {
        let rise = abs(y1 - y0) * (x - x0) / (x1 - x0)
        return y1 < y0 ? y0 - rise : y0 + rise
    }

    func apply(_ shape: [Float], to spectrum: inout [Float], count: Int) {
        let levels = Self.levels
        var x = 0, y = Int(shape[0])
        for index in order.dropFirst() where shape[index] >= 0 {
            let next = points[index], height = Int(shape[index]), width = next - x, base = (height - y) / width
            let turn = height < y ? base - 1 : base + 1, rest = abs(height - y) - abs(base) * width
            var level = y, error = 0
            for place in x..<min(next, max(x, count)) {
                spectrum[place] *= levels[level]
                error += rest
                if error >= width {
                    error -= width
                    level += turn
                } else {
                    level += base
                }
            }
            (x, y) = (next, height)
        }
        for place in stride(from: x, to: count, by: 1) { spectrum[place] *= levels[y] }
    }
}
