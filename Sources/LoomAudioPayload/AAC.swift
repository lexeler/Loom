import Foundation

struct AACConfiguration: Equatable {
    static let rates = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350]
    private static let boundaries = [92017, 75132, 55426, 46009, 37566, 27713, 23004, 18783, 13856, 11502, 9391]

    struct Element: Equatable {
        let tag: Int
        let isPair: Bool
    }

    let rate: Int
    let rateIndex: Int
    let channels: Int
    let layout: [Element]

    init(rateIndex: Int, channels: Int) throws {
        guard Self.rates.indices.contains(rateIndex), (1...2).contains(channels) else { throw LoomAudioPayloadError.badFormat }
        (rate, self.rateIndex, self.channels, layout) = (Self.rates[rateIndex], rateIndex, channels, [])
    }

    init(_ bits: inout SoundBits) throws {
        guard Self.readKind(&bits) == 2 else { throw LoomAudioPayloadError.badFormat }
        let index = bits.read(4)
        if index == 15 {
            let rate = bits.read(24)
            self.rate = rate
            rateIndex = Self.boundaries.firstIndex { rate >= $0 } ?? 11
        } else {
            guard Self.rates.indices.contains(index) else { throw LoomAudioPayloadError.badFormat }
            (rate, rateIndex) = (Self.rates[index], index)
        }
        let count = bits.read(4)
        guard !bits.flag() else { throw LoomAudioPayloadError.badFormat }
        if bits.flag() { bits.skip(14) }
        bits.skip(1)
        layout = count == 0 ? try Self.readLayout(&bits) : []
        channels = count == 0 ? layout.reduce(0) { $0 + ($1.isPair ? 2 : 1) } : count
        guard bits.left >= 0, (1...2).contains(channels) else { throw LoomAudioPayloadError.badFormat }
        if bits.left >= 17, bits.read(11) == 0x2b7, Self.readKind(&bits) == 5, bits.flag() { throw LoomAudioPayloadError.badFormat }
    }

    private static func readKind(_ bits: inout SoundBits) -> Int {
        let kind = bits.read(5)
        return kind == 31 ? 32 + bits.read(6) : kind
    }

    static func readLayout(_ bits: inout SoundBits) throws -> [Element] {
        bits.skip(10)
        let speakers = bits.read(4) + bits.read(4) + bits.read(4)
        let effects = bits.read(2), notes = bits.read(3), coupled = bits.read(4)
        for width in [4, 4, 3] where bits.flag() { bits.skip(width) }
        guard effects == 0, coupled == 0 else { throw LoomAudioPayloadError.badFormat }
        let layout = (0..<speakers).map { _ in
            let isPair = bits.flag()
            return Element(tag: bits.read(4), isPair: isPair)
        }
        bits.skip(notes * 4)
        bits.align()
        bits.skip(bits.read(8) * 8)
        guard bits.left >= 0 else { throw LoomAudioPayloadError.truncated }
        return layout
    }
}

struct AACDecoder {
    static let frameLength = 1024
    private static let longTransform = AACTransform(size: 1024)
    private static let shortTransform = AACTransform(size: 128)

    let configuration: AACConfiguration
    private var channels: [AACChannel]
    private var masks = [Bool](repeating: false, count: 128)
    private var long = AACDecoder.longTransform
    private var short = AACDecoder.shortTransform
    private var block = [SoundLanes](repeating: .zero, count: 512)
    private var sound = [Float](repeating: 0, count: frameLength)
    private var noise: UInt32 = 0x1f2e_3d4c

    init(_ configuration: AACConfiguration) {
        self.configuration = configuration
        channels = [AACChannel](repeating: AACChannel(), count: configuration.channels)
    }

