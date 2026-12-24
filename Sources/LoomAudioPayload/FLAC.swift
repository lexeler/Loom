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
        guard FLACChecksum.frame(bytes, offset..<end) == Int(bytes[end]) << 8 | Int(bytes[end + 1]) else { throw LoomAudioPayloadError.badFormat }
        if frame.stereo != .separate {
            var second = planes.removeLast()
            Self.join(frame.stereo, &planes[0], &second, frame.count)
            planes.append(second)
        }
        for channel in planes.indices { Self.append(planes[channel], frame.count, Int32(32 - depth), to: &output[channel]) }
        return end + 2
    }

    private static func append(_ plane: [Int32], _ count: Int, _ spare: Int32, to output: inout [Float]) {
        let start = output.count
        output.append(contentsOf: repeatElement(0, count: count))
        precondition(count <= plane.count && start &+ count <= output.count)
        for index in 0..<count { output[start &+ index] = Float(plane[index] &<< spare) * 0x1p-31 }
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
                if isNarrow { Self.predict(&output, weights, order, Int32(shift), count) } else { Self.predict(&output, weights, order, Int64(shift), count) }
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
        precondition(order <= count && count <= output.count)
        switch order {
        case 1:
            var a = output[0]
            for index in 1..<count {
                a = a &+ output[index]
                output[index] = a
            }
        case 2:
            var a = output[1], b = a &- output[0]
            for index in 2..<count {
                b = b &+ output[index]
                a = a &+ b
                output[index] = a
            }
        case 3:
            var a = output[2], b = a &- output[1], c = b &- (output[1] &- output[0])
            for index in 3..<count {
                c = c &+ output[index]
                b = b &+ c
                a = a &+ b
                output[index] = a
            }
        case 4:
            let last = output[2] &- output[1], old = last &- (output[1] &- output[0])
            var a = output[3], b = a &- output[2], c = b &- last, d = c &- old
            for index in 4..<count {
                d = d &+ output[index]
                c = c &+ d
                b = b &+ c
                a = a &+ b
                output[index] = a
            }
        default: break
        }
    }

    private static func predict<Sum: FixedWidthInteger & SignedInteger>(_ output: inout [Int32], _ weights: [Int32], _ order: Int, _ shift: Sum, _ count: Int) {
        let start = min(count, 32)
        for index in order..<max(order, start) {
            var sum: Sum = 0
            for tap in 0..<order { sum = sum &+ Sum(weights[tap]) &* Sum(output[index - order + tap]) }
            output[index] = output[index] &+ Int32(truncatingIfNeeded: sum &>> shift)
        }
        guard count > 32 else { return }
        let taps = [Sum](repeating: 0, count: 32 - order) + weights[..<order].map { Sum($0) }
        switch order {
        case ...8: predict(&output, taps, more: 0, shift, count)
        case ...12: predict(&output, taps, more: 4, shift, count)
        default: predict(&output, taps, more: 24, shift, count)
        }
    }

    @inline(__always)
    private static func predict<Sum: FixedWidthInteger & SignedInteger>(_ output: inout [Int32], _ taps: [Sum], more: Int, _ shift: Sum, _ count: Int) {
        precondition(taps.count == 32 && count <= output.count && count > 32)
        let w8 = taps[24], w7 = taps[25], w6 = taps[26], w5 = taps[27], w4 = taps[28], w3 = taps[29], w2 = taps[30], w1 = taps[31]
        var a = Sum(output[24]), b = Sum(output[25]), c = Sum(output[26]), d = Sum(output[27])
        var e = Sum(output[28]), f = Sum(output[29]), g = Sum(output[30]), h = Sum(output[31])
        @inline(__always)
        func next(_ output: inout [Int32], _ index: Int, _ x8: Sum, _ x7: Sum, _ x6: Sum, _ x5: Sum, _ x4: Sum, _ x3: Sum, _ x2: Sum, _ x1: Sum) -> Sum {
            var sum: Sum = 0
            for tap in 0..<more { sum = sum &+ taps[24 &- more &+ tap] &* Sum(output[index &- 8 &- more &+ tap]) }
            sum = sum &+ w8 &* x8 &+ w7 &* x7 &+ w6 &* x6 &+ w5 &* x5
            sum = sum &+ w4 &* x4 &+ w3 &* x3 &+ w2 &* x2 &+ w1 &* x1
            let value = output[index] &+ Int32(truncatingIfNeeded: sum &>> shift)
            output[index] = value
            return Sum(value)
        }
        var index = 32
        while index &+ 8 <= count {
            a = next(&output, index, a, b, c, d, e, f, g, h)
            b = next(&output, index &+ 1, b, c, d, e, f, g, h, a)
            c = next(&output, index &+ 2, c, d, e, f, g, h, a, b)
            d = next(&output, index &+ 3, d, e, f, g, h, a, b, c)
            e = next(&output, index &+ 4, e, f, g, h, a, b, c, d)
            f = next(&output, index &+ 5, f, g, h, a, b, c, d, e)
            g = next(&output, index &+ 6, g, h, a, b, c, d, e, f)
            h = next(&output, index &+ 7, h, a, b, c, d, e, f, g)
            index &+= 8
        }
        while index < count {
            (a, b, c, d, e, f, g, h) = (b, c, d, e, f, g, h, next(&output, index, a, b, c, d, e, f, g, h))
            index &+= 1
        }
    }
}

