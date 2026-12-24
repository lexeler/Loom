import Foundation

struct MP3Header: Equatable {
    private static let rates = [44100, 48000, 32000]
    private static let bitRates = [[0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320], [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]]

    let version: Int
    let rateIndex: Int
    let channels: Int
    let stereo: Int
    let bitRate: Int
    let isPadded: Bool
    let hasChecksum: Bool

    init?(_ bytes: [UInt8], at start: Int) {
        guard start >= 0, start <= bytes.count - 4, bytes[start] == 255, bytes[start + 1] & 0xe6 == 0xe2, bytes[start + 1] & 0x18 != 8 else { return nil }
        let bits = Int(bytes[start + 2]), mode = Int(bytes[start + 3])
        guard bits >> 4 < 15, bits >> 2 & 3 < 3 else { return nil }
        version = bytes[start + 1] & 0x18 == 0x18 ? 0 : bytes[start + 1] & 0x18 == 0x10 ? 1 : 2
        rateIndex = bits >> 2 & 3
        channels = mode >> 6 == 3 ? 1 : 2
        stereo = mode >> 6 == 1 ? mode >> 4 & 3 : 0
        bitRate = Self.bitRates[min(version, 1)][bits >> 4]
        isPadded = bits & 2 != 0
        hasChecksum = bytes[start + 1] & 1 == 0
    }

    var rate: Int { Self.rates[rateIndex] >> version }
    var place: Int { version * 3 + rateIndex }
    var granules: Int { version == 0 ? 2 : 1 }
    var whole: Int { (version == 0 ? 144_000 : 72_000) * bitRate / rate + (isPadded ? 1 : 0) }
    var sideLength: Int { version == 0 ? channels == 1 ? 17 : 32 : channels == 1 ? 9 : 17 }

    func continues(_ other: MP3Header) -> Bool {
        version == other.version && rateIndex == other.rateIndex && (bitRate == 0) == (other.bitRate == 0)
    }
}

struct MP3Granule {
    var length = 0
    var pairs = 0
    var gain = 0
    var code = 0
    var kind = 0
    var isMixed = false
    var books = [0, 0, 0]
    var softer = [0, 0, 0]
    var ends = [0, 0]
    var isRaised = false
    var step = 2
    var quads = 0

    init(_ bits: inout SoundBits, _ header: MP3Header, _ offsets: [Int]) {
        length = bits.read(12)
        pairs = min(bits.read(9), 288)
        gain = bits.read(8)
        code = bits.read(header.version == 0 ? 4 : 9)
        if bits.flag() {
            kind = bits.read(2)
            isMixed = bits.flag()
            books = [bits.read(5), bits.read(5), 0]
            softer = [bits.read(3), bits.read(3), bits.read(3)]
            let small = kind == 2 ? 36 : header.version == 0 ? 36 : 54
            ends = [header.place == 8 ? small * 2 : small, 576]
        } else {
            books = [bits.read(5), bits.read(5), bits.read(5)]
            let first = bits.read(4) + 1, second = first + bits.read(3) + 1
            ends = [offsets[min(first, 22)], offsets[min(second, 22)]]
        }
        if header.version == 0 { isRaised = bits.flag() }
        step = bits.flag() ? 4 : 2
        quads = bits.read(1)
    }

    var isShort: Bool { kind == 2 }
    var shape: Int { !isShort ? 0 : isMixed ? 2 : 1 }
}

struct MP3Decoder {
    private static let longestReach = 511
    private static let anyPosition = 64
    private static let powers = (0..<8207).map { Float(pow(Double($0), 4 / 3)) }
    private static let gains = (0..<446).map { Float(pow(2, Double($0 - 400) / 4)) }
    private static let extraBits = [1, 2, 3, 4, 6, 8, 10, 13, 4, 5, 6, 7, 8, 9, 11, 13]
    private static let bookPlaces = [-1, 0, 1, 2, -1, 3, 4, 5, 6, 7, 8, 9, 10, 11, -1, 12]
    private static let turns: (near: SIMD8<Float>, far: SIMD8<Float>) = {
        var turns = (near: SIMD8<Float>.zero, far: SIMD8<Float>.zero)
        for (step, value) in [-0.6, -0.535, -0.33, -0.185, -0.095, -0.041, -0.0142, -0.0037].enumerated() {
            let length = (1 + value * value).squareRoot()
            (turns.near[step], turns.far[step]) = (Float(1 / length), Float(value / length))
        }
        return turns
    }()