    mutating func decode(_ bits: inout SoundBits, into output: inout [[Float]]) throws {
        var filled = Set<Int>()
        while true {
            let element = bits.read(3)
            guard bits.left >= 0 else { throw LoomAudioPayloadError.truncated }
            switch element {
            case 0, 1:
                let first = try place(.init(tag: bits.read(4), isPair: element == 1), after: filled.count)
                for channel in first...(first + element) {
                    guard channel < channels.count, filled.insert(channel).inserted else { throw LoomAudioPayloadError.badFormat }
                }
                if element == 1 {
                    try readPair(&bits, first)
                } else {
                    try readChannel(&bits, first, shared: nil)
                    fillNoise(first, following: nil)
                }
            case 4:
                bits.skip(4)
                let isAligned = bits.flag()
                var count = bits.read(8)
                if count == 255 { count += bits.read(8) }
                if isAligned { bits.align() }
                bits.skip(count * 8)
            case 5:
                guard try AACConfiguration.readLayout(&bits) == configuration.layout else { throw LoomAudioPayloadError.badFormat }
            case 6:
                var count = bits.read(4)
                if count == 15 { count += bits.read(8) - 1 }
                if count > 0, [13, 14].contains(bits.peek(4)) { throw LoomAudioPayloadError.badFormat }
                bits.skip(count * 8)
            case 7:
                guard filled.count == channels.count else { throw LoomAudioPayloadError.badFormat }
                for index in channels.indices { render(index, into: &output[index]) }
                return
            default:
                throw LoomAudioPayloadError.badFormat
            }
        }
    }

    private func place(_ element: AACConfiguration.Element, after count: Int) throws -> Int {
        guard !configuration.layout.isEmpty else { return count }
        guard let index = configuration.layout.firstIndex(of: element) else { throw LoomAudioPayloadError.badFormat }
        return configuration.layout[..<index].reduce(0) { $0 + ($1.isPair ? 2 : 1) }
    }

    private mutating func readPair(_ bits: inout SoundBits, _ first: Int) throws {
        var windows: AACWindows?, mode = 0
        if bits.flag() {
            let shared = try AACWindows(&bits, configuration.rateIndex)
            mode = bits.read(2)
            guard mode < 3 else { throw LoomAudioPayloadError.badFormat }
            for index in 0..<(shared.groups.count * shared.bands) { masks[index] = mode == 2 || mode == 1 && bits.flag() }
            windows = shared
        }
        try readChannel(&bits, first, shared: windows)
        try readChannel(&bits, first + 1, shared: windows)
        if mode > 0 { mix(first) }
        fillNoise(first, following: nil)
        fillNoise(first + 1, following: mode > 0 ? first : nil)
        if windows != nil { spread(first, flips: mode == 1) }
    }

    private mutating func readChannel(_ bits: inout SoundBits, _ index: Int, shared: AACWindows?) throws {
        try channels[index].read(&bits, configuration.rateIndex, shared)
        guard bits.left >= 0 else { throw LoomAudioPayloadError.truncated }
    }

    private mutating func mix(_ first: Int) {
        let windows = channels[first].windows
        var left: [Float] = [], right: [Float] = []
        swap(&left, &channels[first].spectrum)
        swap(&right, &channels[first + 1].spectrum)
        for (index, band) in windows.layout.enumerated() where masks[index] && channels[first].books[index] < 13 && channels[first + 1].books[index] < 13 {
            for start in band.starts {
                for line in stride(from: start, to: start + band.width, by: 4) {
                    let middle = left[four: line], side = right[four: line]
                    left[four: line] = middle + side
                    right[four: line] = middle - side
                }
            }
        }
        swap(&left, &channels[first].spectrum)
        swap(&right, &channels[first + 1].spectrum)
    }

    private mutating func spread(_ first: Int, flips: Bool) {
        let windows = channels[first].windows
        for (index, band) in windows.layout.enumerated() where channels[first + 1].books[index] >= 14 {
            let isNegative = (channels[first + 1].books[index] == 14) != (flips && masks[index])
            let scale = (isNegative ? -1 : 1) * Float(pow(0.5, Double(channels[first + 1].factors[index]) / 4))
            for start in band.starts {
                for line in start..<(start + band.width) { channels[first + 1].spectrum[line] = channels[first].spectrum[line] * scale }
            }
        }
    }

    private mutating func fillNoise(_ index: Int, following leader: Int?) {
        for (number, band) in channels[index].windows.layout.enumerated() where channels[index].books[number] == 13 {
            let energy = Float(pow(2, Double(channels[index].factors[number]) / 4))
            let copies = leader.map { masks[number] && channels[$0].books[number] == 13 } ?? false
            for start in band.starts {
                let lines = start..<(start + band.width)
                if copies, let leader {
                    let scale = Float(pow(2, Double(channels[index].factors[number] - channels[leader].factors[number]) / 4))
                    for line in lines { channels[index].spectrum[line] = channels[leader].spectrum[line] * scale }
                    continue
                }
                var sum: Float = 0
                for line in lines {
                    noise = noise &* 1_664_525 &+ 1_013_904_223
                    let value = Float(Int32(bitPattern: noise))
                    channels[index].spectrum[line] = value
                    sum += value * value
                }
                let scale = energy / sum.squareRoot()
                for line in lines { channels[index].spectrum[line] *= scale }
            }
        }
    }

