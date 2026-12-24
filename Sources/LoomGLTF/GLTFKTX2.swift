import LoomWireBytes

protocol GLTFBlockRows {
    mutating func next(_ pixels: inout [UInt32]) -> Bool
}

struct GLTFKTX2 {
    static let identifier: [UInt8] = [0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB, 0x0D, 0x0A, 0x1A, 0x0A]
    private static let header = 80
    private static let levelEntry = 24
    private static let descriptor = 24
    private static let sample = 16
    private static let largestSide = 16384

    private struct Level {
        let data: Range<Int>
        let width: Int
        let height: Int
        let length: Int

        var columns: Int { (width + 3) / 4 }
        var rows: Int { (height + 3) / 4 }
    }

    private let bytes: [UInt8]
    private let level: Level
    private let levelIndex: Int
    private let levelCount: Int
    private let scheme: Int
    private let model: UInt8
    private let channels: [UInt8]

    static func rgba(_ bytes: [UInt8], maxSourcePixels: Int, maxDimension: Int = .max, keepsAlpha: Bool = true) -> GLTFPNG.Image? {
        guard let file = GLTFKTX2(bytes, maxDimension: maxDimension), file.level.width * file.level.height <= maxSourcePixels else { return nil }
        switch (file.model, file.scheme) {
        case (163, 1):
            guard let slices = file.slices() else { return nil }
            return slices.image(width: file.level.width, height: file.level.height, swapsAlpha: file.channels == [3, 4], maxDimension: maxDimension, keepsAlpha: keepsAlpha)
        case (166, 0), (166, 2):
            let packed = bytes[file.level.data], length = file.level.columns * file.level.rows * GLTFUASTC.blockSize
            guard file.level.length == length, let data = file.scheme == 0 ? packed : LoomZstandard.frames(packed, expected: length)?[...],
                  let blocks = GLTFUASTC(data, columns: file.level.columns, rows: file.level.rows) else { return nil }
            return blocks.image(width: file.level.width, height: file.level.height, swapsAlpha: file.channels == [5], maxDimension: maxDimension, keepsAlpha: keepsAlpha)
        default: return nil
        }
    }

    private init?(_ bytes: [UInt8], maxDimension: Int) {
        guard bytes.count >= Self.header, bytes.starts(with: Self.identifier) else { return nil }
        func word(_ index: Int) -> Int { GLTFWebP.number(bytes, index, 4) }
        func range(_ index: Int) -> Range<Int>? {
            guard bytes[(index + 4)..<(index + 8)].allSatisfy({ $0 == 0 }), bytes[(index + 12)..<(index + 16)].allSatisfy({ $0 == 0 }) else { return nil }
            return Self.range(word(index), word(index + 8), within: bytes.count)
        }
        let width = word(20), height = word(24), count = max(1, word(40))
        guard word(12) == 0, (1...Self.largestSide).contains(width), (1...Self.largestSide).contains(height), word(28) == 0, word(32) <= 1, word(36) == 1,
              count <= Int.bitWidth - max(width, height).leadingZeroBitCount, bytes.count - Self.header >= count * Self.levelEntry,
              let description = Self.range(word(48), word(52), within: bytes.count), description.count >= 4 + Self.descriptor + Self.sample else { return nil }
        let block = description.lowerBound + 4, size = GLTFWebP.number(bytes, block + 6, 2)
        guard word(block) == 0, size >= Self.descriptor + Self.sample, size <= description.count - 4 else { return nil }
        func side(_ whole: Int, _ level: Int) -> Int { max(1, whole >> level) }
        var chosen = 0
        while chosen + 1 < count, max(side(width, chosen + 1), side(height, chosen + 1)) >= maxDimension { chosen += 1 }
        let entry = Self.header + chosen * Self.levelEntry
        guard let data = range(entry), bytes[(entry + 20)..<(entry + 24)].allSatisfy({ $0 == 0 }) else { return nil }
        self.bytes = bytes
        level = Level(data: data, width: side(width, chosen), height: side(height, chosen), length: word(entry + 16))
        (levelIndex, levelCount, scheme, model) = (chosen, count, word(44), bytes[block + 8])
        channels = (0..<((size - Self.descriptor) / Self.sample)).map { bytes[block + Self.descriptor + $0 * Self.sample + 3] & 15 }
    }

    static func range(_ start: Int, _ count: Int, within end: Int) -> Range<Int>? {
        start <= end && count <= end - start ? start..<(start + count) : nil
    }

    private func slices() -> GLTFETC1S? {
        let index = 64
        guard channels.count <= 2, bytes[(index + 4)..<(index + 8)].allSatisfy({ $0 == 0 }), bytes[(index + 12)..<(index + 16)].allSatisfy({ $0 == 0 }),
              let shared = Self.range(GLTFWebP.number(bytes, index, 4), GLTFWebP.number(bytes, index + 8, 4), within: bytes.count) else { return nil }
        return GLTFETC1S(bytes, shared: shared, level: level.data, image: levelIndex, images: levelCount, hasAlpha: channels.count == 2, columns: level.columns)
    }
}

extension GLTFBlockRows {
    func image(width: Int, height: Int, swapsAlpha: Bool = false, maxDimension: Int, keepsAlpha: Bool) -> GLTFPNG.Image? {
        var source = self, isIntact = true, drawn = -1
        let stride = (width + 3) / 4 * 4
        var strip = [UInt32](repeating: 0, count: stride * 4)
        let image = GLTFPNG.Image.render(width: width, height: height, maxDimension: maxDimension) { y, pixels, start in
            if y / 4 != drawn {
                drawn = y / 4
                isIntact = isIntact && source.next(&strip)
            }
            guard isIntact else { return }
            let row = y % 4 * stride, line = strip[row..<row + width]
            if swapsAlpha {
                Self.write(line, to: &pixels, at: start) { $0 & 255 | $0 &>> 16 & 0xFF00 | 0xFF00_0000 }
            } else if keepsAlpha {
                Self.write(line, to: &pixels, at: start, Self.premultiplied)
            } else {
                Self.write(line, to: &pixels, at: start) { $0 | 0xFF00_0000 }
            }
        }
        return isIntact ? image : nil
    }

    @inline(__always)
    private static func premultiplied(_ color: UInt32) -> UInt32 {
        let alpha = color &>> 24
        let redBlue = (color & 0xFF_00FF) &* alpha &+ 0x7F_007F, green = (color &>> 8 & 255) &* alpha &+ 127
        let mixed = (redBlue &+ 0x1_0001 &+ (redBlue &>> 8 & 0xFF_00FF)) &>> 8 & 0xFF_00FF
        return mixed | (green &+ 1 &+ green &>> 8) & 0xFF00 | alpha &<< 24
    }

    @inline(__always)
    private static func write(_ line: ArraySlice<UInt32>, to pixels: inout [UInt8], at start: Int, _ change: (UInt32) -> UInt32) {
        precondition(start >= 0 && start <= pixels.count - line.count * 4)
        var target = start
        for source in line {
            let color = change(source)
            pixels[target] = UInt8(truncatingIfNeeded: color)
            pixels[target &+ 1] = UInt8(truncatingIfNeeded: color &>> 8)
            pixels[target &+ 2] = UInt8(truncatingIfNeeded: color &>> 16)
            pixels[target &+ 3] = UInt8(truncatingIfNeeded: color &>> 24)
            target &+= 4
        }
    }
}