    private static let balance = Float(0.5).squareRoot()

    private struct Channel {
        var synthesis = MP3Synthesis()
        var factors = [Int](repeating: 0, count: 39)
        var limits = [Int](repeating: 0, count: 39)
        var spectrum = [Float](repeating: 0, count: 576)
        var used = 0
        private var lines = [MP3Synthesis.Lines](repeating: .zero, count: 36)
        private var sound = [Float](repeating: 0, count: 576)

        mutating func read(_ granule: MP3Granule, _ end: Int, _ bits: inout SoundBits) {
            let powers = MP3Decoder.powers
            var line = 0
            for region in 0..<3 {
                let stop = min(region < 2 ? granule.ends[region] : 576, granule.pairs * 2), name = granule.books[region]
                let place = name < 16 ? MP3Decoder.bookPlaces[name] : name < 24 ? 13 : 14, extra = name < 16 ? 0 : MP3Decoder.extraBits[name - 16]
                guard place >= 0 else {
                    while line < stop {
                        spectrum[line] = 0
                        line += 1
                    }
                    continue
                }
                let book = MP3Codebook.pairs[place]
                while line < stop, bits.left > end {
                    let window = bits.window, entry = book.entry(window), length = Int(entry & 31)
                    var first = Int(entry >> 9), second = Int(entry >> 5 & 15), signs = window &<< UInt64(length)
                    if extra > 0, first == 15 || second == 15 {
                        bits.skip(length)
                        if first == 15 { first += bits.read(extra) }
                        let isFirstNegative = first != 0 && bits.flag()
                        if second == 15 { second += bits.read(extra) }
                        let isSecondNegative = second != 0 && bits.flag()
                        (spectrum[line], spectrum[line + 1]) = (isFirstNegative ? -powers[first] : powers[first], isSecondNegative ? -powers[second] : powers[second])
                    } else {
                        let isFirst: UInt64 = first == 0 ? 0 : 1, isSecond: UInt64 = second == 0 ? 0 : 1
                        spectrum[line] = Self.signed(powers[first], signs &>> 63 & isFirst)
                        signs = signs &<< isFirst
                        spectrum[line + 1] = Self.signed(powers[second], signs &>> 63 & isSecond)
                        bits.skip(length &+ Int(isFirst &+ isSecond))
                    }
                    line += 2
                }
            }
            while line <= 572, bits.left > end {
                let symbol = granule.quads == 1 ? 15 - bits.read(4) : MP3Codebook.quads.read(&bits)
                for place in 0..<4 { spectrum[line + place] = symbol >> (3 - place) & 1 == 0 ? 0 : bits.flag() ? -1 : 1 }
                guard bits.left >= end else { break }
                line += 4
            }
            used = line
            for line in line..<576 { spectrum[line] = 0 }
        }

        @inline(__always)
        private static func signed(_ value: Float, _ sign: UInt64) -> Float { Float(bitPattern: value.bitPattern | UInt32(truncatingIfNeeded: sign) &<< 31) }

        mutating func scale(_ layout: [MP3Bands.Band], _ granule: MP3Granule, isRaised: Bool) {
            for band in layout where band.start < used {
                var gain = granule.gain - 210 - granule.step * factors[band.factor]
                if band.window >= 0 { gain -= 8 * granule.softer[band.window] } else if isRaised { gain -= granule.step * MP3Factors.raised[band.factor] }
                let scale = MP3Decoder.gains[gain + 400], end = band.start + band.width
                var line = band.start
                while line + 8 <= end {
                    spectrum[eight: line] *= scale
                    line += 8
                }
                while line < end {
                    spectrum[line] *= scale
                    line += 1
                }
            }
        }

