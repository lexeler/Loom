struct ALACDecoder {
    let channels: Int
    let rate: Int
    private let frameLength: Int
    private let depth: Int
    private let historyMultiplier: Int
    private let initialHistory: Int
    private let riceLimit: Int
    private var planes: [[Int32]]
    private var residuals: [Int32]
    private var lowBits: [Int32]
    private var sound: [Float]

    init(_ bytes: [UInt8], _ cookie: Range<Int>) throws {
        var bits = SoundBits(bytes, cookie)
        guard cookie.count >= 24 else { throw LoomAudioPayloadError.badFormat }
        frameLength = bits.read(32)
        let version = bits.read(8)
        depth = bits.read(8)
        historyMultiplier = bits.read(8)
        initialHistory = bits.read(8)
        riceLimit = bits.read(8)
        channels = bits.read(8)
        bits.skip(80)
        rate = bits.read(32)
        guard version == 0, (1...16384).contains(frameLength), [16, 20, 24, 32].contains(depth), (1...2).contains(channels),
              riceLimit <= 16 else {
            throw LoomAudioPayloadError.badFormat
        }
        planes = [[Int32]](repeating: [Int32](repeating: 0, count: frameLength), count: channels)
        residuals = [Int32](repeating: 0, count: frameLength)
        lowBits = [Int32](repeating: 0, count: frameLength * channels)
        sound = [Float](repeating: 0, count: frameLength)
    }

    mutating func decode(_ bytes: [UInt8], _ packet: Range<Int>, into output: inout [[Float]]) throws {
        var bits = SoundBits(bytes, packet)
        var channel = 0, frames: Int?
        while true {
            let element = bits.read(3)
            guard bits.left >= 0 else { throw LoomAudioPayloadError.truncated }
            switch element {
            case 0, 1:
                let count = element + 1
                guard channel + count <= channels else { throw LoomAudioPayloadError.badFormat }
                let decoded = try readElement(&bits, channel, count)
                guard frames ?? decoded == decoded else { throw LoomAudioPayloadError.badFormat }
                frames = decoded
                channel += count
            case 4:
                bits.skip(4)
                let isAligned = bits.flag()
                var count = bits.read(8)
                if count == 255 { count += bits.read(8) }
                if isAligned { bits.align() }
                bits.skip(count * 8)
            case 6:
                var count = bits.read(4)
                if count == 15 { count += bits.read(8) - 1 }
                bits.skip(count * 8)
            case 7:
                guard channel == channels, let frames else { throw LoomAudioPayloadError.badFormat }
                let spare = Int32(32 - depth)
                for index in output.indices {
                    sound.fill(from: planes[index], frames, shiftedBy: spare)
                    output[index] += sound[..<frames]
                }
                return
            default:
                throw LoomAudioPayloadError.badFormat
            }
        }
    }

    private mutating func readElement(_ bits: inout SoundBits, _ channel: Int, _ count: Int) throws -> Int {
        bits.skip(4)
        guard bits.read(12) == 0 else { throw LoomAudioPayloadError.badFormat }
        let isPartial = bits.flag(), shift = bits.read(2) * 8, isRaw = bits.flag()
        let frames = isPartial ? bits.read(32) : frameLength
        let width = depth - (isRaw ? 0 : shift) + (isRaw ? 0 : count - 1)
        guard (1...frameLength).contains(frames), shift < 24, (1...32).contains(width) else { throw LoomAudioPayloadError.badFormat }
        if isRaw {
            guard bits.left >= frames * count * width else { throw LoomAudioPayloadError.truncated }
            for frame in 0..<frames {
                for index in channel..<(channel + count) { planes[index][frame] = Int32(truncatingIfNeeded: bits.readSigned(width)) }
            }
            return frames
        }
        let mixShift = bits.read(8), mixWeight = Int32(bits.readSigned(8))
        guard mixShift < 32 else { throw LoomAudioPayloadError.badFormat }
        let predictors = (0..<count).map { _ in ALACPredictor(&bits) }
        if shift > 0 {
            guard bits.left >= frames * count * shift else { throw LoomAudioPayloadError.truncated }
            for index in 0..<(frames * count) { lowBits[index] = Int32(bits.read(shift)) }
        }
        for (index, predictor) in predictors.enumerated() {
            try readResiduals(&bits, frames, width, historyMultiplier * predictor.historyScale / 4)
            predictor.restore(&residuals, into: &planes[channel + index], frames, width)
        }
        if count == 2, mixWeight != 0 { unmix(channel, frames, Int32(mixShift), mixWeight) }
        if shift > 0 {
            for index in 0..<count {
                var plane: [Int32] = []
                swap(&plane, &planes[channel + index])
                for frame in 0..<frames { plane[frame] = plane[frame] &<< Int32(shift) | lowBits[frame * count + index] }
                swap(&plane, &planes[channel + index])
            }
        }
        return frames
    }

    private mutating func unmix(_ channel: Int, _ frames: Int, _ shift: Int32, _ weight: Int32) {
        var first: [Int32] = [], second: [Int32] = []
        swap(&first, &planes[channel])
        swap(&second, &planes[channel + 1])
        let shifts = SIMD8(repeating: shift)
        var frame = 0
        while frame + 8 <= frames {
            let difference = second[eight: frame], left = first[eight: frame] &+ difference &- (weight &* difference) &>> shifts
            first[eight: frame] = left
            second[eight: frame] = left &- difference
            frame += 8
        }
        while frame < frames {
            let difference = second[frame], left = first[frame] &+ difference &- (weight &* difference) >> shift
            first[frame] = left
            second[frame] = left &- difference
            frame += 1
        }
        swap(&first, &planes[channel])
        swap(&second, &planes[channel + 1])
    }

    private mutating func readResiduals(_ bits: inout SoundBits, _ frames: Int, _ width: Int, _ multiplier: Int) throws {
        var history = initialHistory, wasZero = 0, frame = 0
        while frame < frames {
            guard bits.left >= 0 else { throw LoomAudioPayloadError.truncated }
            let order = min(Self.log2(history >> 9 + 3), riceLimit)
            let value = Self.readRice(&bits, order, width)
            let folded = value + wasZero
            residuals[frame] = Int32(truncatingIfNeeded: folded & 1 == 0 ? folded >> 1 : -((folded + 1) >> 1))
            frame += 1
            history = value > 0xffff ? 0xffff : multiplier * folded + history - (multiplier * history) >> 9
            wasZero = 0
            guard history << 2 < 512, frame < frames else { continue }
            wasZero = 1
            let zeroOrder = history.leadingZeroBitCount - 32 - 24 + (history + 16) >> 6
            let run = Self.readRun(&bits, zeroOrder, riceLimit)
            guard run <= frames - frame else { throw LoomAudioPayloadError.badFormat }
            for index in frame..<(frame + run) { residuals[index] = 0 }
            frame += run
            if run >= 0xffff { wasZero = 0 }
            history = 0
        }
        guard bits.left >= 0 else { throw LoomAudioPayloadError.truncated }
    }

    private static func log2(_ value: Int) -> Int { Int.bitWidth - 1 - value.leadingZeroBitCount }

    @inline(__always)
    static func readRice(_ bits: inout SoundBits, _ order: Int, _ width: Int) -> Int {
        let window = bits.window(25), ones = (~window).leadingZeroBitCount
        if ones >= 9 {
            bits.skip(9)
            return bits.read(width)
        }
        guard order > 1 else {
            bits.skip(ones + 1)
            return ones * order
        }
        let tail = Int(truncatingIfNeeded: (window &<< UInt64(truncatingIfNeeded: ones &+ 1)) &>> UInt64(truncatingIfNeeded: 64 &- order)), isShort = tail < 2
        bits.skip(ones &+ order &+ (isShort ? 0 : 1))
        return ones &* (1 &<< order &- 1) &+ (isShort ? 0 : tail &- 1)
    }

    private static func readRun(_ bits: inout SoundBits, _ order: Int, _ limit: Int) -> Int {
        let ones = min(9, (~bits.peek(9) & 0x1ff).leadingZeroBitCount - (Int.bitWidth - 9))
        if ones == 9 {
            bits.skip(9)
            return bits.read(16)
        }
        bits.skip(ones + 1)
        return ones * ((1 << order - 1) & (1 << limit - 1)) + readTail(&bits, order)
    }

    private static func readTail(_ bits: inout SoundBits, _ order: Int) -> Int {
        guard order > 0 else { return 0 }
        let value = bits.peek(order)
        bits.skip(value < 2 ? order - 1 : order)
        return value < 2 ? 0 : value - 1
    }
}

