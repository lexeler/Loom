enum GLTFBC7 {
    private static let weights2: [Int] = [0, 21, 43, 64]
    private static let weights3: [Int] = [0, 9, 18, 27, 37, 46, 55, 64]
    private static let weights4: [Int] = [0, 4, 9, 13, 17, 21, 26, 30, 34, 38, 43, 47, 51, 55, 60, 64]

    private struct Bits {
        var lo: UInt64
        var hi: UInt64
        var pos: Int

        @inline(__always)
        mutating func read(_ count: Int) -> Int {
            let value: UInt64
            if pos < 64 {
                value = lo &>> pos
                if pos &+ count > 64 {
                    let combined = value | (hi &<< (64 &- pos))
                    pos &+= count
                    return Int(combined & ((1 &<< count) &- 1))
                }
            } else {
                value = hi &>> (pos &- 64)
            }
            pos &+= count
            return Int(value & ((1 &<< count) &- 1))
        }

        @inline(__always)
        mutating func weight(_ width: Int, anchor: Bool) -> Int {
            let index = read(anchor ? width &- 1 : width)
            switch width {
            case 2: return weights2[index]
            case 3: return weights3[index]
            default: return weights4[index]
            }
        }
    }

    @inline(__always)
    private static func loadU64(_ bytes: [UInt8], _ at: Int) -> UInt64 {
        UInt64(bytes[at]) | UInt64(bytes[at &+ 1]) &<< 8 | UInt64(bytes[at &+ 2]) &<< 16 | UInt64(bytes[at &+ 3]) &<< 24 |
            UInt64(bytes[at &+ 4]) &<< 32 | UInt64(bytes[at &+ 5]) &<< 40 | UInt64(bytes[at &+ 6]) &<< 48 | UInt64(bytes[at &+ 7]) &<< 56
    }

    @inline(__always)
    private static func blend4(_ a: SIMD4<Int32>, _ b: SIMD4<Int32>, _ w: Int32) -> UInt32 {
        let v = (a &* (64 &- w) &+ b &* w &+ 32) &>> 6
        return UInt32(truncatingIfNeeded: v[0] | (v[1] &<< 8) | (v[2] &<< 16) | (v[3] &<< 24))
    }

    private enum PBits { case none, pair, endpoint }

    private typealias Mode = (subsets: Int, partition: Int, rgb: Int, alpha: Int, pBits: PBits, primary: Int, secondary: Int)
    private static let modes: [Mode] = [
        (3, 4, 4, 0, .endpoint, 3, 0),
        (2, 6, 6, 0, .pair, 3, 0),
        (3, 6, 5, 0, .none, 2, 0),
        (2, 6, 7, 0, .endpoint, 2, 0),
        (1, 0, 5, 6, .none, 2, 3),
        (1, 0, 7, 8, .none, 2, 2),
        (1, 0, 7, 7, .endpoint, 4, 0),
        (2, 6, 5, 5, .endpoint, 2, 0)
    ]

    private typealias Partition = (subsets: UInt32, anchors: UInt16)
    private static let two: [Partition] = [
        (0x50505050, 0x8001), (0x40404040, 0x8001), (0x54545454, 0x8001), (0x54505040, 0x8001),
        (0x50404000, 0x8001), (0x55545450, 0x8001), (0x55545040, 0x8001), (0x54504000, 0x8001),
        (0x50400000, 0x8001), (0x55555450, 0x8001), (0x55544000, 0x8001), (0x54400000, 0x8001),
        (0x55555440, 0x8001), (0x55550000, 0x8001), (0x55555500, 0x8001), (0x55000000, 0x8001),
        (0x55150100, 0x8001), (0x00004054, 0x0005), (0x15010000, 0x0101), (0x00405054, 0x0005),
        (0x00004050, 0x0005), (0x15050100, 0x0101), (0x05010000, 0x0101), (0x40505054, 0x8001),
        (0x00404050, 0x0005), (0x05010100, 0x0101), (0x14141414, 0x0005), (0x05141450, 0x0005),
        (0x01155440, 0x0101), (0x00555500, 0x0101), (0x15014054, 0x0005), (0x05414150, 0x0005),
        (0x44444444, 0x8001), (0x55005500, 0x8001), (0x11441144, 0x0041), (0x05055050, 0x0101),
        (0x05500550, 0x0005), (0x11114444, 0x0101), (0x41144114, 0x8001), (0x44111144, 0x8001),
        (0x15055054, 0x0005), (0x01055040, 0x0101), (0x05041050, 0x0005), (0x05455150, 0x0005),
        (0x14414114, 0x0005), (0x50050550, 0x8001), (0x41411414, 0x8001), (0x00141400, 0x0041),
        (0x00041504, 0x0041), (0x00105410, 0x0005), (0x10541000, 0x0041), (0x04150400, 0x0101),
        (0x50410514, 0x8001), (0x41051450, 0x8001), (0x05415014, 0x0005), (0x14054150, 0x0005),
        (0x41050514, 0x8001), (0x41505014, 0x8001), (0x40011554, 0x8001), (0x54150140, 0x8001),
        (0x50505500, 0x8001), (0x00555050, 0x0005), (0x15151010, 0x0005), (0x54540404, 0x8001)
    ]
    private static let three: [Partition] = [
        (0xaa685050, 0x8009), (0x6a5a5040, 0x0109), (0x5a5a4200, 0x8101), (0x5450a0a8, 0x8009),
        (0xa5a50000, 0x8101), (0xa0a05050, 0x8009), (0x5555a0a0, 0x8009), (0x5a5a5050, 0x8101),
        (0xaa550000, 0x8101), (0xaa555500, 0x8101), (0xaaaa5500, 0x8041), (0x90909090, 0x8041),
        (0x94949494, 0x8041), (0xa4a4a4a4, 0x8021), (0xa9a59450, 0x8009), (0x2a0a4250, 0x0109),
        (0xa5945040, 0x8009), (0x0a425054, 0x0109), (0xa5a5a500, 0x8101), (0x55a0a0a0, 0x8009),
        (0xa8a85454, 0x8009), (0x6a6a4040, 0x0109), (0xa4a45000, 0x8041), (0x1a1a0500, 0x0501),
        (0x0050a4a4, 0x0029), (0xaaa59090, 0x8101), (0x14696914, 0x0141), (0x69691400, 0x0441),
        (0xa08585a0, 0x8101), (0xaa821414, 0x8021), (0x50a4a450, 0x8401), (0x6a5a0200, 0x8101),
        (0xa9a58000, 0x8101), (0x5090a0a8, 0x8009), (0xa8a09050, 0x8009), (0x24242424, 0x0421),
        (0x00aa5500, 0x0441), (0x24924924, 0x0501), (0x24499224, 0x0301), (0x50a50a50, 0x8401),
        (0x500aa550, 0x8041), (0xaaaa4444, 0x8009), (0x66660000, 0x8101), (0xa5a0a5a0, 0x8021),
        (0x50a050a0, 0x8009), (0x69286928, 0x8041), (0x44aaaa44, 0x8041), (0x66666600, 0x8101),
        (0xaa444444, 0x8009), (0x54a854a8, 0x8009), (0x95809580, 0x8021), (0x96969600, 0x8021),
        (0xa85454a8, 0x8021), (0x80959580, 0x8101), (0xaa141414, 0x8021), (0x96960000, 0x8401),
        (0xaaaa1414, 0x8021), (0xa05050a0, 0x8401), (0xa0a5a5a0, 0x8101), (0x96000000, 0xa001),
        (0x40804080, 0x8009), (0xa9a8a9a8, 0x9001), (0xaaaaaa44, 0x8009), (0x2a4a5254, 0x0109)
    ]

    @inline(__always)
    private static func endpoints(_ mode: Mode, _ bits: inout Bits) -> SIMD32<UInt8> {
        let count = mode.subsets &* 2, channels = mode.alpha == 0 ? 3 : 4
        var values = SIMD32<UInt8>(repeating: 255)
        for c in 0..<channels {
            let width = c == 3 ? mode.alpha : mode.rgb
            for e in 0..<count { values[e &* 4 &+ c] = UInt8(truncatingIfNeeded: bits.read(width)) }
        }
        let extra = mode.pBits == .none ? 0 : 1
        var p = 0
        for e in 0..<count {
            if mode.pBits == .endpoint || (mode.pBits == .pair && e & 1 == 0) { p = bits.read(1) }
            for c in 0..<channels {
                let width = (c == 3 ? mode.alpha : mode.rgb) &+ extra
                let value = (Int(values[e &* 4 &+ c]) &<< extra) | p
                values[e &* 4 &+ c] = UInt8(truncatingIfNeeded: (value &<< (8 &- width)) | (value &>> (2 &* width &- 8)))
            }
        }
        return values
    }

    static func decode(_ bytes: [UInt8], at offset: Int, into pixels: inout [UInt32], start: Int, stride: Int) -> Bool {
        guard offset >= 0, offset <= bytes.count - 16 else { return false }
        let index = bytes[offset].trailingZeroBitCount
        guard index < modes.count else { return false }
        var bits = Bits(lo: loadU64(bytes, offset), hi: loadU64(bytes, offset &+ 8), pos: index &+ 1)
        let mode = modes[index]
        let partition: Partition
        switch mode.subsets {
        case 2: partition = two[bits.read(mode.partition)]
        case 3: partition = three[bits.read(mode.partition)]
        default: partition = (0, 1)
        }
        let rotation = mode.secondary == 0 ? 0 : bits.read(2)
        let swapWeights = index == 4 && bits.read(1) != 0
        let colors = endpoints(mode, &bits)
        if mode.secondary == 0 {
            let primary = mode.primary
            let anchors = Int(partition.anchors)
            var subsets = partition.subsets
            var i = 0
            for y in 0..<4 {
                let line = start &+ y &* stride
                for x in 0..<4 {
                    let w = Int32(bits.weight(primary, anchor: anchors & (1 &<< i) != 0))
                    let base = Int(subsets & 3) &* 8
                    let a = SIMD4<Int32>(Int32(colors[base]), Int32(colors[base &+ 1]), Int32(colors[base &+ 2]), Int32(colors[base &+ 3]))
                    let b = SIMD4<Int32>(Int32(colors[base &+ 4]), Int32(colors[base &+ 5]), Int32(colors[base &+ 6]), Int32(colors[base &+ 7]))
                    pixels[line &+ x] = blend4(a, b, w)
                    subsets &>>= 2
                    i &+= 1
                }
            }
            return true
        }
        var channels = SIMD4(0, 1, 2, 3)
        if rotation != 0 {
            channels[rotation - 1] = 3
            channels[3] = rotation - 1
        }
        let a = SIMD4<Int32>(Int32(colors[0]), Int32(colors[1]), Int32(colors[2]), Int32(colors[3]))
        let b = SIMD4<Int32>(Int32(colors[4]), Int32(colors[5]), Int32(colors[6]), Int32(colors[7]))
        var primary = SIMD16<UInt8>()
        for i in 0..<16 { primary[i] = UInt8(truncatingIfNeeded: bits.weight(mode.primary, anchor: i == 0)) }
        var i = 0
        for y in 0..<4 {
            let line = start &+ y &* stride
            for x in 0..<4 {
                let first = Int32(primary[i])
                let second = Int32(bits.weight(mode.secondary, anchor: i == 0))
                let rgbW = swapWeights ? second : first
                let alphaW = swapWeights ? first : second
                let w = SIMD4<Int32>(rgbW, rgbW, rgbW, alphaW)
                let v = (a &* (64 &- w) &+ b &* w &+ 32) &>> 6
                let c0 = UInt32(truncatingIfNeeded: v[0]) &<< UInt32(channels[0] &* 8)
                let c1 = UInt32(truncatingIfNeeded: v[1]) &<< UInt32(channels[1] &* 8)
                let c2 = UInt32(truncatingIfNeeded: v[2]) &<< UInt32(channels[2] &* 8)
                let c3 = UInt32(truncatingIfNeeded: v[3]) &<< UInt32(channels[3] &* 8)
                pixels[line &+ x] = c0 | c1 | c2 | c3
                i &+= 1
            }
        }
        return true
    }
}
