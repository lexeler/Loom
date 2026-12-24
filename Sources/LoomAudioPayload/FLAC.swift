struct FLACDecoder {
    private var bits: FLACBits
    private let bytes: [UInt8]
    private let depth: Int
    private var planes: [[Int32]]
    private var weights = [Int32](repeating: 0, count: 32)

    init(_ bytes: [UInt8], channels: Int, depth: Int, longestBlock: Int) {
        (self.bytes, self.depth, bits) = (bytes, depth, FLACBits(bytes))
        planes = [[Int32]](repeating: [Int32](repeating: 0, count: longestBlock), count: channels)
    }

    mutating func decode(_ frame: FLACFrame, startingAt offset: Int, into output: inout [[Float]]) throws -> Int {
        bits.position = frame.start * 8
        for channel in planes.indices {
            let isSide = frame.stereo == .sideAndRight ? channel == 0 : frame.stereo != .separate && channel == 1
            var plane: [Int32] = []
            swap(&plane, &planes[channel])
            try readChannel(&plane, frame.count, isSide ? depth + 1 : depth)
            swap(&plane, &planes[channel])
        }
        let end = (bits.position + 7) / 8
        guard end + 2 <= bytes.count else { throw LoomAudioPayloadError.truncated }
        guard FLACChecksum.frame(bytes[offset..<end]) == Int(bytes[end]) << 8 | Int(bytes[end + 1]) else { throw LoomAudioPayloadError.badFormat }
        if frame.stereo != .separate {
            var second = planes.removeLast()
            Self.join(frame.stereo, &planes[0], &second, frame.count)
            planes.append(second)
        }
        let spare = Int32(32 - depth)
        for channel in planes.indices { output[channel] += planes[channel][..<frame.count].lazy.map { Float($0 << spare) * 0x1p-31 } }
        return end + 2
    }

    private static func join(_ stereo: FLACStereo, _ first: inout [Int32], _ second: inout [Int32], _ count: Int) {
        switch stereo {
        case .separate: break
        case .leftAndSide: for index in 0..<count { second[index] = first[index] &- second[index] }
        case .sideAndRight: for index in 0..<count { first[index] = first[index] &+ second[index] }
        case .middleAndSide:
            for index in 0..<count {
                let side = second[index], sum = first[index] << 1 | side & 1
                (first[index], second[index]) = ((sum &+ side) >> 1, (sum &- side) >> 1)
            }
        }
    }

    private mutating func readChannel(_ output: inout [Int32], _ count: Int, _ fullDepth: Int) throws {
        guard bits.read(1) == 0 else { throw LoomAudioPayloadError.badFormat }
        let kind = bits.read(6)
        let wasted = bits.read(1) == 1 ? try bits.readZeros() + 1 : 0, depth = fullDepth - wasted
        guard depth > 0 else { throw LoomAudioPayloadError.badFormat }
        switch kind {
        case 0:
            let value = bits.readSigned(depth)
            for index in 0..<count { output[index] = value }
        case 1:
            try bits.require(count * depth)
            for index in 0..<count { output[index] = bits.readSigned(depth) }
        case 8...12, 32...63:
            let order = kind < 32 ? kind - 8 : kind - 31
            guard order <= count else { throw LoomAudioPayloadError.badFormat }
            for index in 0..<order { output[index] = bits.readSigned(depth) }
            if kind < 32 {
                try readResiduals(&output, order, count)
                Self.restore(&output, order, count)
            } else {
                let precision = bits.read(4) + 1, shift = Int(bits.readSigned(5))
                guard precision < 16, shift >= 0 else { throw LoomAudioPayloadError.badFormat }
                for index in 0..<order { weights[order - 1 - index] = bits.readSigned(precision) }
                try readResiduals(&output, order, count)
                let isNarrow = depth + precision + (Int.bitWidth - 1 - order.leadingZeroBitCount) <= 32
                if isNarrow { Self.predict(&output, weights, order, Int32(shift), count) } else { Self.predictWide(&output, weights, order, Int64(shift), count) }
            }
        default:
            throw LoomAudioPayloadError.badFormat
        }
        try bits.require(0)
        if wasted > 0 { for index in 0..<count { output[index] <<= Int32(wasted) } }
    }

    private mutating func readResiduals(_ output: inout [Int32], _ order: Int, _ count: Int) throws {
        let method = bits.read(2), parts = 1 << bits.read(4), width = 4 + method, escape = 1 << width - 1, length = count / parts
        guard method < 2, length * parts == count, length >= order else { throw LoomAudioPayloadError.badFormat }
        var start = order
        for part in 1...parts {
            let end = part * length, parameter = bits.read(width)
            if parameter < escape {
                try bits.readRice(&output, start..<end, UInt64(parameter))
            } else {
                let width = bits.read(5)
                try bits.require((end - start) * width)
                for index in start..<end { output[index] = width == 0 ? 0 : bits.readSigned(width) }
            }
            start = end
        }
    }

    private static func restore(_ output: inout [Int32], _ order: Int, _ count: Int) {
        guard order > 0 else { return }
        var values = [Int32](repeating: 0, count: 5)
        for index in 0..<order {
            var value = output[index]
            for step in 0...index { (value, values[step]) = (value &- values[step], value) }
        }
        var (a, b, c, d) = (values[0], values[1], values[2], values[3])
        for index in order..<count {
            let residual = output[index]
            if order > 3 { d = d &+ residual }
            if order > 2 { c = c &+ (order > 3 ? d : residual) }
            if order > 1 { b = b &+ (order > 2 ? c : residual) }
            a = a &+ (order > 1 ? b : residual)
            output[index] = a
        }
    }

    private static func predict(_ output: inout [Int32], _ weights: [Int32], _ order: Int, _ shift: Int32, _ count: Int) {
        for index in order..<count {
            var sum: Int32 = 0
            for tap in 0..<order { sum = sum &+ weights[tap] &* output[index - order + tap] }
            output[index] = output[index] &+ sum >> shift
        }
    }

    private static func predictWide(_ output: inout [Int32], _ weights: [Int32], _ order: Int, _ shift: Int64, _ count: Int) {
        for index in order..<count {
            var sum: Int64 = 0
            for tap in 0..<order { sum = sum &+ Int64(weights[tap]) &* Int64(output[index - order + tap]) }
            output[index] = output[index] &+ Int32(truncatingIfNeeded: sum >> shift)
        }
    }
}

