import Foundation

struct SBRHeader: Equatable {
    var amplitudeResolution = 0
    var startFrequency = 0
    var stopFrequency = 0
    var crossover = 0
    var frequencyScale = 2
    var alterScale = 1
    var noiseBands = 2
    var limiterBands = 2
    var limiterGains = 2
    var interpolatesFrequency = true
    var smoothingMode = 1

    init() {}

    init(_ bits: inout SoundBits) {
        amplitudeResolution = bits.read(1)
        startFrequency = bits.read(4)
        stopFrequency = bits.read(4)
        crossover = bits.read(3)
        bits.skip(2)
        let hasScale = bits.flag(), hasLimiter = bits.flag()
        if hasScale {
            frequencyScale = bits.read(2)
            alterScale = bits.read(1)
            noiseBands = bits.read(2)
        }
        if hasLimiter {
            limiterBands = bits.read(2)
            limiterGains = bits.read(2)
            interpolatesFrequency = bits.flag()
            smoothingMode = bits.read(1)
        }
    }

    func hasSameBands(as other: SBRHeader) -> Bool {
        let first = [startFrequency, stopFrequency, crossover]
        let second = [frequencyScale, alterScale, noiseBands]
        return first == [other.startFrequency, other.stopFrequency, other.crossover] && second == [other.frequencyScale, other.alterScale, other.noiseBands]
    }
}

struct SBRBands {
    struct Patch {
        let source: Int
        let count: Int
    }

    private static let offsets: [[Int]] = [
        [-8, -7, -6, -5, -4, -3, -2, -1, 0, 1, 2, 3, 4, 5, 6, 7],
        [-5, -4, -3, -2, -1, 0, 1, 2, 3, 4, 5, 6, 7, 9, 11, 13],
        [-5, -3, -2, -1, 0, 1, 2, 3, 4, 5, 6, 7, 9, 11, 13, 16],
        [-6, -4, -2, -1, 0, 1, 2, 3, 4, 5, 6, 7, 9, 11, 13, 16],
        [-4, -2, -1, 0, 1, 2, 3, 4, 5, 6, 7, 9, 11, 13, 16, 20],
        [-2, -1, 0, 1, 2, 3, 4, 5, 6, 7, 9, 11, 13, 16, 20, 24],
    ]

    let start: Int
    let stop: Int
    let crossover: Int
    let count: Int
    let high: [Int]
    let low: [Int]
    let noise: [Int]
    let limiter: [Int]
    let patches: [Patch]
    let highIndex: [Int]
    let lowIndex: [Int]
    let noiseIndex: [Int]

    static func startMinimum(_ rate: Int) -> Int {
        let hertz: Double = rate < 32000 ? 3000 : (rate < 64000 ? 4000 : 5000)
        return round(hertz * 128 / Double(rate))
    }

    static func stopMinimum(_ rate: Int) -> Int {
        let hertz: Double = rate < 32000 ? 6000 : (rate < 64000 ? 8000 : 10000)
        return round(hertz * 128 / Double(rate))
    }

    static func stopTable(_ rate: Int) -> [Int] {
        let minimum = Double(stopMinimum(rate))
        let ratio = 64 / minimum
        func place(_ index: Int) -> Int { round(minimum * pow(ratio, Double(index) / 13)) }
        let steps = (0..<13).map { place($0 + 1) - place($0) }.sorted()
        var table = [Int(minimum)]
        for step in steps { table.append(table[table.count - 1] + step) }
        return table
    }

    private static func round(_ value: Double) -> Int { Int((value + 0.5).rounded(.down)) }

    private static func logarithmic(_ from: Int, _ to: Int, _ bands: Int) -> [Int] {
        let ratio = Double(to) / Double(from)
        func place(_ index: Int) -> Int { round(Double(from) * pow(ratio, Double(index) / Double(bands))) }
        return (0..<bands).map { place($0 + 1) - place($0) }.sorted()
    }

    private static func master(_ header: SBRHeader, _ k0: Int, _ k2: Int) throws -> [Int] {
        var steps: [Int] = []
        if header.frequencyScale == 0 {
            let step = header.alterScale == 0 ? 1 : 2
            let bands = (k2 - k0) / (step * 2) * 2
            guard bands > 0 else { throw LoomAudioPayloadError.badFormat }
            steps = [Int](repeating: step, count: bands)
            var difference = k2 - k0 - bands * step
            var index = difference < 0 ? 0 : bands - 1
            let direction = difference < 0 ? 1 : -1
            while difference != 0 {
                guard steps.indices.contains(index) else { throw LoomAudioPayloadError.badFormat }
                steps[index] -= direction
                index += direction
                difference += direction
            }
        } else {
            let perOctave = [12, 10, 8][header.frequencyScale - 1]
            let warp: Double = header.alterScale == 0 ? 1 : 1.3
            let isSplit = Double(k2) / Double(k0) > 2.2449
            let k1 = isSplit ? k0 * 2 : k2
            let first = 2 * round(Double(perOctave) * log2(Double(k1) / Double(k0)) / 2)
            guard first > 0 else { throw LoomAudioPayloadError.badFormat }
            steps = logarithmic(k0, k1, first)
            if isSplit {
                let second = 2 * round(Double(perOctave) * log2(Double(k2) / Double(k1)) / (2 * warp))
                guard second > 0 else { throw LoomAudioPayloadError.badFormat }
                var more = logarithmic(k1, k2, second)
                if more[0] < steps[steps.count - 1] {
                    let change = steps[steps.count - 1] - more[0]
                    more[0] = steps[steps.count - 1]
                    more[more.count - 1] -= change
                    more.sort()
                }
                steps += more
            }
        }
        var table = [k0]
        for step in steps {
            guard step > 0 else { throw LoomAudioPayloadError.badFormat }
            table.append(table[table.count - 1] + step)
        }
        return table
    }