    private mutating func render(_ index: Int, into output: inout [Float]) {
        channels[index].shapeNoise(configuration.rateIndex)
        let windows = channels[index].windows, previous = channels[index].shape, size = Self.frameLength / 4
        var tail: [SoundLanes] = []
        swap(&tail, &channels[index].tail)
        if windows.isShort {
            let fall = AACWindowShapes.short(windows.shape).fall
            tail += repeatElement(.zero, count: size)
            for window in 0..<8 {
                short.inverse(channels[index].spectrum, at: window * 128, into: &block)
                let rise = AACWindowShapes.short(window == 0 ? previous : windows.shape).rise, start = 112 + window * 32
                for line in 0..<32 {
                    tail[start + line] += block[line] * rise[line]
                    tail[start + 32 + line] += block[32 + line] * fall[line]
                }
            }
            write(tail)
            tail.removeFirst(size)
        } else {
            long.inverse(channels[index].spectrum, at: 0, into: &block)
            let rise = windows.sequence == 3 ? AACWindowShapes.short(previous).rise : AACWindowShapes.long(previous).rise
            let fall = windows.sequence == 1 ? AACWindowShapes.short(windows.shape).fall : AACWindowShapes.long(windows.shape).fall
            let quiet = windows.sequence == 3 ? 112 : 0, flat = windows.sequence == 1 ? 112 : 0
            for line in 0..<rise.count { tail[quiet + line] += block[quiet + line] * rise[line] }
            for line in (quiet + rise.count)..<max(quiet + rise.count, size) { tail[line] += block[line] }
            write(tail)
            for line in 0..<flat { tail[line] = block[size + line] }
            for line in 0..<fall.count { tail[flat + line] = block[size + flat + line] * fall[line] }
            for line in (flat + fall.count)..<max(flat + fall.count, size) { tail[line] = .zero }
        }
        swap(&tail, &channels[index].tail)
        channels[index].shape = windows.shape
        output += sound
    }

    private mutating func write(_ lines: [SoundLanes]) {
        for line in 0..<(sound.count / 8) { sound[eight: 8 * line] = SIMD8(lowHalf: lines[2 * line], highHalf: lines[2 * line + 1]) }
    }
}

struct AACWindows {
    struct Band {
        let first: Int
        let windows: Int
        let width: Int

        var starts: StrideTo<Int> { stride(from: first, to: first + 128 * windows, by: 128) }
    }

    let sequence: Int
    let shape: Int
    let bands: Int
    let groups: [Range<Int>]
    let offsets: [Int]
    let layout: [Band]

    var isShort: Bool { sequence == 2 }

    init() { (sequence, shape, bands, groups, offsets, layout) = (0, 0, 0, [], [], []) }

    init(_ bits: inout SoundBits, _ rateIndex: Int) throws {
        guard !bits.flag() else { throw LoomAudioPayloadError.badFormat }
        sequence = bits.read(2)
        shape = bits.read(1)
        offsets = AACBands.offsets(rateIndex, isShort: sequence == 2)
        var groups = [0..<1]
        if sequence == 2 {
            bands = bits.read(4)
            for window in 1..<8 {
                if bits.flag() { groups[groups.count - 1] = groups[groups.count - 1].lowerBound..<(window + 1) } else { groups.append(window..<(window + 1)) }
            }
        } else {
            bands = bits.read(6)
            guard !bits.flag() else { throw LoomAudioPayloadError.badFormat }
        }
        self.groups = groups
        guard bands < offsets.count else { throw LoomAudioPayloadError.badFormat }
        let bands = bands, offsets = offsets
        layout = groups.flatMap { group in
            (0..<bands).map { band in Band(first: group.lowerBound * 128 + offsets[band], windows: group.count, width: offsets[band + 1] - offsets[band]) }
        }
    }
}

struct AACChannel {
    private struct Filter {
        let window: Int
        let bands: Range<Int>
        let isReversed: Bool
        let weights: [Float]
    }