        mutating func render(_ layout: [MP3Bands.Band], _ granule: MP3Granule, into output: inout [Float]) {
            if granule.isShort {
                for index in lines.indices { lines[index] = .zero }
                for band in layout where band.start < used {
                    for line in 0..<band.width {
                        let place = band.window < 0 ? band.start + line : band.position + 3 * line
                        let row: Int = place % 18 * 2 + place / 288, lane: Int = place / 18 % 16
                        lines[row][lane] = spectrum[band.start + line]
                    }
                }
                if granule.isMixed {
                    for step in 0..<8 {
                        let upper: Int = 34 - 2 * step, lower: Int = 2 * step
                        let low: Float = lines[upper][0], high: Float = lines[lower][1], near: Float = MP3Decoder.turns.near[step], far: Float = MP3Decoder.turns.far[step]
                        lines[upper][0] = low * near - high * far
                        lines[lower][1] = high * near + low * far
                    }
                }
            } else {
                let turns = MP3Decoder.turns
                for border in 1...min(31, used / 18 + 1) {
                    let low = spectrum[eight: 18 * border - 8], high = spectrum[eight: 18 * border]
                    let mirrored = SIMD8(low[7], low[6], low[5], low[4], low[3], low[2], low[1], low[0])
                    let near: SIMD8<Float> = mirrored * turns.near - high * turns.far
                    spectrum[eight: 18 * border - 8] = SIMD8(near[7], near[6], near[5], near[4], near[3], near[2], near[1], near[0])
                    spectrum[eight: 18 * border] = high * turns.near + mirrored * turns.far
                }
                for line in 0..<18 {
                    for half in 0..<2 {
                        let first = 288 * half + line
                        precondition(first + 270 < spectrum.count)
                        lines[2 * line + half] = MP3Synthesis.Lines(
                            spectrum[first], spectrum[first &+ 18], spectrum[first &+ 36], spectrum[first &+ 54],
                            spectrum[first &+ 72], spectrum[first &+ 90], spectrum[first &+ 108], spectrum[first &+ 126],
                            spectrum[first &+ 144], spectrum[first &+ 162], spectrum[first &+ 180], spectrum[first &+ 198],
                            spectrum[first &+ 216], spectrum[first &+ 234], spectrum[first &+ 252], spectrum[first &+ 270]
                        )
                    }
                }
            }
            synthesis.render(lines, kind: granule.kind, isMixed: granule.isMixed, into: &sound)
            output += sound
        }
    }

    let header: MP3Header
    private let offsets: [Int]
    private let layouts: [[MP3Bands.Band]]
    private var channels: [Channel]
    private var store: [UInt8] = []
    private var next = 0

    init(_ header: MP3Header, channels count: Int) {
        self.header = header
        offsets = MP3Bands.offsets(header.place)
        layouts = [(false, false), (true, false), (true, true)].map { MP3Bands.layout(header.place, isShort: $0.0, isMixed: $0.1) }
        channels = [Channel](repeating: Channel(), count: count)
    }

    mutating func decode(_ bytes: [UInt8], _ packet: Range<Int>, into output: inout [[Float]]) {
        guard let frame = MP3Header(bytes, at: packet.lowerBound) else { return }
        if packet.lowerBound != next { store = [] }
        next = packet.upperBound
        let start = packet.lowerBound + (frame.hasChecksum ? 6 : 4), body = min(start + frame.sideLength, packet.upperBound), sides = 0..<min(frame.channels, channels.count)
        var bits = SoundBits(bytes, min(start, body)..<body)
        let reach = bits.read(header.version == 0 ? 9 : 8)
        bits.skip(header.version == 0 ? (frame.channels == 1 ? 5 : 3) : frame.channels)
        let kept = sides.map { _ in header.version == 0 ? bits.read(4) : 0 }
        let granules = (0..<header.granules).map { _ in sides.map { _ in MP3Granule(&bits, header, offsets) } }
        let isWhole = bits.left >= 0
        var place = (store.count - reach) * 8, isLost = sides.map { _ in false }
        store += bytes[body..<packet.upperBound]
        for (number, granule) in granules.enumerated() {
            for index in sides {
                if !isWhole || isLost[index] && kept[index] != 0 || !read(index, granule[index], place, frame, number == 1 ? kept[index] : 0) {
                    silence(index)
                    isLost[index] = true
                }
                place += granule[index].length
            }
            if frame.channels == 2, isWhole { join(granule[0], granule[1], frame.stereo) }
            if frame.channels < channels.count { (channels[1].spectrum, channels[1].used) = (channels[0].spectrum, channels[0].used) }
            for index in channels.indices {
                let own = granule[min(index, sides.count - 1)]
                channels[index].render(layouts[own.shape], own, into: &output[index])
            }
        }
        store.removeFirst(max(0, store.count - Self.longestReach))
    }

    private mutating func silence(_ index: Int) {
        for line in channels[index].spectrum.indices { channels[index].spectrum[line] = 0 }
        channels[index].used = 0
    }

