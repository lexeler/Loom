import Foundation

struct FLACBuilder {
    enum Kind {
        case constant, verbatim, fixed(Int), linear([Int], precision: Int, shift: Int)
    }

    struct Channel {
        var kind = Kind.fixed(2), wasted = 0, method = 0, parts = 0, raw: Set<Int> = [], parameter: Int?
    }

    var rate = 44100, channels = 1, depth = 16, block = 4096, total: Int?, extra: [(kind: Int, bytes: [UInt8])] = [], frames: [[UInt8]] = []

    var file: Data {
        var bits = SoundBuilder()
        for (value, width) in [(16, 16), (block, 16), (0, 48), (rate, 20), (channels - 1, 3), (depth - 1, 5), (total ?? 0, 36)] { bits.write(value, width) }
        let blocks = [(kind: 0, bytes: bits.bytes + [UInt8](repeating: 0, count: 16))] + extra
        return Data("fLaC".utf8) + Data(blocks.enumerated().flatMap { index, block in
            [UInt8(block.kind | (index == blocks.count - 1 ? 128 : 0))] + SoundBuilder.number(block.bytes.count, 3) + block.bytes
        }) + Data(frames.joined())
    }

    mutating func add(_ samples: [[Int]], _ layouts: [Channel], stereo: Int? = nil, header: ((inout SoundBuilder) -> Void)? = nil) {
        var bits = SoundBuilder()
        if let header { header(&bits) } else { Self.header(&bits, count: samples[0].count, layout: stereo ?? channels - 1, number: frames.count) }
        bits.write(Self.checksum(bits.bytes, 0x107, 8), 8)
        for (index, (values, channel)) in zip(samples, layouts).enumerated() {
            let isSide = stereo == 9 ? index == 0 : stereo != nil && index == 1
            Self.write(values, channel, isSide ? depth + 1 : depth, &bits)
        }
        while bits.count % 8 != 0 { bits.write(0, 1) }
        bits.write(Self.checksum(bits.bytes, 0x18005, 16), 16)
        frames.append(bits.bytes)
    }

    static func header(_ bits: inout SoundBuilder, count: Int, layout: Int, number: Int = 0, isBySample: Bool = false) {
        for (value, size) in [(0x7ffc, 15), (isBySample ? 1 : 0, 1), (7, 4), (0, 4), (layout, 4), (0, 3), (0, 1)] { bits.write(value, size) }
        Self.number(number, &bits)
        bits.write(count - 1, 16)
    }

    static func number(_ value: Int, _ bits: inout SoundBuilder) {
        guard value > 127 else { return bits.write(value, 8) }
        let more = (Int.bitWidth - value.leadingZeroBitCount - 2) / 5
        bits.write((0xff00 >> (more + 1)) & 0xff | value >> (more * 6), 8)
        for step in stride(from: more - 1, through: 0, by: -1) { bits.write(128 | value >> (step * 6) & 63, 8) }
    }

    static func split(_ left: [Int], _ right: [Int], _ stereo: Int) -> [[Int]] {
        let side = zip(left, right).map { $0 - $1 }
        switch stereo {
        case 8: return [left, side]
        case 9: return [side, right]
        default: return [zip(left, right).map { ($0 + $1) >> 1 }, side]
        }
    }

    static func checksum(_ bytes: [UInt8], _ polynomial: Int, _ width: Int) -> Int {
        var value = 0
        for byte in bytes + [UInt8](repeating: 0, count: width / 8) {
            for shift in stride(from: 7, through: 0, by: -1) {
                value = value << 1 | Int(byte >> UInt8(shift) & 1)
                if value >> width != 0 { value ^= polynomial }
            }
        }
        return value
    }

    private static func write(_ samples: [Int], _ channel: Channel, _ fullDepth: Int, _ bits: inout SoundBuilder) {
        let values = samples.map { $0 >> channel.wasted }, depth = fullDepth - channel.wasted, weights: [Int], shift: Int
        func begin(_ kind: Int) {
            bits.write(kind, 7)
            bits.write(channel.wasted > 0 ? 1 : 0, 1)
            if channel.wasted > 0 { bits.write(1, channel.wasted) }
        }
        switch channel.kind {
        case .constant:
            begin(0)
            return bits.write(values[0], depth)
        case .verbatim:
            begin(1)
            return values.forEach { bits.write($0, depth) }
        case .fixed(let order):
            begin(8 + order)
            (weights, shift) = ([[], [1], [2, -1], [3, -3, 1], [4, -6, 4, -1]][order], 0)
            values[..<order].forEach { bits.write($0, depth) }
        case .linear(let taps, let precision, let down):
            begin(31 + taps.count)
            (weights, shift) = (taps, down)
            values[..<taps.count].forEach { bits.write($0, depth) }
            bits.write(precision - 1, 4)
            bits.write(shift, 5)
            taps.forEach { bits.write($0, precision) }
        }
        bits.write(channel.method, 2)
        bits.write(channel.parts, 4)
        let length = values.count >> channel.parts, width = 4 + channel.method
        for part in 0..<(1 << channel.parts) {
            let end = (part + 1) * length, first = min(end, max(part * length, weights.count))
            let residuals = (first..<end).map { index -> Int in
                var sum = 0
                for (tap, weight) in weights.enumerated() { sum += weight * values[index - 1 - tap] }
                return values[index] - sum >> shift
            }
            let largest = residuals.map { $0 < 0 ? ~$0 : $0 }.max() ?? 0, size = Int.bitWidth - largest.leadingZeroBitCount
            if channel.raw.contains(part) {
                bits.write(1 << width - 1, width)
                let isSilent = residuals.allSatisfy { $0 == 0 }
                bits.write(isSilent ? 0 : size + 1, 5)
                if !isSilent { residuals.forEach { bits.write($0, size + 1) } }
            } else {
                let parameter = channel.parameter ?? min(1 << width - 2, max(0, size - 2))
                bits.write(parameter, width)
                for value in residuals {
                    let folded = value < 0 ? -2 * value - 1 : 2 * value
                    for _ in 0..<(folded >> parameter) { bits.write(0, 1) }
                    bits.write(1, 1)
                    bits.write(folded & (1 << parameter - 1), parameter)
                }
            }
        }
    }
}
