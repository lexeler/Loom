import Foundation

struct SBRFrame {
    static let slots = 16

    var frameClass = 0
    var amplitudeResolution = 0
    var borders: [Int] = []
    var noiseBorders: [Int] = []
    var resolutions: [Int] = []
    var transient = -1
    var envelopeDirections: [Bool] = []
    var noiseDirections: [Bool] = []
    var inverseModes: [Int] = []
    var envelopes: [[Int]] = []
    var noises: [[Int]] = []
    var harmonics: [Bool] = []
    var envelopeEnergies: [[Float]] = []
    var noiseEnergies: [[Float]] = []

    var envelopeCount: Int { resolutions.count }
    var noiseCount: Int { noiseBorders.count - 1 }

    mutating func readGrid(_ bits: inout SoundBits, amplitudeResolution header: Int) throws {
        frameClass = bits.read(2)
        var count = 1, borders: [Int] = [], pointer = 0
        func relatives(_ number: Int) -> [Int] { (0..<number).map { _ in bits.read(2) * 2 + 2 } }
        switch frameClass {
        case 0:
            let raw = bits.read(2)
            guard raw < 3 else { throw LoomAudioPayloadError.badFormat }
            count = 1 << raw
            borders = (0...count).map { $0 * Self.slots / count }
            resolutions = [Int](repeating: bits.read(1), count: count)
        case 1:
            let trail = bits.read(2) + Self.slots, number = bits.read(2)
            let steps = relatives(number)
            count = number + 1
            borders = [Int](repeating: 0, count: count + 1)
            borders[count] = trail
            for index in 0..<number { borders[count - 1 - index] = borders[count - index] - steps[index] }
        case 2:
            let lead = bits.read(2), number = bits.read(2)
            let steps = relatives(number)
            count = number + 1
            borders = [Int](repeating: Self.slots, count: count + 1)
            borders[0] = lead
            for index in 0..<number { borders[index + 1] = borders[index] + steps[index] }
        default:
            let lead = bits.read(2), trail = bits.read(2) + Self.slots
            let before = bits.read(2), after = bits.read(2)
            let leading = relatives(before), trailing = relatives(after)
            count = before + after + 1
            guard count <= 5 else { throw LoomAudioPayloadError.badFormat }
            borders = [Int](repeating: 0, count: count + 1)
            borders[0] = lead
            for index in 0..<before { borders[index + 1] = borders[index] + leading[index] }
            borders[count] = trail
            for index in 0..<after { borders[count - 1 - index] = borders[count - index] - trailing[index] }
        }
        if frameClass != 0 {
            pointer = bits.read(count < 2 ? 1 : (count < 4 ? 2 : 3))
            resolutions = (0..<count).map { _ in bits.read(1) }
            if frameClass == 1 { resolutions.reverse() }
        }
        guard bits.left >= 0 else { throw LoomAudioPayloadError.truncated }
        for index in 0..<count where borders[index] >= borders[index + 1] || borders[index] < 0 { throw LoomAudioPayloadError.badFormat }
        self.borders = borders
        amplitudeResolution = frameClass == 0 && count == 1 ? 0 : header
        var middle = count / 2
        switch frameClass {
        case 2:
            transient = pointer > 0 ? pointer - 1 : -1
            middle = pointer == 0 ? 1 : (pointer == 1 ? count - 1 : pointer - 1)
        case 1, 3:
            transient = pointer > 0 ? count + 1 - pointer : -1
            middle = pointer > 1 ? count + 1 - pointer : count - 1
        default:
            transient = -1
        }
        if count > 1 {
            guard middle >= 0, middle < count else { throw LoomAudioPayloadError.badFormat }
            noiseBorders = [borders[0], borders[middle], borders[count]]
        } else {
            noiseBorders = [borders[0], borders[count]]
        }
    }

    mutating func readDirections(_ bits: inout SoundBits) {
        envelopeDirections = (0..<envelopeCount).map { _ in bits.flag() }
        noiseDirections = (0..<noiseCount).map { _ in bits.flag() }
    }

    mutating func readInverseModes(_ bits: inout SoundBits, count: Int) {
        inverseModes = (0..<count).map { _ in bits.read(2) }
    }