    private static let powers = (0..<8192).map { Float(pow(Double($0), 4 / 3)) }
    private static let roots = (0..<4).map { Float(pow(2, Double($0) / 4)) }
    private static let scales = (0..<256).map { Float(sign: .plus, exponent: $0 / 4 - 25, significand: roots[$0 % 4]) }

    var windows = AACWindows()
    var books = [Int](repeating: 0, count: 128)
    var factors = [Int](repeating: 0, count: 128)
    var spectrum = [Float](repeating: 0, count: 1024)
    var tail = [SoundLanes](repeating: .zero, count: 256)
    var shape = 0
    private var values = [Int](repeating: 0, count: 1024)
    private var filters: [Filter] = []

    mutating func read(_ bits: inout SoundBits, _ rateIndex: Int, _ shared: AACWindows?) throws {
        let gain = bits.read(8)
        windows = try shared ?? AACWindows(&bits, rateIndex)
        try readBooks(&bits)
        try readFactors(&bits, gain)
        for index in values.indices { values[index] = 0 }
        let pulses = bits.flag() ? try readPulses(&bits) : []
        filters = bits.flag() ? try readFilters(&bits) : []
        guard !bits.flag() else { throw LoomAudioPayloadError.badFormat }
        try readValues(&bits)
        for (line, amount) in pulses { values[line] += values[line] > 0 ? amount : -amount }
        scale()
    }

    mutating func shapeNoise(_ rateIndex: Int) {
        let limit = min(AACBands.filterLimit(rateIndex, isShort: windows.isShort), windows.bands)
        for filter in filters {
            let start = filter.window * 128 + windows.offsets[min(filter.bands.lowerBound, limit)]
            let end = filter.window * 128 + windows.offsets[min(filter.bands.upperBound, limit)]
            let step = filter.isReversed ? -1 : 1
            var line = filter.isReversed ? end - 1 : start
            for count in 0..<(end - start) {
                var value = spectrum[line]
                for index in 0..<min(count, filter.weights.count) { value -= spectrum[line - (index + 1) * step] * filter.weights[index] }
                spectrum[line] = value
                line += step
            }
        }
    }

    private mutating func readBooks(_ bits: inout SoundBits) throws {
        let width = windows.isShort ? 3 : 5, escape = 1 << width - 1
        for group in windows.groups.indices {
            var band = 0
            while band < windows.bands {
                let book = bits.read(4)
                var length = 0, step = 0
                repeat {
                    step = bits.read(width)
                    length += step
                } while step == escape && bits.left >= 0
                guard bits.left >= 0 else { throw LoomAudioPayloadError.truncated }
                guard book != 12, length <= windows.bands - band else { throw LoomAudioPayloadError.badFormat }
                for index in band..<(band + length) { books[group * windows.bands + index] = book }
                band += length
            }
        }
    }

    private mutating func readFactors(_ bits: inout SoundBits, _ start: Int) throws {
        var gain = start, noise = start - 90, position = 0, hasNoise = false
        for index in windows.layout.indices {
            switch books[index] {
            case 0:
                factors[index] = 0
            case 13:
                noise += hasNoise ? AACCodebook.factors.read(&bits) - 60 : bits.read(9) - 256
                hasNoise = true
                guard abs(noise) < 512 else { throw LoomAudioPayloadError.badFormat }
                factors[index] = noise
            case 14, 15:
                position += AACCodebook.factors.read(&bits) - 60
                guard abs(position) < 512 else { throw LoomAudioPayloadError.badFormat }
                factors[index] = position
            default:
                gain += AACCodebook.factors.read(&bits) - 60
                guard (0...255).contains(gain) else { throw LoomAudioPayloadError.badFormat }
                factors[index] = gain
            }
        }
    }

    private func readPulses(_ bits: inout SoundBits) throws -> [(line: Int, amount: Int)] {
        guard !windows.isShort else { throw LoomAudioPayloadError.badFormat }
        let count = bits.read(2) + 1, band = bits.read(6)
        guard band < windows.offsets.count else { throw LoomAudioPayloadError.badFormat }
        var line = windows.offsets[band]
        return try (0..<count).map { _ in
            line += bits.read(5)
            guard line < 1024 else { throw LoomAudioPayloadError.badFormat }
            return (line, bits.read(4))
        }
    }