    init(_ header: SBRHeader, rate: Int) throws {
        let offsetClass = [16000, 22050, 24000, 32000, 64000].firstIndex { rate <= $0 } ?? 5
        let k0 = Self.startMinimum(rate) + Self.offsets[offsetClass][header.startFrequency]
        let k2: Int
        switch header.stopFrequency {
        case 14: k2 = min(64, k0 * 2)
        case 15: k2 = min(64, k0 * 3)
        default: k2 = min(64, Self.stopTable(rate)[header.stopFrequency])
        }
        guard k0 > 0, k2 > k0, k2 - k0 <= 48 else { throw LoomAudioPayloadError.badFormat }
        let master = try Self.master(header, k0, k2)
        guard master.count <= 49, header.crossover < master.count - 1 else { throw LoomAudioPayloadError.badFormat }
        let high = Array(master[header.crossover...])
        let highCount = high.count - 1, lowCount = highCount / 2 + highCount % 2
        let crossover = high[0], count = high[highCount] - crossover
        guard crossover <= 32, count > 0, crossover + count <= 64 else { throw LoomAudioPayloadError.badFormat }
        var low = [crossover]
        for index in 1...lowCount { low.append(high[index * 2 - highCount % 2]) }
        let noiseCount = max(1, Self.round(Double(header.noiseBands) * log2(Double(high[highCount]) / Double(crossover))))
        guard noiseCount <= 5 else { throw LoomAudioPayloadError.badFormat }
        var noise = [low[0]], position = 0
        for band in 1...noiseCount {
            position += (lowCount - position) / (noiseCount + 1 - band)
            noise.append(low[position])
        }
        (start, stop, self.crossover, self.count, self.high, self.low, self.noise) = (k0, k2, crossover, count, high, low, noise)
        patches = try Self.patches(master, rate: rate, k0: k0, crossover: crossover, count: count)
        limiter = Self.limiter(header.limiterBands, low, patches, crossover)
        func index(_ table: [Int]) -> [Int] {
            (0..<count).map { subband in table.lastIndex { $0 <= crossover + subband } ?? 0 }
        }
        highIndex = index(high)
        lowIndex = index(low)
        noiseIndex = index(noise)
    }

    private static func patches(_ master: [Int], rate: Int, k0: Int, crossover: Int, count: Int) throws -> [Patch] {
        let goal = round(2_048_000 / Double(rate))
        let masterCount = master.count - 1
        var position = masterCount
        if goal < crossover + count {
            position = 0
            while master[position] < goal { position += 1 }
        }
        var msb = k0, usb = crossover, patches: [Patch] = [], subband = 0, rounds = 0
        repeat {
            var index = position + 1, odd = 0
            repeat {
                index -= 1
                subband = master[index]
                odd = (subband - 2 + k0) & 1
            } while subband > k0 - 1 + msb - odd && index > 0
            let width = max(subband - usb, 0)
            if width > 0 {
                guard k0 - odd - width >= 0 else { throw LoomAudioPayloadError.badFormat }
                patches.append(Patch(source: k0 - odd - width, count: width))
                usb = subband
                msb = subband
            } else {
                msb = crossover
            }
            if master[position] - subband < 3 { position = masterCount }
            rounds += 1
        } while subband != crossover + count && rounds < 16
        guard subband == crossover + count, !patches.isEmpty else { throw LoomAudioPayloadError.badFormat }
        if patches.count > 1, patches[patches.count - 1].count < 3 { patches.removeLast() }
        guard patches.count <= 5 else { throw LoomAudioPayloadError.badFormat }
        return patches
    }

    private static func limiter(_ mode: Int, _ low: [Int], _ patches: [Patch], _ crossover: Int) -> [Int] {
        guard mode > 0 else { return [low[0], low[low.count - 1]] }
        let perOctave = [1.2, 2, 3][mode - 1]
        var borders = [crossover]
        for patch in patches { borders.append(borders[borders.count - 1] + patch.count) }
        var table = (low + borders[1..<(borders.count - 1)]).sorted()
        var index = 1
        while index < table.count {
            let octaves = log2(Double(table[index]) / Double(table[index - 1]))
            if octaves * perOctave >= 0.49 {
                index += 1
            } else if table[index] == table[index - 1] {
                table.remove(at: index)
            } else if borders.contains(table[index]) {
                if borders.contains(table[index - 1]) { index += 1 } else { table.remove(at: index - 1) }
            } else {
                table.remove(at: index)
            }
        }
        return table
    }
}
