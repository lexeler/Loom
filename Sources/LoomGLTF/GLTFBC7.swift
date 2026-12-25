enum GLTFBC7 {
    private struct Bits {
        var low: UInt64
        var high: UInt64

        @inline(__always)
        mutating func read(_ count: Int) -> UInt64 {
            let value = low & ((1 &<< UInt64(truncatingIfNeeded: count)) &- 1)
            skip(count)
            return value
        }

        @inline(__always)
        mutating func skip(_ count: Int) {
            let count = UInt64(truncatingIfNeeded: count)
            low = low &>> count | (high &<< 1) &<< (63 &- count)
            high &>>= count
        }
    }

    private struct Weights {
        private var indices: UInt64
        private let mask, spare, scale, width: UInt64

        @inline(__always)
        init(_ bits: inout Bits, width: Int, anchors: UInt16) {
            var anchors = anchors, indices = bits.low, count = 16 &* width
            while anchors != 0 {
                let place = UInt64(truncatingIfNeeded: (anchors.trailingZeroBitCount &+ 1) &* width &- 1), below = (1 as UInt64) &<< place &- 1
                indices = indices & below | (indices & ~below) &<< 1
                anchors &= anchors &- 1
                count &-= 1
            }
            bits.skip(count)
            self.indices = indices
            self.width = UInt64(truncatingIfNeeded: width)
            (mask, spare, scale) = width == 2 ? (3, 1, 21846) : width == 3 ? (7, 3, 9363) : (15, 7, 4370)
        }

        @inline(__always)
        mutating func next() -> UInt64 {
            let index = indices & mask
            indices &>>= width
            return ((index &<< 6 &+ spare) &* scale) &>> 16
        }
    }

    private struct Line {
        private let start: UInt64
        private let change: UInt64

        @inline(__always)
        init(from start: UInt64, to end: UInt64) {
            self.start = start &<< 6 &+ 0x0020_0020_0020_0020
            change = end &- start
        }

        @inline(__always)
        func color(_ weight: UInt64) -> UInt64 {
            ((start &+ change &* weight) &>> 6) & 0x00FF_00FF_00FF_00FF
        }

        @inline(__always)
        static func pixel(_ color: UInt64) -> UInt32 {
            UInt32(truncatingIfNeeded: color) | UInt32(truncatingIfNeeded: color &>> 32) &<< 8
        }
    }

    @inline(__always)
    private static func loadU64(_ bytes: [UInt8], _ at: Int) -> UInt64 {
        UInt64(bytes[at]) | UInt64(bytes[at &+ 1]) &<< 8 | UInt64(bytes[at &+ 2]) &<< 16 | UInt64(bytes[at &+ 3]) &<< 24 |
            UInt64(bytes[at &+ 4]) &<< 32 | UInt64(bytes[at &+ 5]) &<< 40 | UInt64(bytes[at &+ 6]) &<< 48 | UInt64(bytes[at &+ 7]) &<< 56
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

    private typealias Ends = SIMD8<UInt32>

    @inline(__always)
    private static func ends(_ bits: inout Bits, _ width: Int, _ count: Int) -> Ends {
        let field = UInt32(truncatingIfNeeded: bits.read(width &* count)), step = UInt32(truncatingIfNeeded: width)
        return (Ends(repeating: field) &>> (Ends(0, 1, 2, 3, 4, 5, 0, 0) &* step)) & (1 &<< step &- 1)
    }

    @inline(__always)
    private static func lines(_ mode: Mode, _ bits: inout Bits) -> (Line, Line, Line) {
        let count = mode.subsets &* 2
        var red = ends(&bits, mode.rgb, count), green = ends(&bits, mode.rgb, count), blue = ends(&bits, mode.rgb, count)
        var alpha = mode.alpha == 0 ? Ends(repeating: 255) : ends(&bits, mode.alpha, count)
        var last = Ends.zero, extra = 0
        if mode.pBits != .none {
            let field = Ends(repeating: UInt32(truncatingIfNeeded: bits.read(mode.pBits == .pair ? mode.subsets : count)))
            last = (field &>> (mode.pBits == .pair ? Ends(0, 0, 1, 1, 0, 0, 0, 0) : Ends(0, 1, 2, 3, 4, 5, 0, 0))) & 1
            extra = 1
        }
        @inline(__always)
        func whole(_ ends: Ends, _ width: Int) -> Ends {
            let value = ends &<< UInt32(truncatingIfNeeded: extra) | last, width = UInt32(truncatingIfNeeded: width &+ extra)
            return value &<< (8 &- width) | value &>> (2 &* width &- 8)
        }
        (red, green, blue) = (whole(red, mode.rgb), whole(green, mode.rgb), whole(blue, mode.rgb))
        if mode.alpha > 0 { alpha = whole(alpha, mode.alpha) }
        let even = red | blue &<< 16, odd = green | alpha &<< 16
        @inline(__always)
        func line(_ first: Int) -> Line {
            Line(from: UInt64(even[first]) | UInt64(odd[first]) &<< 32, to: UInt64(even[first &+ 1]) | UInt64(odd[first &+ 1]) &<< 32)
        }
        return (line(0), line(2), line(4))
    }

    static func decode(_ bytes: [UInt8], at offset: Int, into pixels: inout [UInt32], start: Int, stride: Int) -> Bool {
        guard offset >= 0, offset <= bytes.count - 16 else { return false }
        let index = bytes[offset].trailingZeroBitCount
        guard index < modes.count else { return false }
        var bits = Bits(low: loadU64(bytes, offset), high: loadU64(bytes, offset &+ 8))
        bits.skip(index &+ 1)
        let mode = modes[index]
        let partition: Partition
        switch mode.subsets {
        case 2: partition = two[Int(bits.read(mode.partition))]
        case 3: partition = three[Int(bits.read(mode.partition))]
        default: partition = (0, 1)
        }
        let rotation = mode.secondary == 0 ? 0 : UInt32(truncatingIfNeeded: bits.read(2))
        let swapsWeights = index == 4 && bits.read(1) != 0
        let lines = lines(mode, &bits)
        var primary = Weights(&bits, width: mode.primary, anchors: partition.anchors)
        if mode.secondary == 0 {
            var subsets = partition.subsets
            for y in 0..<4 {
                let row = start &+ y &* stride
                for x in 0..<4 {
                    let line = subsets & 3 == 0 ? lines.0 : subsets & 3 == 1 ? lines.1 : lines.2
                    pixels[row &+ x] = Line.pixel(line.color(primary.next()))
                    subsets &>>= 2
                }
            }
            return true
        }
        var secondary = Weights(&bits, width: mode.secondary, anchors: 1)
        if swapsWeights { swap(&primary, &secondary) }
        let turned = (rotation &+ 3) & 3 &* 8, alpha: UInt64 = 0xFFFF_0000_0000_0000
        for y in 0..<4 {
            let row = start &+ y &* stride
            for x in 0..<4 {
                let pixel = Line.pixel(lines.0.color(primary.next()) & ~alpha | lines.0.color(secondary.next()) & alpha)
                let change = (pixel &>> 24 ^ pixel &>> turned) & 255
                pixels[row &+ x] = pixel ^ (change &<< 24 | change &<< turned)
            }
        }
        return true
    }
}