struct FLACBits {
    private let words: [UInt64]
    private let end: Int
    var position = 0

    init(_ bytes: [UInt8]) {
        end = bytes.count * 8
        words = stride(from: 0, to: bytes.count, by: 8).map { start in
            (0..<8).reduce(0) { $0 << 8 | (start + $1 < bytes.count ? UInt64(bytes[start + $1]) : 0) }
        }
    }

    private func peek() -> UInt64 {
        let index = position >> 6, shift = UInt64(truncatingIfNeeded: position & 63)
        let high = index < words.count ? words[index] : 0, low = index + 1 < words.count ? words[index + 1] : 0
        return high &<< shift | (low &>> 1) &>> (63 &- shift)
    }

    mutating func read(_ count: Int) -> Int {
        let value = Int(truncatingIfNeeded: peek() >> UInt64(64 - count))
        position += count
        return value
    }

    mutating func readSigned(_ count: Int) -> Int32 {
        let value = Int32(truncatingIfNeeded: Int64(bitPattern: peek()) >> Int64(64 - count))
        position += count
        return value
    }

    func require(_ count: Int) throws { guard count <= end - position else { throw LoomAudioPayloadError.truncated } }

    mutating func readZeros() throws -> Int {
        var zeros = 0
        while true {
            let window = peek()
            guard window == 0 else {
                position += window.leadingZeroBitCount + 1
                return zeros + window.leadingZeroBitCount
            }
            (position, zeros) = (position + 64, zeros + 64)
            try require(0)
        }
    }

    mutating func readRice(_ output: inout [Int32], _ range: Range<Int>, _ parameter: UInt64) throws {
        var overflow: UInt64 = 0
        for index in range {
            let window = peek(), zeros = UInt64(truncatingIfNeeded: window.leadingZeroBitCount)
            var folded: UInt64
            if zeros + parameter < 64 {
                folded = zeros &<< parameter | (((window &<< zeros) &<< 1) &>> 1) &>> (63 &- parameter)
                position += Int(truncatingIfNeeded: zeros &+ parameter) &+ 1
            } else {
                folded = UInt64(try readZeros()) << parameter
                if parameter > 0 { folded |= UInt64(read(Int(parameter))) }
            }
            overflow |= folded
            output[index] = Int32(truncatingIfNeeded: folded >> 1) ^ -Int32(truncatingIfNeeded: folded & 1)
        }
        guard overflow >> 32 == 0 else { throw LoomAudioPayloadError.badFormat }
        try require(0)
    }
}