    mutating func readHarmonics(_ bits: inout SoundBits, count: Int) {
        harmonics = [Bool](repeating: false, count: count)
        guard bits.flag() else { return }
        harmonics = (0..<count).map { _ in bits.flag() }
    }

    static func decode(_ tree: [Int8], _ bits: inout SoundBits) -> Int {
        var node = 0
        for _ in 0..<64 {
            let index = node * 2 + bits.read(1)
            guard tree.indices.contains(index) else { return 0 }
            let next = Int(tree[index])
            if next < 0 { return next + 64 }
            node = next
        }
        return 0
    }

    static func remap(_ previous: [Int], from: Int, to: Int, bands: SBRBands) -> [Int] {
        let count = (to == 1 ? bands.high : bands.low).count - 1
        let before = (from == 1 ? bands.high : bands.low).count - 1
        guard previous.count == before else { return [Int](repeating: 0, count: count) }
        if from == to { return previous }
        if to == 0 {
            return (0..<count).map { band in previous[bands.high.firstIndex(of: bands.low[band]) ?? 0] }
        }
        return (0..<count).map { band in previous[bands.low.lastIndex { $0 <= bands.high[band] } ?? 0] }
    }

    mutating func readEnvelopes(_ bits: inout SoundBits, bands: SBRBands, isBalance: Bool, previous: (values: [Int], resolution: Int)) throws {
        let isFine = amplitudeResolution == 0
        let startWidth = isBalance ? (isFine ? 6 : 5) : (isFine ? 7 : 6)
        let shift = isBalance ? 1 : 0
        let timeTree: [Int8], frequencyTree: [Int8]
        switch (isBalance, isFine) {
        case (false, true): (timeTree, frequencyTree) = (HEAACTables.envLevel15Time, HEAACTables.envLevel15Frequency)
        case (false, false): (timeTree, frequencyTree) = (HEAACTables.envLevel30Time, HEAACTables.envLevel30Frequency)
        case (true, true): (timeTree, frequencyTree) = (HEAACTables.envBalance15Time, HEAACTables.envBalance15Frequency)
        case (true, false): (timeTree, frequencyTree) = (HEAACTables.envBalance30Time, HEAACTables.envBalance30Frequency)
        }
        var last = previous
        envelopes = []
        for index in 0..<envelopeCount {
            let resolution = resolutions[index]
            let count = (resolution == 1 ? bands.high : bands.low).count - 1
            var values = [Int](repeating: 0, count: count)
            if envelopeDirections[index] {
                let reference = Self.remap(last.values, from: last.resolution, to: resolution, bands: bands)
                for band in 0..<count { values[band] = reference[band] + (Self.decode(timeTree, &bits) << shift) }
            } else {
                values[0] = bits.read(startWidth) << shift
                for band in 1..<count { values[band] = values[band - 1] + (Self.decode(frequencyTree, &bits) << shift) }
            }
            guard bits.left >= 0 else { throw LoomAudioPayloadError.truncated }
            envelopes.append(values)
            last = (values, resolution)
        }
    }

    mutating func readNoises(_ bits: inout SoundBits, bands: SBRBands, isBalance: Bool, previous: [Int]) throws {
        let count = bands.noise.count - 1
        let shift = isBalance ? 1 : 0
        let timeTree = isBalance ? HEAACTables.noiseBalanceTime : HEAACTables.noiseLevelTime
        let frequencyTree = isBalance ? HEAACTables.envBalance30Frequency : HEAACTables.envLevel30Frequency
        var last = previous.count == count ? previous : [Int](repeating: 0, count: count)
        noises = []
        for index in 0..<noiseCount {
            var values = [Int](repeating: 0, count: count)
            if noiseDirections[index] {
                for band in 0..<count { values[band] = last[band] + (Self.decode(timeTree, &bits) << shift) }
            } else {
                values[0] = bits.read(5) << shift
                for band in 1..<count { values[band] = values[band - 1] + (Self.decode(frequencyTree, &bits) << shift) }
            }
            guard bits.left >= 0 else { throw LoomAudioPayloadError.truncated }
            noises.append(values)
            last = values
        }
    }
}