struct ALACPredictor {
    let historyScale: Int
    private let mode: Int
    private let shift: Int32
    private let weights: [Int32]

    init(_ bits: inout SoundBits) {
        mode = bits.read(4)
        shift = Int32(bits.read(4))
        historyScale = bits.read(3)
        let count = bits.read(5)
        weights = (0..<count).map { _ in Int32(bits.readSigned(16)) }
    }

    func restore(_ residuals: inout [Int32], into output: inout [Int32], _ frames: Int, _ width: Int) {
        if mode != 0 { Self.sum(&residuals, frames, width) }
        guard !weights.isEmpty else {
            output.replaceSubrange(0..<frames, with: residuals[..<frames])
            return
        }
        output[0] = residuals[0]
        guard weights.count < 31 else {
            output.replaceSubrange(0..<frames, with: residuals[..<frames])
            return Self.sum(&output, frames, width)
        }
        let spare = Int32(32 - width), count = weights.count, half: Int32 = shift > 0 ? 1 << (shift - 1) : 0
        for frame in 1..<max(1, min(count + 1, frames)) { output[frame] = ((residuals[frame] &+ output[frame - 1]) << spare) >> spare }
        guard count + 1 < frames else { return }
        if count <= 8, width <= 25 { return restoreShort(residuals, into: &output, frames, spare, half) }
        var weights = weights
        for frame in (count + 1)..<frames {
            let base = output[frame - count - 1]
            var sum = half
            for index in 0..<count { sum &+= weights[index] &* (output[frame - 1 - index] &- base) }
            var error = residuals[frame]
            output[frame] = ((error &+ base &+ sum >> shift) << spare) >> spare
            guard error != 0 else { continue }
            let sign: Int32 = error > 0 ? 1 : -1
            for index in stride(from: count - 1, through: 0, by: -1) {
                let difference = base &- output[frame - 1 - index], step = difference.signum() * sign
                weights[index] = Int32(Int16(truncatingIfNeeded: weights[index] &- step))
                error &-= Int32(count - index) &* ((step &* difference) >> shift)
                if error &* sign <= 0 { break }
            }
        }
    }

