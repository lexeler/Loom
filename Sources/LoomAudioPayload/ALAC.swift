struct ALACDecoder {
    let channels: Int
    let rate: Int
    let frameLength: Int
    private let depth: Int
    private let historyMultiplier: Int
    private let initialHistory: Int
    private let riceLimit: Int
    private var planes: [[Int32]]
    private var residuals: [Int32]
    private var lowBits: [Int32]
    private var samples: [Float]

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
        samples = [Float](repeating: 0, count: frameLength)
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
                    Self.convert(planes[index], frames, spare, into: &samples)
                    output[index] += samples[..<frames]
                }
                return
            default:
                throw LoomAudioPayloadError.badFormat
            }
        }
    }

    private static func convert(_ plane: [Int32], _ frames: Int, _ spare: Int32, into samples: inout [Float]) {
        precondition(frames <= plane.count && frames <= samples.count)
        for frame in 0..<frames { samples[frame] = Float(plane[frame] &<< spare) * 0x1p-31 }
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
            for index in 0..<(frames * count) {
                lowBits[index] = Int32(truncatingIfNeeded: bits.peek(shift))
                bits.skip(shift)
            }
        }
        for (index, predictor) in predictors.enumerated() {
            try readResiduals(&bits, frames, width, historyMultiplier * predictor.historyScale / 4, into: &residuals)
            predictor.restore(&residuals, into: &planes[channel + index], frames, width)
        }
        if count == 2, mixWeight != 0 {
            var right: [Int32] = []
            swap(&right, &planes[channel + 1])
            Self.unmix(&planes[channel], &right, frames, Int32(mixShift), mixWeight)
            swap(&right, &planes[channel + 1])
        }
        if shift > 0 { for index in 0..<count { Self.extend(&planes[channel + index], frames, Int32(shift), lowBits, index, count) } }
        return frames
    }

    private static func unmix(_ left: inout [Int32], _ right: inout [Int32], _ frames: Int, _ shift: Int32, _ weight: Int32) {
        precondition(frames <= left.count && frames <= right.count)
        for frame in 0..<frames {
            let difference = right[frame], sum = left[frame] &+ difference &- (weight &* difference) &>> shift
            left[frame] = sum
            right[frame] = sum &- difference
        }
    }

    private static func extend(_ plane: inout [Int32], _ frames: Int, _ shift: Int32, _ lowBits: [Int32], _ start: Int, _ step: Int) {
        for frame in 0..<frames { plane[frame] = plane[frame] &<< shift | lowBits[start &+ frame &* step] }
    }

    private func readResiduals(_ bits: inout SoundBits, _ frames: Int, _ width: Int, _ multiplier: Int, into residuals: inout [Int32]) throws {
        let limit = riceLimit
        var reader = bits, history = initialHistory, wasZero = 0, frame = 0
        while frame < frames {
            guard reader.left >= 0 else { throw LoomAudioPayloadError.truncated }
            let value = Self.readRice(&reader, min(Self.log2(history &>> 9 &+ 3), limit), width), folded = value &+ wasZero
            residuals[frame] = Int32(truncatingIfNeeded: folded &>> 1 ^ (0 &- (folded & 1)))
            frame &+= 1
            history = value > 0xffff ? 0xffff : multiplier &* folded &+ history &- (multiplier &* history) &>> 9
            wasZero = 0
            guard history < 128, frame < frames else { continue }
            let zeroOrder = history.leadingZeroBitCount - 32 - 24 + (history + 16) >> 6
            let run = Self.readRun(&reader, zeroOrder, limit)
            guard run <= frames - frame else { throw LoomAudioPayloadError.badFormat }
            for index in frame..<(frame + run) { residuals[index] = 0 }
            frame += run
            wasZero = run < 0xffff ? 1 : 0
            history = 0
        }
        guard reader.left >= 0 else { throw LoomAudioPayloadError.truncated }
        bits = reader
    }

    private static func log2(_ value: Int) -> Int { Int.bitWidth - 1 - value.leadingZeroBitCount }

    @inline(__always)
    private static func readRice(_ bits: inout SoundBits, _ order: Int, _ width: Int) -> Int {
        readCode(&bits, order, 1 &<< order &- 1, width)
    }

    @inline(__always)
    private static func readRun(_ bits: inout SoundBits, _ order: Int, _ limit: Int) -> Int {
        readCode(&bits, order, (1 << order - 1) & (1 << limit - 1), 16)
    }

    @inline(__always)
    private static func readCode(_ bits: inout SoundBits, _ order: Int, _ scale: Int, _ width: Int) -> Int {
        let window = bits.window, ones = (~window).leadingZeroBitCount
        guard ones < 9 else {
            bits.skip(9 &+ width)
            return SoundBits.top(window &<< 9, width)
        }
        let tail = SoundBits.top(window &<< UInt64(truncatingIfNeeded: ones &+ 1), order)
        bits.skip(ones &+ (tail < 2 ? max(order, 1) : order &+ 1))
        return ones &* scale &+ max(tail &- 1, 0)
    }
}

private struct ALACPredictor {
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
        var weights = weights
        guard count > 8 || width > 25 else { return follow(residuals, into: &output, frames, spare, half) }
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

    private func follow(_ residuals: [Int32], into output: inout [Int32], _ frames: Int, _ spare: Int32, _ half: Int32) {
        let count = weights.count
        var weights = SIMD8<Int32>(), places = SIMD8<Int32>(), recent = SIMD8<Int32>(), used = SIMD8<Int32>()
        for index in 0..<count {
            (weights[7 - index], places[7 - index]) = (self.weights[index], Int32(count - index))
            (recent[7 - index], used[7 - index]) = (output[count - index], -1)
        }
        let shifts = SIMD8<Int32>(repeating: shift), rounding = SIMD8<Int32>(repeating: 1 << shift - 1)
        for frame in (count + 1)..<frames {
            let base = output[frame - count - 1], error = residuals[frame], offsets = (SIMD8(repeating: base) &- recent) & used
            let value = ((error &+ base &+ (half &- (weights &* offsets).wrappedSum()) &>> shift) &<< spare) &>> spare
            output[frame] = value
            recent = SIMD8(lowHalf: SIMD4(recent[1], recent[2], recent[3], recent[4]), highHalf: SIMD4(recent[5], recent[6], recent[7], value))
            guard error != 0 else { continue }
            let sign = error &>> 31, flip = SIMD8(repeating: sign), below = offsets &>> 31, above = (0 &- offsets) &>> 31
            let parts = (((offsets ^ below) &- below &+ (rounding & flip)) &>> shifts) &* places
            let low = Self.sums(parts.lowHalf), high = Self.sums(parts.highHalf) &+ SIMD4(repeating: low[3])
            let left = SIMD8(lowHalf: low, highHalf: high) &- parts &- SIMD8(repeating: (error ^ sign) &- sign)
            weights = ((weights &- (((below &- above) ^ flip) &- flip) & (left &>> 31)) &<< 16) &>> 16
        }
    }

    @inline(__always)
    private static func sums(_ values: SIMD4<Int32>) -> SIMD4<Int32> {
        let pairs = values &+ SIMD4(0, values[0], values[1], values[2])
        return pairs &+ SIMD4(0, 0, pairs[0], pairs[1])
    }

    private static func sum(_ values: inout [Int32], _ frames: Int, _ width: Int) {
        let spare = Int32(32 - width)
        for frame in 1..<max(1, frames) { values[frame] = ((values[frame] &+ values[frame - 1]) << spare) >> spare }
    }
}
