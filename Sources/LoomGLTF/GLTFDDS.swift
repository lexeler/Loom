struct GLTFDDS: GLTFBlockRows {
    static let identifier: [UInt8] = [0x44, 0x44, 0x53, 0x20]

    private enum Format {
        case bc1, bc2, bc3, bc4, bc5, bc7

        var size: Int { self == .bc1 || self == .bc4 ? 8 : 16 }

        init?(fourCC: String) {
            switch fourCC {
            case "DXT1": self = .bc1
            case "DXT3": self = .bc2
            case "DXT5": self = .bc3
            case "ATI1", "BC4U": self = .bc4
            case "ATI2", "BC5U": self = .bc5
            default: return nil
            }
        }

        init?(dxgi: Int) {
            switch dxgi {
            case 71, 72: self = .bc1
            case 74, 75: self = .bc2
            case 77, 78: self = .bc3
            case 80: self = .bc4
            case 83: self = .bc5
            case 98, 99: self = .bc7
            default: return nil
            }
        }
    }

    private let bytes: [UInt8]
    private let format: Format
    private let columns: Int
    private var offset: Int

    static func rgba(_ bytes: [UInt8], maxSourcePixels: Int, maxDimension: Int = .max, keepsAlpha: Bool = true) -> GLTFPNG.Image? {
        func word(_ at: Int) -> Int { GLTFWebP.number(bytes, at, 4) }
        guard bytes.count >= 128, bytes.starts(with: identifier), word(4) == 124,
              word(76) == 32, word(80) & 4 != 0, word(112) & 0x20FE00 == 0,
              word(8) & 0x800000 == 0, word(24) <= 1, maxDimension > 0 else { return nil }
        let width = word(16), height = word(12), levels = max(1, word(28))
        guard (1...16384).contains(width), (1...16384).contains(height),
              levels <= Int.bitWidth - max(width, height).leadingZeroBitCount else { return nil }
        let fourCC = String(decoding: bytes[84..<88], as: UTF8.self)
        let format: Format, opaque: Bool
        var cursor = 128
        if fourCC == "DX10" {
            guard bytes.count >= 148, word(132) == 3, word(136) & 4 == 0, word(140) == 1,
                  let dxgi = Format(dxgi: word(128)) else { return nil }
            let alpha = word(144) & 7
            guard alpha == 0 || alpha == 1 || alpha == 3 else { return nil }
            format = dxgi
            opaque = alpha == 3
            cursor += 20
        } else {
            guard let legacy = Format(fourCC: fourCC) else { return nil }
            format = legacy
            opaque = false
        }
        var selected = (width: width, height: height, start: cursor)
        for level in 0..<levels {
            let w = max(1, width >> level), h = max(1, height >> level)
            let length = ((w + 3) / 4) * ((h + 3) / 4) * format.size
            guard length <= bytes.count - cursor else { return nil }
            if max(w, h) >= maxDimension { selected = (w, h, cursor) }
            cursor += length
        }
        guard selected.width * selected.height <= maxSourcePixels else { return nil }
        let blocks = Self(bytes: bytes, format: format, columns: (selected.width + 3) / 4, offset: selected.start)
        return blocks.image(width: selected.width, height: selected.height, maxDimension: maxDimension, keepsAlpha: keepsAlpha && !opaque)
    }

    mutating func next(_ pixels: inout [UInt32]) -> Bool {
        let stride = columns * 4
        guard bytes.count - offset >= columns * format.size, pixels.count >= stride * 4 else { return false }
        for column in 0..<columns {
            let start = column * 4
            switch format {
            case .bc7:
                guard GLTFBC7.decode(bytes, at: offset, into: &pixels, start: start, stride: stride) else { return false }
            case .bc4:
                let rRamp = Self.channelRamp(bytes, at: offset)
                var rIdx = Self.read6(bytes, offset &+ 2)
                for y in 0..<4 {
                    let line = start &+ y &* stride
                    pixels[line] = rRamp[Int(rIdx & 7)] | 0xFF00_0000; rIdx &>>= 3
                    pixels[line &+ 1] = rRamp[Int(rIdx & 7)] | 0xFF00_0000; rIdx &>>= 3
                    pixels[line &+ 2] = rRamp[Int(rIdx & 7)] | 0xFF00_0000; rIdx &>>= 3
                    pixels[line &+ 3] = rRamp[Int(rIdx & 7)] | 0xFF00_0000; rIdx &>>= 3
                }
            case .bc5:
                let rRamp = Self.channelRamp(bytes, at: offset)
                let gRamp = Self.channelRamp(bytes, at: offset &+ 8)
                var rIdx = Self.read6(bytes, offset &+ 2)
                var gIdx = Self.read6(bytes, offset &+ 10)
                for y in 0..<4 {
                    let line = start &+ y &* stride
                    pixels[line] = rRamp[Int(rIdx & 7)] | gRamp[Int(gIdx & 7)] &<< 8 | 0xFF00_0000; rIdx &>>= 3; gIdx &>>= 3
                    pixels[line &+ 1] = rRamp[Int(rIdx & 7)] | gRamp[Int(gIdx & 7)] &<< 8 | 0xFF00_0000; rIdx &>>= 3; gIdx &>>= 3
                    pixels[line &+ 2] = rRamp[Int(rIdx & 7)] | gRamp[Int(gIdx & 7)] &<< 8 | 0xFF00_0000; rIdx &>>= 3; gIdx &>>= 3
                    pixels[line &+ 3] = rRamp[Int(rIdx & 7)] | gRamp[Int(gIdx & 7)] &<< 8 | 0xFF00_0000; rIdx &>>= 3; gIdx &>>= 3
                }
            case .bc1:
                let palette = Self.colors(bytes, at: offset, isBC1: true)
                var idx = Self.read4(bytes, offset &+ 4)
                for y in 0..<4 {
                    let line = start &+ y &* stride
                    pixels[line] = palette[Int(idx & 3)]; idx &>>= 2
                    pixels[line &+ 1] = palette[Int(idx & 3)]; idx &>>= 2
                    pixels[line &+ 2] = palette[Int(idx & 3)]; idx &>>= 2
                    pixels[line &+ 3] = palette[Int(idx & 3)]; idx &>>= 2
                }
            case .bc2:
                let palette = Self.colors(bytes, at: offset &+ 8, isBC1: false)
                var idx = Self.read4(bytes, offset &+ 12)
                for y in 0..<4 {
                    let line = start &+ y &* stride
                    let a01 = UInt32(bytes[offset &+ y &* 2])
                    let a23 = UInt32(bytes[offset &+ y &* 2 &+ 1])
                    pixels[line] = (palette[Int(idx & 3)] & 0x00FF_FFFF) | ((a01 & 15) &* 17) &<< 24; idx &>>= 2
                    pixels[line &+ 1] = (palette[Int(idx & 3)] & 0x00FF_FFFF) | ((a01 &>> 4) &* 17) &<< 24; idx &>>= 2
                    pixels[line &+ 2] = (palette[Int(idx & 3)] & 0x00FF_FFFF) | ((a23 & 15) &* 17) &<< 24; idx &>>= 2
                    pixels[line &+ 3] = (palette[Int(idx & 3)] & 0x00FF_FFFF) | ((a23 &>> 4) &* 17) &<< 24; idx &>>= 2
                }
            case .bc3:
                let aRamp = Self.channelRamp(bytes, at: offset)
                var aIdx = Self.read6(bytes, offset &+ 2)
                let palette = Self.colors(bytes, at: offset &+ 8, isBC1: false)
                var idx = Self.read4(bytes, offset &+ 12)
                for y in 0..<4 {
                    let line = start &+ y &* stride
                    pixels[line] = (palette[Int(idx & 3)] & 0x00FF_FFFF) | aRamp[Int(aIdx & 7)] &<< 24; idx &>>= 2; aIdx &>>= 3
                    pixels[line &+ 1] = (palette[Int(idx & 3)] & 0x00FF_FFFF) | aRamp[Int(aIdx & 7)] &<< 24; idx &>>= 2; aIdx &>>= 3
                    pixels[line &+ 2] = (palette[Int(idx & 3)] & 0x00FF_FFFF) | aRamp[Int(aIdx & 7)] &<< 24; idx &>>= 2; aIdx &>>= 3
                    pixels[line &+ 3] = (palette[Int(idx & 3)] & 0x00FF_FFFF) | aRamp[Int(aIdx & 7)] &<< 24; idx &>>= 2; aIdx &>>= 3
                }
            }
            offset += format.size
        }
        return true
    }

    @inline(__always)
    private static func div3(_ value: UInt32) -> UInt32 {
        (value &* 43691) &>> 17
    }

    @inline(__always)
    private static func read4(_ bytes: [UInt8], _ start: Int) -> UInt32 {
        UInt32(bytes[start]) | UInt32(bytes[start &+ 1]) &<< 8 | UInt32(bytes[start &+ 2]) &<< 16 | UInt32(bytes[start &+ 3]) &<< 24
    }

    @inline(__always)
    private static func read6(_ bytes: [UInt8], _ start: Int) -> UInt64 {
        UInt64(bytes[start]) | UInt64(bytes[start &+ 1]) &<< 8 | UInt64(bytes[start &+ 2]) &<< 16 |
            UInt64(bytes[start &+ 3]) &<< 24 | UInt64(bytes[start &+ 4]) &<< 32 | UInt64(bytes[start &+ 5]) &<< 40
    }

    @inline(__always)
    private static func colors(_ bytes: [UInt8], at start: Int, isBC1: Bool) -> SIMD4<UInt32> {
        let a = UInt32(bytes[start]) | UInt32(bytes[start &+ 1]) &<< 8
        let b = UInt32(bytes[start &+ 2]) | UInt32(bytes[start &+ 3]) &<< 8
        let r0 = a &>> 11, g0 = (a &>> 5) & 63, b0 = a & 31
        let r1 = b &>> 11, g1 = (b &>> 5) & 63, b1 = b & 31
        let rx = (r0 &<< 3) | (r0 &>> 2), gx = (g0 &<< 2) | (g0 &>> 4), bx = (b0 &<< 3) | (b0 &>> 2)
        let ry = (r1 &<< 3) | (r1 &>> 2), gy = (g1 &<< 2) | (g1 &>> 4), by = (b1 &<< 3) | (b1 &>> 2)
        let p0 = 0xFF00_0000 | rx | gx &<< 8 | bx &<< 16
        let p1 = 0xFF00_0000 | ry | gy &<< 8 | by &<< 16
        if isBC1 && a <= b {
            let p2 = 0xFF00_0000 | ((rx &+ ry) &>> 1) | ((gx &+ gy) &>> 1) &<< 8 | ((bx &+ by) &>> 1) &<< 16
            return SIMD4(p0, p1, p2, 0)
        }
        let p2 = 0xFF00_0000 | div3(2 &* rx &+ ry) | div3(2 &* gx &+ gy) &<< 8 | div3(2 &* bx &+ by) &<< 16
        let p3 = 0xFF00_0000 | div3(rx &+ 2 &* ry) | div3(gx &+ 2 &* gy) &<< 8 | div3(bx &+ 2 &* by) &<< 16
        return SIMD4(p0, p1, p2, p3)
    }

    @inline(__always)
    private static func channelRamp(_ bytes: [UInt8], at start: Int) -> SIMD8<UInt32> {
        let a = UInt32(bytes[start]), b = UInt32(bytes[start &+ 1])
        if a > b {
            return SIMD8(a, b, (6 &* a &+ b) / 7, (5 &* a &+ 2 &* b) / 7, (4 &* a &+ 3 &* b) / 7, (3 &* a &+ 4 &* b) / 7, (2 &* a &+ 5 &* b) / 7, (a &+ 6 &* b) / 7)
        }
        return SIMD8(a, b, (4 &* a &+ b) / 5, (3 &* a &+ 2 &* b) / 5, (2 &* a &+ 3 &* b) / 5, (a &+ 4 &* b) / 5, 0, 255)
    }
}