    private mutating func read(_ index: Int, _ granule: MP3Granule, _ place: Int, _ frame: MP3Header, _ kept: Int) -> Bool {
        guard place >= 0, place + granule.length <= store.count * 8 else { return false }
        var bits = SoundBits(store, (place / 8)..<store.count)
        bits.skip(place % 8)
        let end = bits.left - granule.length, isIntensity = index == 1 && frame.stereo & 1 == 1
        if header.version == 0 {
            readFactors(index, granule, kept, &bits)
        } else {
            readParts(index, granule, isIntensity: isIntensity, &bits)
        }
        channels[index].read(granule, end, &bits)
        channels[index].scale(layouts[granule.shape], granule, isRaised: header.version == 0 ? granule.isRaised : granule.code >= 500 && !isIntensity)
        return true
    }

    private mutating func readFactors(_ index: Int, _ granule: MP3Granule, _ kept: Int, _ bits: inout SoundBits) {
        let (first, second) = MP3Factors.lengths[granule.code]
        if granule.isShort {
            let border = granule.isMixed ? 17 : 18
            for band in 0..<(border + 18) { channels[index].factors[band] = bits.read(band < border ? first : second) }
            for band in (border + 18)..<39 { channels[index].factors[band] = 0 }
        } else {
            for (part, bands) in [0..<6, 6..<11, 11..<16, 16..<21].enumerated() where kept >> (3 - part) & 1 == 0 {
                for band in bands { channels[index].factors[band] = bits.read(part < 2 ? first : second) }
            }
            channels[index].factors[21] = 0
        }
        for band in channels[index].limits.indices { channels[index].limits[band] = 7 }
    }

    private mutating func readParts(_ index: Int, _ granule: MP3Granule, isIntensity: Bool, _ bits: inout SoundBits) {
        var band = 0
        for part in MP3Factors.parts(granule.code, isIntensity: isIntensity, shape: granule.shape) {
            for _ in 0..<part.count {
                channels[index].factors[band] = bits.read(part.length)
                channels[index].limits[band] = part.length > 0 ? 1 << part.length - 1 : Self.anyPosition
                band += 1
            }
        }
        for band in band..<39 { (channels[index].factors[band], channels[index].limits[band]) = (0, Self.anyPosition) }
    }

    private mutating func join(_ first: MP3Granule, _ second: MP3Granule, _ mode: Int) {
        guard mode > 0 else { return }
        let layout = layouts[second.shape], back = second.isShort ? 3 : 1, used = max(channels[0].used, channels[1].used)
        var isBusy = [Bool](repeating: mode & 1 == 0, count: 3)
        for (number, band) in layout.enumerated().reversed() where band.start < used {
            let lines = band.start..<(band.start + band.width), window = max(band.window, 0)
            if band.window < 0, isBusy.contains(true) { isBusy[0] = true }
            if !isBusy[window] {
                isBusy[window] = lines.contains { channels[1].spectrum[$0] != 0 }
            }
            var position = channels[1].factors[band.factor], isLegal = position < channels[1].limits[band.factor]
            if number >= layout.count - back {
                let last = layout[number - back], isEmpty = !(last.start..<(last.start + last.width)).contains { channels[1].spectrum[$0] != 0 }
                position = isEmpty ? channels[1].factors[last.factor] : header.version == 0 ? 3 : 0
                isLegal = !isEmpty || position < channels[1].limits[last.factor]
            }
            if !isBusy[window], isLegal {
                let (left, right) = weights(position, isWide: second.code & 1 == 1)
                for line in lines { (channels[0].spectrum[line], channels[1].spectrum[line]) = (channels[0].spectrum[line] * left, channels[0].spectrum[line] * right) }
            } else if mode & 2 != 0 {
                for line in lines {
                    let middle = channels[0].spectrum[line] * Self.balance, side = channels[1].spectrum[line] * Self.balance
                    (channels[0].spectrum[line], channels[1].spectrum[line]) = (middle + side, middle - side)
                }
            }
        }
        (channels[0].used, channels[1].used) = (used, used)
    }

    private func weights(_ position: Int, isWide: Bool) -> (Float, Float) {
        if header.version == 0 {
            let angle = Double(position) * Double.pi / 12
            return (Float(sin(angle) / (sin(angle) + cos(angle))), Float(cos(angle) / (sin(angle) + cos(angle))))
        }
        let weight = Float(pow(2, -Double((position + 1) / 2) / (isWide ? 2 : 4)))
        return position.isMultiple(of: 2) ? (1, weight) : (weight, 1)
    }
}
