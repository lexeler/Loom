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
        let anchors: SIMD3<Int>

        init(_ subsets: UInt32) {
            var anchors = SIMD3(0, 0, 0), found = 0, seen: UInt32 = 0
            for texel in 0..<16 {
                let subset = 1 << (subsets >> UInt32(texel * 2) & 3) as UInt32
                guard seen & subset == 0 else { continue }
                seen |= subset
                anchors[found] = texel
                found += 1
            }
            self.subsets = subsets
            self.anchors = anchors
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
        0x4000_4000, 0x402B_1500, 0x1B12_0900, 0x4037_2E25, 0x0C08_0400, 0x1D19_1511, 0x2F2B_2723, 0x403C_3834,
        0x0604_0200, 0x0E0C_0A08, 0x1614_1210, 0x1E1C_1A18, 0x2826_2422, 0x302E_2C2A, 0x3836_3432, 0x403E_3C3A,
    ]
    private static let digits: [UInt16] = (0..<384).map { slot in
        let base = slot < 256 ? 3 : 5
        var rest = slot % 256, digits = 0
        for place in 0..<(base == 3 ? 5 : 3) {
            digits |= (rest % base) << (place * 3)
            rest /= base
        }
        return UInt16(digits)
    }
    private static let patterns = [Pattern(0)] + pairs([
        0xCCCC, 0x8888, 0x1111, 0xECC8, 0x377F, 0xFEEC, 0x0137, 0x137F, 0xC800, 0x0013, 0xFE80, 0x17FF, 0x0017, 0x00FF, 0xFFF0,
        0x0FFF, 0xFF71, 0x8EFF, 0x08CE, 0x008C, 0x7310, 0xCEFF, 0x7331, 0x088C, 0xCEEF, 0x6666, 0xF00F, 0x5555, 0x0F0F, 0x36C9,
    ]) + pairs([
        0x00F0, 0x4444, 0x0133, 0xCC80, 0xF0FF, 0x2222, 0xFFC8, 0xCCCE, 0x3C03, 0x00EE, 0x7700, 0x3003, 0x00CE, 0xFF80, 0x6FFF, 0x1333, 0x11FF, 0x136C, 0x00EF,
    ]) + [
        0xA5A5_0000, 0xAA00_5555, 0xAA00_0055, 0x0000_AA55, 0x2525_2525, 0x9494_9494, 0x5858_5858, 0x5656_0202, 0x9292_9292, 0x55AA_0055, 0xA050_50A0,
    ].map { Pattern($0) }

    private static func pairs(_ rows: [UInt32]) -> [Pattern] {
        rows.map { row in Pattern((0..<16).reduce(0) { $0 | (row >> $1 & 1) << ($1 * 2) }) }
    }

    private static let endpointLevels: [UInt8] = layouts.flatMap { layout in
        let levels = levels(bits: layout.mode.endpointBits, base: layout.mode.base)
        return levels + [UInt8](repeating: 0, count: 256 - levels.count)
    }

    private static func levels(bits: Int, base: Int) -> [UInt8] {
        (0..<(base << bits)).map { value in
            let low = value & (1 << bits - 1), high = low >> 1, mask = low & 1 == 1 ? 0x1FF : 0
            guard base > 1 else { return UInt8(bits == 4 ? low * 17 : bits == 5 ? low << 3 | low >> 2 : low) }
            let scale: Int, spread: Int
            switch bits {
            case 2: (scale, spread) = (93, high << 8 | high << 4 | high << 2 | high << 1)
            case 3: (scale, spread) = (26, high << 7 | high << 1 | high >> 1)
            case 4: (scale, spread) = (22, high << 6 | high)
            case 5: (scale, spread) = (6, high << 5 | high >> 3)
            default: (scale, spread) = (5, high << 4 | high >> 4)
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
    private let digits = Self.digits
    private var palette = [UInt32](repeating: 0, count: 32)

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
        mixColors(bits, layout, index << 8)
        let pattern = patterns[layout.patterns.lowerBound + choice], mask = 1 << size - 1, length = UInt64(size)
        precondition(palette.count == 32 && x >= 0 && stride * 3 + x + 4 <= pixels.count)
        var weights = Self.widened(bits.from(layout.weights), at: size - 1)
        if mode.planes == 2 {
            let second = mode.channels == 2 ? 3 : bits.read(layout.choice, 2), split = 0xFF as UInt32 &<< UInt32(second * 8)
            weights = Self.widened(weights, at: size * 2 - 1)
            for row in 0..<4 {
                let start = row &* stride &+ x
                for place in start..<start &+ 4 {
                    let first = palette[Int(truncatingIfNeeded: weights) & mask & 31], other = palette[Int(truncatingIfNeeded: weights &>> length) & mask & 31]
                    weights &>>= length &* 2
                    pixels[place] = first & ~split | other & split
                }
            }
            return true
        }
        if mode.subsets > 1 {
            weights = Self.widened(weights, at: pattern.anchors[1] * size + size - 1)
            if mode.subsets > 2 { weights = Self.widened(weights, at: pattern.anchors[2] * size + size - 1) }
        }
        var subsets = Int(pattern.subsets)
        for row in 0..<4 {
            if row == 2, size == 5 { weights = bits.from(layout.weights + 39) }
            let start = row &* stride &+ x
            for place in start..<start &+ 4 {
                pixels[place] = palette[((subsets & 3) &<< size | Int(truncatingIfNeeded: weights) & mask) & 31]
                weights &>>= length
                subsets &>>= 2
            }
        }
        return true
    }

    @inline(__always)
    private static func widened(_ weights: UInt64, at bit: Int) -> UInt64 {
        let low = weights & (1 &<< UInt64(bit) &- 1)
        return low | (weights ^ low) &<< 1
    }

    private mutating func mixColors(_ bits: Bits, _ layout: Layout, _ table: Int) {
        let mode = layout.mode, size = UInt64(mode.endpointBits), mask = 1 << mode.endpointBits - 1, base = mode.base == 3 ? 0 : 256
        let groupMask = 1 << layout.groupBits - 1, steps = max(1, 1 << (mode.weightBits - 2)), levels = mode.weightBits == 1 ? 0 : steps
        var values = bits.from(layout.endpoints), groups = bits.read(layout.groups, layout.endpoints - layout.groups), left = 0, group = 0
        for subset in 0..<mode.subsets {
            var ends: UInt64 = 0
            for index in 0..<mode.channels * 2 {
                var value = Int(truncatingIfNeeded: values) & mask
                values &>>= size
                if mode.base > 1 {
                    if left == 0 {
                        group = Int(digits[base + groups & groupMask])
                        groups &>>= layout.groupBits
                        left = layout.groupSize
                    }
                    value |= (group & 7) &<< mode.endpointBits
                    group &>>= 3
                    left -= 1
                }
                ends |= UInt64(endpointLevels[table | value]) &<< UInt64(index &* 8)
            }
            if mode.channels == 3 { ends |= 0xFFFF &<< 48 }
            if mode.channels == 2 { ends = (ends & 0xFFFF) &* 0x1_0001_0001 | (ends & 0xFFFF_0000) &<< 32 }
            @inline(__always)
            func pair(_ first: UInt64) -> SIMD8<UInt16> {
                let a = UInt16(truncatingIfNeeded: ends &>> first & 255), b = UInt16(truncatingIfNeeded: ends &>> (first &+ 32) & 255)
                return SIMD8(a, b, a, b, a, b, a, b)
            }
            let redBlue = pair(0), greenAlpha = pair(16), redBlueStep = pair(8) &- redBlue, greenAlphaStep = pair(24) &- greenAlpha
            for step in 0..<steps {
                let four = weightLevels[levels + step]
                let a = UInt16(truncatingIfNeeded: four & 255), b = UInt16(truncatingIfNeeded: four &>> 8 & 255)
                let c = UInt16(truncatingIfNeeded: four &>> 16 & 255), d = UInt16(truncatingIfNeeded: four &>> 24)
                let level = SIMD8(a, a, b, b, c, c, d, d)
                @inline(__always)
                func mix(_ low: SIMD8<UInt16>, _ change: SIMD8<UInt16>) -> SIMD8<UInt16> {
                    let sum = low &<< 6 &+ change &* level
                    return (sum &+ (sum &+ 32) &>> 8) &>> 6
                }
                let words = mix(redBlue, redBlueStep) | mix(greenAlpha, greenAlphaStep) &<< 8
                let start = subset << mode.weightBits | step * 4
                for index in 0..<4 { palette[start + index] = UInt32(words[index * 2]) | UInt32(words[index * 2 + 1]) &<< 16 }
            }
        }
    }
}
