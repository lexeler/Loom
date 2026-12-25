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

    private static let quarterPowers: [Float] = (-1023...1023).map { Float(pow(2, Double($0) / 4)) }

    let configuration: AACConfiguration
    private var channels: [AACChannel]
    private var spectrum: [SIMD4<Float>]
    private var overlaps: [SIMD4<Float>]
    private var masks = [Bool](repeating: false, count: 128)
    private var long = AACTransform.long
    private var short = AACTransform.short
    private var block = [SIMD4<Float>](repeating: .zero, count: 512)
    private var frame = [Float](repeating: 0, count: frameLength)
    private var sharedWindows = AACWindows()
    private var noise: UInt32 = 0x1f2e_3d4c

    init(_ configuration: AACConfiguration) {
        self.configuration = configuration
        channels = [AACChannel](repeating: AACChannel(), count: configuration.channels)
        spectrum = [SIMD4<Float>](repeating: .zero, count: 256 * configuration.channels)
        overlaps = [SIMD4<Float>](repeating: .zero, count: 512 * configuration.channels)
    }

    mutating func decode(_ bits: inout SoundBits, into output: inout [[Float]]) throws {
        var filled: UInt64 = 0
        while true {
            let element = bits.read(3)
            guard bits.left >= 0 else { throw LoomAudioPayloadError.truncated }
            switch element {
            case 0, 1:
                let first = try place(.init(tag: bits.read(4), isPair: element == 1), after: filled.nonzeroBitCount)
                for channel in first...(first + element) {
                    let bit = UInt64(1) << channel
                    guard channel < channels.count, filled & bit == 0 else { throw LoomAudioPayloadError.badFormat }
                    filled |= bit
                }
                if element == 1 {
                    try readPair(&bits, first)
                } else {
                    try readChannel(&bits, first, useShared: false)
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
                guard filled.nonzeroBitCount == channels.count else { throw LoomAudioPayloadError.badFormat }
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
        var useShared = false, mode = 0
        if bits.flag() {
            try sharedWindows.read(&bits, configuration.rateIndex)
            mode = bits.read(2)
            guard mode < 3 else { throw LoomAudioPayloadError.badFormat }
            for index in 0..<(sharedWindows.groups.count * sharedWindows.bands) { masks[index] = mode == 2 || mode == 1 && bits.flag() }
            useShared = true
        }
        try readChannel(&bits, first, useShared: useShared)
        try readChannel(&bits, first + 1, useShared: useShared)
        if mode > 0 { mix(first) }
        fillNoise(first, following: nil)
        fillNoise(first + 1, following: mode > 0 ? first : nil)
        if useShared { spread(first, flips: mode == 1) }
    }

    private mutating func readChannel(_ bits: inout SoundBits, _ index: Int, useShared: Bool) throws {
        try channels[index].read(&bits, configuration.rateIndex, useShared ? sharedWindows : nil, into: &spectrum, at: index * 256)
        guard bits.left >= 0 else { throw LoomAudioPayloadError.truncated }
    }

    private mutating func mix(_ first: Int) {
        let left = first * 256, right = left + 256
        for (index, band) in channels[first].windows.layout.enumerated() where masks[index] && channels[first].books[index] < 13 && channels[first + 1].books[index] < 13 {
            var start = band.first
            for _ in 0..<band.count {
                for line in start..<(start + band.width) {
                    let middle = spectrum[left + line], side = spectrum[right + line]
                    spectrum[left + line] = middle + side
                    spectrum[right + line] = middle - side
                }
                start += 32
            }
        }
    }

    private mutating func spread(_ first: Int, flips: Bool) {
        let left = first * 256, right = left + 256
        for (index, band) in channels[first].windows.layout.enumerated() where channels[first + 1].books[index] >= 14 {
            let isNegative = (channels[first + 1].books[index] == 14) != (flips && masks[index])
            let scale = (isNegative ? -1 : 1) * Self.quarterPowers[1023 - channels[first + 1].factors[index]]
            var start = band.first
            for _ in 0..<band.count {
                for line in start..<(start + band.width) { spectrum[right + line] = spectrum[left + line] * scale }
                start += 32
            }
        }
    }

    private mutating func fillNoise(_ index: Int, following leader: Int?) {
        for (number, band) in channels[index].windows.layout.enumerated() where channels[index].books[number] == 13 {
            let energy = Self.quarterPowers[1023 + channels[index].factors[number]]
            let copies = leader.map { masks[number] && channels[$0].books[number] == 13 } ?? false
            var start = band.first
            for _ in 0..<band.count {
                let lines = (index * 256 + start)..<(index * 256 + start + band.width)
                if copies, let leader {
                    let scale = Self.quarterPowers[1023 + channels[index].factors[number] - channels[leader].factors[number]]
                    for line in lines { spectrum[line] = spectrum[line + (leader - index) * 256] * scale }
                    start += 32
                    continue
                }
                var sum: Float = 0
                for line in lines {
                    var values = SIMD4<Float>()
                    for lane in 0..<4 {
                        noise = noise &* 1_664_525 &+ 1_013_904_223
                        let value = Float(Int32(bitPattern: noise))
                        values[lane] = value
                        sum += value * value
                    }
                    spectrum[line] = values
                }
                let scale = energy / sum.squareRoot()
                for line in lines { spectrum[line] *= scale }
                start += 32
            }
        }
    }

    private mutating func render(_ index: Int, into output: inout [Float]) {
        let start = index * 256, head = index * 512, tail = head + 256
        channels[index].shapeNoise(configuration.rateIndex, &spectrum, at: start, &frame)
        let windows = channels[index].windows, previous = channels[index].shape
        if windows.isShort {
            let fall = AACWindowShape.short[windows.shape].fall
            for window in 0..<8 {
                short.inverse(spectrum, at: start + window * 32, into: &block)
                let rise = AACWindowShape.short[window == 0 ? previous : windows.shape].rise, place = head + 112 + window * 32
                for line in 0..<32 {
                    overlaps[place + line] += block[line] * rise[line]
                    overlaps[place + 32 + line] += block[32 + line] * fall[line]
                }
            }
        } else {
            long.inverse(spectrum, at: start, into: &block)
            let rise = (windows.sequence == 3 ? AACWindowShape.short : AACWindowShape.long)[previous].rise
            let fall = (windows.sequence == 1 ? AACWindowShape.short : AACWindowShape.long)[windows.shape].fall
            let quiet = windows.sequence == 3 ? 112 : 0, flat = windows.sequence == 1 ? 112 : 0
            for line in 0..<rise.count { overlaps[head + quiet + line] += block[quiet + line] * rise[line] }
            for line in (quiet + rise.count)..<256 { overlaps[head + line] += block[line] }
            for line in 0..<flat { overlaps[tail + line] = block[256 + line] }
            for line in 0..<fall.count { overlaps[tail + flat + line] = block[256 + flat + line] * fall[line] }
        }
        for line in 0..<256 {
            let values = overlaps[head + line]
            let out = line * 4
            frame[out] = values[0]
            frame[out + 1] = values[1]
            frame[out + 2] = values[2]
            frame[out + 3] = values[3]
            overlaps[head + line] = overlaps[tail + line]
            overlaps[tail + line] = .zero
        }
        channels[index].shape = windows.shape
        output += frame
    }
}

struct AACWindows {
    struct Band {
        let first: Int
        let count: Int
        let width: Int

        var starts: StrideTo<Int> { stride(from: first, to: first + count * 32, by: 32) }
    }

    private(set) var sequence = 0
    private(set) var shape = 0
    private(set) var bands = 0
    private(set) var groups: [Range<Int>] = []
    private(set) var offsets: [Int] = []
    private(set) var layout: [Band] = []

    var isShort: Bool { sequence == 2 }

    init() {}

    mutating func copy(from other: AACWindows) {
        sequence = other.sequence
        shape = other.shape
        bands = other.bands
        offsets = other.offsets
        groups.removeAll(keepingCapacity: true)
        groups.append(contentsOf: other.groups)
        layout.removeAll(keepingCapacity: true)
        layout.append(contentsOf: other.layout)
    }

    mutating func read(_ bits: inout SoundBits, _ rateIndex: Int) throws {
        guard !bits.flag() else { throw LoomAudioPayloadError.badFormat }
        sequence = bits.read(2)
        shape = bits.read(1)
        offsets = AACBands.offsets(rateIndex, isShort: sequence == 2)
        groups.removeAll(keepingCapacity: true)
        groups.append(0..<1)
        if sequence == 2 {
            bands = bits.read(4)
            for window in 1..<8 {
                if bits.flag() { groups[groups.count - 1] = groups[groups.count - 1].lowerBound..<(window + 1) } else { groups.append(window..<(window + 1)) }
            }
        } else {
            bands = bits.read(6)
            guard !bits.flag() else { throw LoomAudioPayloadError.badFormat }
        }
        guard bands < offsets.count else { throw LoomAudioPayloadError.badFormat }
        layout.removeAll(keepingCapacity: true)
        for group in groups {
            let base = group.lowerBound * 32
            let count = group.count
            for band in 0..<bands {
                let start = offsets[band]
                layout.append(Band(first: base + start / 4, count: count, width: (offsets[band + 1] - start) / 4))
            }
        }
    }
}

struct AACChannel {
    private static let reflections: [[Float]] = (3...4).map { precision in
        (-8...7).map { code in
            let steps = Double(1 << (precision - 1)) + (code >= 0 ? -0.5 : 0.5)
            return Float(sin(Double(code) * Double.pi / 2 / steps))
        }
    }

    private struct Filter {
        let window: Int
        let bands: Range<Int>
        let isReversed: Bool
        let start: Int
        let count: Int
    }

    var windows = AACWindows()
    var books = [Int](repeating: 0, count: 128)
    var factors = [Int](repeating: 0, count: 128)
    var shape = 0
    private var filters: [Filter] = []
    private var filterWeights: [Float] = []
    private var scratchWeights: [Float] = []
    private var pulses: [(line: Int, amount: Int)] = []

    init() {}

    mutating func read(_ bits: inout SoundBits, _ rateIndex: Int, _ shared: AACWindows?, into spectrum: inout [SIMD4<Float>], at start: Int) throws {
        let gain = bits.read(8)
        if let shared {
            windows.copy(from: shared)
        } else {
            try windows.read(&bits, rateIndex)
        }
        try readBooks(&bits)
        try readFactors(&bits, gain)
        let hasPulses = bits.flag()
        if hasPulses { try readPulses(&bits) } else { pulses.removeAll(keepingCapacity: true) }
        if bits.flag() { try readFilters(&bits) } else {
            filters.removeAll(keepingCapacity: true)
            filterWeights.removeAll(keepingCapacity: true)
        }
        guard !bits.flag() else { throw LoomAudioPayloadError.badFormat }
        for line in start..<(start + 256) { spectrum[line] = .zero }
        if hasPulses {
            try readValues(&bits, into: &spectrum, at: start, scaling: false)
            for (line, amount) in pulses { add(amount, to: &spectrum, start, line) }
            for (index, band) in windows.layout.enumerated() where (1...11).contains(books[index]) {
                let scale = AACCodebook.scales[factors[index]]
                for first in band.starts {
                    for line in (start + first)..<(start + first + band.width) { spectrum[line] *= scale }
                }
            }
        } else {
            try readValues(&bits, into: &spectrum, at: start, scaling: true)
        }
    }

    private func add(_ amount: Int, to spectrum: inout [SIMD4<Float>], _ start: Int, _ line: Int) {
        guard let band = windows.layout.firstIndex(where: { line / 4 < $0.first + $0.width }), (1...11).contains(books[band]) else { return }
        let value = spectrum[start + line / 4][line % 4], size = Int(pow(Double(abs(value)), 0.75).rounded()) + amount
        let power = AACCodebook.powers[min(size, 8191)]
        spectrum[start + line / 4][line % 4] = value > 0 ? power : 0 - power
    }

    func shapeNoise(_ rateIndex: Int, _ spectrum: inout [SIMD4<Float>], at start: Int, _ lines: inout [Float]) {
        guard !filters.isEmpty else { return }
        let limit = min(AACBands.filterLimit(rateIndex, isShort: windows.isShort), windows.bands)
        for filter in filters {
            let low = windows.offsets[min(filter.bands.lowerBound, limit)] / 4, count = windows.offsets[min(filter.bands.upperBound, limit)] - low * 4
            let places = 0..<(count / 4), first = start + filter.window * 32 + low, last = first + count / 4 - 1
            for place in places {
                let values = filter.isReversed ? spectrum[last - place] : spectrum[first + place]
                for lane in 0..<4 { lines[place * 4 + lane] = values[filter.isReversed ? 3 - lane : lane] }
            }
            let weightStart = filter.start, weightCount = filter.count
            for line in 0..<count {
                var value = lines[line]
                let order = min(line, weightCount)
                for index in 0..<order { value -= lines[line - 1 - index] * filterWeights[weightStart + index] }
                lines[line] = value
            }
            for place in places {
                let values = SIMD4(lines[place * 4], lines[place * 4 + 1], lines[place * 4 + 2], lines[place * 4 + 3])
                if filter.isReversed {
                    spectrum[last - place] = SIMD4(values[3], values[2], values[1], values[0])
                } else {
                    spectrum[first + place] = values
                }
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

    private mutating func readPulses(_ bits: inout SoundBits) throws {
        guard !windows.isShort else { throw LoomAudioPayloadError.badFormat }
        let count = bits.read(2) + 1, band = bits.read(6)
        guard band < windows.offsets.count else { throw LoomAudioPayloadError.badFormat }
        var line = windows.offsets[band]
        pulses.removeAll(keepingCapacity: true)
        for _ in 0..<count {
            line += bits.read(5)
            guard line < 1024 else { throw LoomAudioPayloadError.badFormat }
            pulses.append((line, bits.read(4)))
        }
    }

    private mutating func readFilters(_ bits: inout SoundBits) throws {
        let isShort = windows.isShort
        filters.removeAll(keepingCapacity: true)
        filterWeights.removeAll(keepingCapacity: true)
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
                    let weightStart = filterWeights.count
                    let table = Self.reflections[precision - 3]
                    scratchWeights.removeAll(keepingCapacity: true)
                    for step in 0..<order {
                        let code = bits.readSigned(width)
                        let reflection = table[code + 8]
                        for index in 0..<step {
                            filterWeights[weightStart + index] = scratchWeights[index] + reflection * scratchWeights[step - 1 - index]
                        }
                        filterWeights.append(reflection)
                        scratchWeights.removeAll(keepingCapacity: true)
                        for index in 0...step { scratchWeights.append(filterWeights[weightStart + index]) }
                    }
                    filters.append(Filter(window: window, bands: bottom..<top, isReversed: isReversed, start: weightStart, count: order))
                }
                top = bottom
            }
        }
    }

    private func readValues(_ bits: inout SoundBits, into spectrum: inout [SIMD4<Float>], at start: Int, scaling: Bool) throws {
        for (index, band) in windows.layout.enumerated() where (1...11).contains(books[index]) {
            let codes = AACCodebook.spectrum[books[index] - 1]
            let scale = scaling ? AACCodebook.scales[factors[index]] : 1
            var first = band.first
            for _ in 0..<band.count {
                if scaling {
                    for line in (start + first)..<(start + first + band.width) { spectrum[line] = try codes.readLines(&bits) * scale }
                } else {
                    for line in (start + first)..<(start + first + band.width) { spectrum[line] = try codes.readLines(&bits) }
                }
                guard bits.left >= 0 else { throw LoomAudioPayloadError.truncated }
                first += 32
            }
        }
    }
}