    private func restoreShort(_ residuals: [Int32], into output: inout [Int32], _ frames: Int, _ spare: Int32, _ half: Int32) {
        typealias Lanes = SIMD8<Int32>
        let count = weights.count, rounding = 1 &<< shift &- 1
        var taps = Lanes.zero, past = Lanes.zero, factors = Lanes.zero, used = Lanes.zero, base = output[0]
        var newest = output[count]
        for index in 0..<count {
            (taps[index], factors[index], used[index]) = (weights[index], Int32(count - index), -1)
            if index > 0 { past[index] = output[count - index] }
        }
        for frame in (count + 1)..<frames {
            past[0] = base
            var spread = past &- base
            let products: Lanes = taps &* spread, pairs: SIMD4<Int32> = products.lowHalf &+ products.highHalf, error: Int32 = residuals[frame]
            let older: Int32 = pairs[0] &+ pairs[1] &+ pairs[2] &+ pairs[3], latest: Int32 = taps[0] &* (newest &- base)
            let change: Int32 = (half &+ older &+ latest) &>> shift
            let value: Int32 = ((error &+ base &+ change) &<< spare) &>> spare
            output[frame] = value
            past[0] = newest
            if error != 0 {
                spread[0] = newest &- base
                let flip: Int32 = error &>> 31, loudness: Int32 = (error ^ flip) &- flip
                let isBelow: Lanes = spread &>> 31, isAbove: Lanes = (Lanes.zero &- spread) &>> 31
                let direction: Lanes = isAbove &- isBelow, step: Lanes = (direction ^ flip) &- flip
                let size: Lanes = (spread ^ isBelow) &- isBelow, rounded: Lanes = size &+ (flip & rounding)
                let share: Lanes = (rounded &>> shift) &* factors
                var spent = Lanes(share[1], share[2], share[3], share[4], share[5], share[6], share[7], 0)
                spent = spent &+ Lanes(spent[1], spent[2], spent[3], spent[4], spent[5], spent[6], spent[7], 0)
                spent = spent &+ Lanes(spent[2], spent[3], spent[4], spent[5], spent[6], spent[7], 0, 0)
                spent = spent &+ Lanes(spent[4], spent[5], spent[6], spent[7], 0, 0, 0, 0)
                let isOpen: Lanes = (spent &- loudness) &>> 31, moved: Lanes = taps &- (step & isOpen & used)
                taps = (moved &<< 16) &>> 16
            }
            base = past[count - 1]
            past = Lanes(0, past[0], past[1], past[2], past[3], past[4], past[5], past[6])
            newest = value
        }
    }

    private static func sum(_ values: inout [Int32], _ frames: Int, _ width: Int) {
        let spare = Int32(32 - width)
        for frame in 1..<max(1, frames) { values[frame] = ((values[frame] &+ values[frame - 1]) << spare) >> spare }
    }
}