    private func readFilters(_ bits: inout SoundBits) throws -> [Filter] {
        let isShort = windows.isShort
        var filters: [Filter] = []
        for window in 0..<(isShort ? 8 : 1) {
            let count = bits.read(isShort ? 1 : 2)
            guard count > 0 else { continue }
            let precision = bits.read(1) + 3
            var top = windows.offsets.count - 1
            for _ in 0..<count {
                let bottom = max(0, top - bits.read(isShort ? 4 : 6)), order = bits.read(isShort ? 3 : 5)
                guard order <= (isShort ? 7 : 12) else { throw LoomAudioPayloadError.badFormat }
                if order > 0 {
                    let isReversed = bits.flag(), width = precision - bits.read(1)
                    let reflections = (0..<order).map { _ in Self.reflection(bits.readSigned(width), precision) }
                    filters.append(Filter(window: window, bands: bottom..<top, isReversed: isReversed, weights: Self.weights(reflections)))
                }
                top = bottom
            }
        }
        return filters
    }

    private static func reflection(_ code: Int, _ precision: Int) -> Float {
        let steps = Double(1 << (precision - 1)) + (code >= 0 ? -0.5 : 0.5)
        return Float(sin(Double(code) * Double.pi / 2 / steps))
    }

    private static func weights(_ reflections: [Float]) -> [Float] {
        reflections.reduce(into: []) { weights, reflection in
            weights = zip(weights, weights.reversed()).map { $0 + reflection * $1 } + [reflection]
        }
    }

    private mutating func readValues(_ bits: inout SoundBits) throws {
        for (index, band) in windows.layout.enumerated() where (1...11).contains(books[index]) {
            let book = books[index], codes = AACCodebook.spectrum[book - 1]
            for start in band.starts {
                var line = start
                while line < start + band.width {
                    let symbol = codes.read(&bits)
                    line += book < 5 ? readFour(&bits, symbol, line, isSigned: book < 3) : try readTwo(&bits, symbol, line, book)
                }
                guard bits.left >= 0 else { throw LoomAudioPayloadError.truncated }
            }
        }
    }

    private mutating func readFour(_ bits: inout SoundBits, _ symbol: Int, _ line: Int, isSigned: Bool) -> Int {
        let digits = (symbol / 27, symbol / 9 % 3, symbol / 3 % 3, symbol % 3), shift = isSigned ? 1 : 0
        (values[line], values[line + 1]) = (digits.0 - shift, digits.1 - shift)
        (values[line + 2], values[line + 3]) = (digits.2 - shift, digits.3 - shift)
        if !isSigned { for index in line..<(line + 4) where values[index] != 0 && bits.flag() { values[index] = -values[index] } }
        return 4
    }

    private mutating func readTwo(_ bits: inout SoundBits, _ symbol: Int, _ line: Int, _ book: Int) throws -> Int {
        let base = book < 7 ? 9 : book < 9 ? 8 : book < 11 ? 13 : 17, shift = book < 7 ? 4 : 0
        var pair = (symbol / base - shift, symbol % base - shift)
        if book > 6 {
            let isFirstNegative = pair.0 != 0 && bits.flag(), isSecondNegative = pair.1 != 0 && bits.flag()
            if book == 11 {
                if pair.0 == 16 { pair.0 = try Self.readEscape(&bits) }
                if pair.1 == 16 { pair.1 = try Self.readEscape(&bits) }
            }
            if isFirstNegative { pair.0 = -pair.0 }
            if isSecondNegative { pair.1 = -pair.1 }
        }
        (values[line], values[line + 1]) = pair
        return 2
    }

    private static func readEscape(_ bits: inout SoundBits) throws -> Int {
        var width = 4
        while bits.flag() { width += 1 }
        guard width <= 12 else { throw LoomAudioPayloadError.badFormat }
        return 1 << width + bits.read(width)
    }

    private mutating func scale() {
        let powers = Self.powers, scales = Self.scales
        for index in spectrum.indices { spectrum[index] = 0 }
        for (index, band) in windows.layout.enumerated() where (1...11).contains(books[index]) {
            let scale = scales[factors[index]]
            for start in band.starts {
                for line in start..<(start + band.width) where values[line] != 0 {
                    let power = powers[min(abs(values[line]), 8191)] * scale
                    spectrum[line] = values[line] < 0 ? -power : power
                }
            }
        }
    }
}
