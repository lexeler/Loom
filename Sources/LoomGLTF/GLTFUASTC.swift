struct GLTFUASTC: GLTFBlockRows {
    static let blockSize = 16
    private struct Mode {
        let codeBits: Int
        let hintBits: Int
        let channels: Int
        let subsets: Int
        let planes: Int
        let weightBits: Int
        let endpointBits: Int
        let base: Int

        var values: Int { channels * 2 * subsets }
    }

    private struct Layout {
        let mode: Mode
        let choice: Int
        let groups: Int
        let endpoints: Int
        let weights: Int
        let groupSize: Int
        let groupBits: Int
        let patterns: Range<Int>

        init(_ index: Int, _ mode: Mode) {
            self.mode = mode
            choice = mode.codeBits + mode.hintBits
            groups = choice + (mode.subsets == 1 ? 0 : mode.subsets == 2 ? 5 : 4) + (mode.planes == 2 && mode.channels > 2 ? 2 : 0)
            (groupSize, groupBits) = mode.base == 3 ? (5, 8) : (3, 7)
            let rest = (mode.base == 3 ? [0, 2, 4, 5, 7] : [0, 3, 5])[mode.values % groupSize]
            endpoints = groups + (mode.base == 1 ? 0 : mode.values / groupSize * groupBits + rest)
            weights = endpoints + mode.values * mode.endpointBits
            patterns = mode.subsets == 1 ? 0..<1 : mode.subsets == 3 ? 50..<61 : index == 7 ? 31..<50 : 1..<31
        }
    }

    private struct Pattern {
        let subsets: UInt32
        let anchors: UInt32

        init(_ subsets: UInt32, count: UInt32) {
            self.subsets = subsets
            anchors = (0..<count).reduce(0) { found, subset in found | 1 << ((0..<16).first { subsets >> ($0 * 2) & 3 == subset } ?? 0) }
        }
    }

    private static let layouts = [
        Mode(codeBits: 4, hintBits: 15, channels: 3, subsets: 1, planes: 1, weightBits: 4, endpointBits: 6, base: 3),
        Mode(codeBits: 6, hintBits: 15, channels: 3, subsets: 1, planes: 1, weightBits: 2, endpointBits: 8, base: 1),
        Mode(codeBits: 5, hintBits: 15, channels: 3, subsets: 2, planes: 1, weightBits: 3, endpointBits: 4, base: 1),
        Mode(codeBits: 5, hintBits: 15, channels: 3, subsets: 3, planes: 1, weightBits: 2, endpointBits: 2, base: 3),
        Mode(codeBits: 5, hintBits: 15, channels: 3, subsets: 2, planes: 1, weightBits: 2, endpointBits: 3, base: 5),
        Mode(codeBits: 5, hintBits: 15, channels: 3, subsets: 1, planes: 1, weightBits: 3, endpointBits: 8, base: 1),
        Mode(codeBits: 5, hintBits: 15, channels: 3, subsets: 1, planes: 2, weightBits: 2, endpointBits: 5, base: 5),
        Mode(codeBits: 5, hintBits: 15, channels: 3, subsets: 2, planes: 1, weightBits: 2, endpointBits: 3, base: 5),
        Mode(codeBits: 5, hintBits: 0, channels: 4, subsets: 1, planes: 1, weightBits: 1, endpointBits: 8, base: 1),
        Mode(codeBits: 5, hintBits: 23, channels: 4, subsets: 2, planes: 1, weightBits: 2, endpointBits: 4, base: 1),
        Mode(codeBits: 3, hintBits: 17, channels: 4, subsets: 1, planes: 1, weightBits: 4, endpointBits: 4, base: 3),
        Mode(codeBits: 2, hintBits: 17, channels: 4, subsets: 1, planes: 2, weightBits: 2, endpointBits: 4, base: 3),
        Mode(codeBits: 3, hintBits: 17, channels: 4, subsets: 1, planes: 1, weightBits: 3, endpointBits: 6, base: 3),
        Mode(codeBits: 5, hintBits: 23, channels: 4, subsets: 1, planes: 2, weightBits: 1, endpointBits: 8, base: 1),
        Mode(codeBits: 5, hintBits: 23, channels: 4, subsets: 1, planes: 1, weightBits: 2, endpointBits: 8, base: 1),
        Mode(codeBits: 7, hintBits: 23, channels: 2, subsets: 1, planes: 1, weightBits: 4, endpointBits: 8, base: 1),
        Mode(codeBits: 6, hintBits: 23, channels: 2, subsets: 2, planes: 1, weightBits: 2, endpointBits: 8, base: 1),
        Mode(codeBits: 6, hintBits: 23, channels: 2, subsets: 1, planes: 2, weightBits: 2, endpointBits: 8, base: 1),
        Mode(codeBits: 4, hintBits: 15, channels: 3, subsets: 1, planes: 1, weightBits: 5, endpointBits: 5, base: 1),
    ].enumerated().map { Layout($0, $1) }
    private static let solid = 8
    private static let codes: [UInt8] = [0x1, 0x35, 0x1D, 0x3, 0x13, 0xB, 0x1B, 0x7, 0x17, 0xF, 0x2, 0x0, 0x6, 0x1F, 0xD, 0x5, 0x15, 0x25, 0x9]
    private static let modes: [UInt8] = {
        var table = [UInt8](repeating: UInt8(codes.count), count: 128)
        for (mode, code) in codes.enumerated() {
            for slot in stride(from: Int(code), to: 128, by: 1 << layouts[mode].mode.codeBits) { table[slot] = UInt8(mode) }
        }
        return table
    }()
    private static let weightLevels: [UInt32] = [
        0, 0, 0, 64, 0, 21, 43, 64, 0, 9, 18, 27, 37, 46, 55, 64, 0, 4, 8, 12, 17, 21, 25, 29, 35, 39, 43, 47, 52, 56, 60, 64,
    ] + (0..<32).map { $0 * 2 + ($0 > 15 ? 2 : 0) }
    private static let patterns = [Pattern(0, count: 1)] + pairs([
        0xCCCC, 0x8888, 0x1111, 0xECC8, 0x377F, 0xFEEC, 0x0137, 0x137F, 0xC800, 0x0013, 0xFE80, 0x17FF, 0x0017, 0x00FF, 0xFFF0,
        0x0FFF, 0xFF71, 0x8EFF, 0x08CE, 0x008C, 0x7310, 0xCEFF, 0x7331, 0x088C, 0xCEEF, 0x6666, 0xF00F, 0x5555, 0x0F0F, 0x36C9,
    ]) + pairs([
        0x00F0, 0x4444, 0x0133, 0xCC80, 0xF0FF, 0x2222, 0xFFC8, 0xCCCE, 0x3C03, 0x00EE, 0x7700, 0x3003, 0x00CE, 0xFF80, 0x6FFF, 0x1333, 0x11FF, 0x136C, 0x00EF,
    ]) + [
        0xA5A5_0000, 0xAA00_5555, 0xAA00_0055, 0x0000_AA55, 0x2525_2525, 0x9494_9494, 0x5858_5858, 0x5656_0202, 0x9292_9292, 0x55AA_0055, 0xA050_50A0,
    ].map { Pattern($0, count: 3) }

    private static func pairs(_ rows: [UInt32]) -> [Pattern] {
        rows.map { row in Pattern((0..<16).reduce(0) { $0 | (row >> $1 & 1) << ($1 * 2) }, count: 2) }
    }

    private static let endpointLevels: [UInt8] = layouts.flatMap { layout in
        let levels = levels(bits: layout.mode.endpointBits, base: layout.mode.base)
        return levels + [UInt8](repeating: 0, count: 256 - levels.count)
    }

    private static func levels(bits: Int, base: Int) -> [UInt8] {
        let scale = [3: [2: 93, 4: 22, 6: 5], 5: [3: 26, 5: 6]][base]?[bits]
        return (0..<(base << bits)).map { value in
            let low = value & (1 << bits - 1), high = low >> 1, mask = low & 1 == 1 ? 0x1FF : 0
            guard let scale else { return UInt8(bits == 4 ? low * 17 : bits == 5 ? low << 3 | low >> 2 : low) }
            let spread: Int
            switch bits {
            case 2: spread = high << 8 | high << 4 | high << 2 | high << 1
            case 3: spread = high << 7 | high << 1 | high >> 1
            case 4: spread = high << 6 | high
            case 5: spread = high << 5 | high >> 3
            default: spread = high << 4 | high >> 4
            }
            return UInt8(mask & 0x80 | ((value >> bits) * scale + spread ^ mask) >> 2)
        }
    }

    private let layouts = Self.layouts
    private let modes = Self.modes
    private let patterns = Self.patterns
    private let endpointLevels = Self.endpointLevels
    private let weightLevels = Self.weightLevels
    private let blocks: ArraySlice<UInt8>
    private let columns: Int
    private var cursor: Int
    private var palette = [UInt32](repeating: 0, count: 32)
    private var ends = [UInt32](repeating: 0, count: 24)

    init?(_ blocks: ArraySlice<UInt8>, columns: Int, rows: Int) {
        guard blocks.count == columns * rows * Self.blockSize else { return nil }
        self.blocks = blocks
        self.columns = columns
        cursor = blocks.startIndex
    }

    mutating func next(_ pixels: inout [UInt32]) -> Bool {
        for column in 0..<columns {
            guard block(&pixels, column * 4) else { return false }
            cursor += Self.blockSize
        }
        return true
    }

    private struct Bits {
        let low: UInt64
        let high: UInt64

        @inline(__always)
        func from(_ start: Int) -> UInt64 {
            let shift = UInt64(start & 63)
            guard start < 64 else { return high &>> shift }
            return shift == 0 ? low : low &>> shift | high &<< (64 &- shift)
        }

        @inline(__always)
        func read(_ start: Int, _ count: Int) -> Int { Int(truncatingIfNeeded: from(start) & (1 &<< UInt64(count) &- 1)) }
    }

    @inline(__always)
    private func word(_ start: Int) -> UInt64 {
        var value: UInt64 = 0
        for index in 0..<8 { value |= UInt64(blocks[start + index]) &<< UInt64(index * 8) }
        return value
    }

    private mutating func block(_ pixels: inout [UInt32], _ x: Int) -> Bool {
        let bits = Bits(low: word(cursor), high: word(cursor + 8)), stride = columns * 4
        let index = Int(modes[Int(truncatingIfNeeded: bits.low & 127)])
        guard index < layouts.count else { return false }
        if index == Self.solid {
            let color = UInt32(bits.read(5, 32))
            for texel in 0..<16 { pixels[(texel >> 2) * stride + x + (texel & 3)] = color }
            return true
        }
        let layout = layouts[index], mode = layout.mode, size = mode.weightBits
        let choice = mode.subsets == 1 ? 0 : bits.read(layout.choice, mode.subsets == 2 ? 5 : 4)
        guard choice < layout.patterns.count else { return false }
        readEndpoints(bits, layout, index << 8)
        mixColors(mode)
        let pattern = patterns[layout.patterns.lowerBound + choice], mask = 1 << size - 1
        var weights = bits.from(layout.weights)
        if mode.planes == 2 {
            let second = mode.channels == 2 ? 3 : bits.read(layout.choice, 2), split = 0xFF as UInt32 &<< UInt32(second * 8)
            for texel in 0..<16 {
                let short = texel == 0 ? 1 : 0, length = UInt64(size - short), mask = mask >> short
                let first = palette[Int(truncatingIfNeeded: weights) & mask], other = palette[Int(truncatingIfNeeded: weights &>> length) & mask]
                weights &>>= length &* 2
                pixels[(texel >> 2) * stride + x + (texel & 3)] = first & ~split | other & split
            }
            return true
        }
        var start = layout.weights
        for texel in 0..<16 {
            if texel == 8, size == 5 { weights = bits.from(start) }
            let short = Int(pattern.anchors &>> UInt32(texel) & 1), length = size - short
            let subset = Int(pattern.subsets &>> UInt32(texel * 2) & 3)
            pixels[(texel >> 2) * stride + x + (texel & 3)] = palette[subset << size | Int(truncatingIfNeeded: weights) & mask >> short]
            weights &>>= UInt64(length)
            start += length
        }
        return true
    }

    private mutating func readEndpoints(_ bits: Bits, _ layout: Layout, _ table: Int) {
        let mode = layout.mode, size = UInt64(mode.endpointBits), mask = 1 << mode.endpointBits - 1
        var values = bits.from(layout.endpoints), groups = bits.read(layout.groups, layout.endpoints - layout.groups), group = 0
        for index in 0..<mode.values {
            var value = Int(truncatingIfNeeded: values) & mask
            values &>>= size
            if mode.base > 1 {
                if index % layout.groupSize == 0 {
                    group = groups & (1 << layout.groupBits - 1)
                    groups >>= layout.groupBits
                }
                value |= (group % mode.base) << mode.endpointBits
                group /= mode.base
            }
            ends[index] = UInt32(endpointLevels[table | value])
        }
    }

    private mutating func mixColors(_ mode: Mode) {
        let order = mode.channels == 2 ? SIMD4(0, 0, 0, 2) : SIMD4(0, 2, 4, 6), size = 1 << mode.weightBits
        for subset in 0..<mode.subsets {
            let first = subset * mode.channels * 2
            func color(_ side: Int) -> SIMD4<UInt32> {
                SIMD4(ends[first + side + order[0]], ends[first + side + order[1]], ends[first + side + order[2]], mode.channels == 3 ? 255 : ends[first + side + order[3]]) &* 257
            }
            let low = color(0), high = color(1)
            for index in 0..<size {
                let level = weightLevels[size + index], mix = (low &* (64 - level) &+ high &* level &+ 32) &>> 14 & 255
                palette[subset << mode.weightBits | index] = mix[0] | mix[1] << 8 | mix[2] << 16 | mix[3] << 24
            }
        }
    }
}