struct FLACBits {
    private let words: [UInt64]
    private let end: Int
    var position = 0

    init(_ bytes: [UInt8]) {
        end = bytes.count * 8
        let whole = bytes.count / 8
        var words = [UInt64](repeating: 0, count: whole + 3)
        for index in 0..<whole {
            let start = index &* 8
            let high = UInt32(bytes[start]) &<< 24 | UInt32(bytes[start &+ 1]) &<< 16 | UInt32(bytes[start &+ 2]) &<< 8 | UInt32(bytes[start &+ 3])
            let low = UInt32(bytes[start &+ 4]) &<< 24 | UInt32(bytes[start &+ 5]) &<< 16 | UInt32(bytes[start &+ 6]) &<< 8 | UInt32(bytes[start &+ 7])
            words[index] = UInt64(high) &<< 32 | UInt64(low)
        }
        for index in (whole * 8)..<bytes.count { words[whole] |= UInt64(bytes[index]) << UInt64(56 - index % 8 * 8) }
        self.words = words
    }

    @inline(__always)
    private func word(_ index: Int) -> UInt64 { index < words.count ? words[index] : 0 }

    @inline(__always)
    private func peek() -> UInt64 {
        let index = position >> 6, shift = UInt64(truncatingIfNeeded: position & 63)
        return word(index) &<< shift | (word(index &+ 1) &>> 1) &>> (63 &- shift)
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
        precondition(range.upperBound <= output.count)
        let group = max(1, 64 / (Int(parameter) + 5))
        var overflow: UInt64 = 0, index = range.lowerBound
        while index < range.upperBound {
            let stop = min(index &+ group, range.upperBound), start = index
            var window = peek(), used = 0
            while index < stop {
                let zeros = UInt64(truncatingIfNeeded: window.leadingZeroBitCount), next = used &+ Int(truncatingIfNeeded: zeros &+ parameter) &+ 1
                guard next <= 64 else { break }
                let rest = (window &<< zeros) &<< 1, folded = zeros &<< parameter | (rest &>> 1) &>> (63 &- parameter)
                (window, used) = (rest &<< parameter, next)
                overflow |= folded
                output[index] = Self.unfold(folded)
                index &+= 1
            }
            position += used
            guard index == start else { continue }
            var folded = UInt64(try readZeros()) << parameter
            if parameter > 0 { folded |= UInt64(read(Int(parameter))) }
            overflow |= folded
            output[index] = Self.unfold(folded)
            index += 1
        }
        guard overflow >> 32 == 0 else { throw LoomAudioPayloadError.badFormat }
        try require(0)
    }

    @inline(__always)
    private static func unfold(_ value: UInt64) -> Int32 { Int32(truncatingIfNeeded: value &>> 1) ^ (0 &- Int32(truncatingIfNeeded: value & 1)) }
}
