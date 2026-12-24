import LoomWireBytes

struct GLTFPNG {
    struct Image {
        var width: Int
        var height: Int
        var pixels: [UInt8]
    }

    private static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    private static let header: UInt32 = 0x4948_4452
    private static let palette: UInt32 = 0x504C_5445
    private static let transparency: UInt32 = 0x7452_4E53
    private static let data: UInt32 = 0x4944_4154
    private static let end: UInt32 = 0x4945_4E44
    private typealias Pass = (x: Int, y: Int, stepX: Int, stepY: Int)
    private static let wholeImage: [Pass] = [(x: 0, y: 0, stepX: 1, stepY: 1)]
    private static let interlacedPasses = [(x: 0, y: 0, stepX: 8, stepY: 8), (x: 4, y: 0, stepX: 8, stepY: 8), (x: 0, y: 4, stepX: 4, stepY: 8),
                                           (x: 2, y: 0, stepX: 4, stepY: 4), (x: 0, y: 2, stepX: 2, stepY: 4), (x: 1, y: 0, stepX: 2, stepY: 2),
                                           (x: 0, y: 1, stepX: 1, stepY: 2)]

    private let width: Int
    private let height: Int
    private let depth: Int
    private let kind: Int
    private let channels: Int
    private let isInterlaced: Bool
    private let keepsAlpha: Bool
    private var colors: [UInt8] = []
    private var clear: [UInt8] = []

    static func rgba(_ bytes: [UInt8], maxSourcePixels: Int, maxDimension: Int = .max, keepsAlpha: Bool = true) -> Image? {
        guard bytes.count > 33, bytes.starts(with: signature), number(bytes, 8) == 13, number(bytes, 12) == header,
              var png = GLTFPNG(header: bytes[16..<29], maxSourcePixels: maxSourcePixels, keepsAlpha: keepsAlpha) else { return nil }
        var compressed: [UInt8] = []
        var cursor = 8
        var isFinished = false
        while !isFinished {
            guard bytes.count - cursor >= 12 else { return nil }
            let count = Int(number(bytes, cursor))
            guard count <= bytes.count - cursor - 12 else { return nil }
            let type = number(bytes, cursor + 4)
            let body = cursor + 8
            let isIntact = LoomInflater.crc32(bytes, (cursor + 4)..<(body + count)) == number(bytes, body + count)
            let isOptional = type & 0x2000_0000 != 0
            cursor = body + count + 4
            guard isIntact else {
                if isOptional { continue }
                return nil
            }
            switch type {
            case header:
                guard body == 16 else { return nil }
            case palette:
                guard count % 3 == 0, count > 0, count <= 768, png.colors.isEmpty else { return nil }
                png.colors = Array(bytes[body..<(body + count)])
            case transparency:
                png.clear = Array(bytes[body..<(body + count)])
            case data:
                compressed += bytes[body..<(body + count)]
            case end:
                isFinished = true
            default:
                guard isOptional else { return nil }
            }
        }
        return png.decode(compressed, maxDimension: maxDimension)
    }

    private init?(header: ArraySlice<UInt8>, maxSourcePixels: Int, keepsAlpha: Bool) {
        let bytes = Array(header)
        let width = Int(Self.number(bytes, 0))
        let height = Int(Self.number(bytes, 4))
        let depths = [0: [1, 2, 4, 8, 16], 2: [8, 16], 3: [1, 2, 4, 8], 4: [8, 16], 6: [8, 16]]
        guard width >= 1, height >= 1, width <= 16384, height <= 16384, width * height <= maxSourcePixels,
              depths[Int(bytes[9])]?.contains(Int(bytes[8])) == true, bytes[10] == 0, bytes[11] == 0, bytes[12] <= 1 else { return nil }
        self.width = width
        self.height = height
        depth = Int(bytes[8])
        kind = Int(bytes[9])
        channels = [1, 0, 3, 1, 2, 0, 4][Int(bytes[9])]
        isInterlaced = bytes[12] == 1
        self.keepsAlpha = keepsAlpha
    }

    private static func number(_ bytes: [UInt8], _ index: Int) -> UInt32 {
        UInt32(bytes[index]) << 24 | UInt32(bytes[index + 1]) << 16 | UInt32(bytes[index + 2]) << 8 | UInt32(bytes[index + 3])
    }

    private func decode(_ compressed: [UInt8], maxDimension: Int) -> Image? {
        guard kind != 3 || !colors.isEmpty else { return nil }
        let bits = channels * depth
        var size = 0
        let passes = (isInterlaced ? Self.interlacedPasses : Self.wholeImage).compactMap { pass -> (pass: Pass, columns: Int, rows: Int, stride: Int, start: Int)? in
            let columns = (width - pass.x + pass.stepX - 1) / pass.stepX
            let rows = (height - pass.y + pass.stepY - 1) / pass.stepY
            guard columns > 0, rows > 0 else { return nil }
            let stride = (columns * bits + 7) / 8 + 1
            let start = size
            size += rows * stride
            return (pass, columns, rows, stride, start)
        }
        guard var raw = LoomInflater.zlib(compressed, expected: size) else { return nil }
        for (_, _, rows, stride, start) in passes {
            for row in 0..<rows {
                guard Self.unfilter(&raw, at: start + row * stride, count: stride - 1, distance: max(1, bits / 8), hasRowAbove: row > 0) else { return nil }
            }
        }
        var table: [UInt32] = []
        if kind == 0 || kind == 3, depth <= 8 {
            for value in 0..<(1 << depth) { table.append(color(value)) }
        }
        return Image.render(width: width, height: height, maxDimension: maxDimension) { [raw, table] y, pixels, offset in
            for (pass, columns, _, stride, start) in passes where y >= pass.y && (y - pass.y) % pass.stepY == 0 {
                let row = start + (y - pass.y) / pass.stepY * stride + 1
                if depth == 8 && pass.stepX == 1 && (kind == 6 || (kind == 2 && clear.isEmpty)) {
                    if kind == 2 {
                        precondition(row >= 0 && row + columns * 3 <= raw.count)
                        for column in 0..<columns {
                            let source = row &+ column &* 3
                            put(Self.joined(Int(raw[source]), Int(raw[source &+ 1]), Int(raw[source &+ 2]), 255), &pixels, offset + column * 4)
                        }
                    } else {
                        precondition(row >= 0 && row + columns * 4 <= raw.count)
                        for column in 0..<columns {
                            let source = row &+ column &* 4
                            store(Int(raw[source]), Int(raw[source &+ 1]), Int(raw[source &+ 2]), Int(raw[source &+ 3]), &pixels, offset + column * 4)
                        }
                    }
                    continue
                }
                if !table.isEmpty {
                    for column in 0..<columns {
                        put(table[sample(raw, row, column)], &pixels, offset + (pass.x + column * pass.stepX) * 4)
                    }
                    continue
                }
                for column in 0..<columns {
                    write(raw, row: row, column: column, to: &pixels, at: offset + (pass.x + column * pass.stepX) * 4)
                }
            }
        }
    }

    @inline(__always)
    private static func abs4(_ value: SIMD4<Int32>) -> SIMD4<Int32> {
        let sign = value &>> 31
        return (value ^ sign) &- sign
    }

    @inline(__always)
    private static func paeth4(_ left: SIMD4<Int32>, _ above: SIMD4<Int32>, _ corner: SIMD4<Int32>) -> SIMD4<Int32> {
        let toLeft = abs4(above &- corner)
        let toAbove = abs4(left &- corner)
        let toCorner = abs4(left &+ above &- (corner &<< 1))
        let pickLeft = (toLeft .<= toAbove) .& (toLeft .<= toCorner)
        let pickAbove = toAbove .<= toCorner
        return corner.replacing(with: above, where: pickAbove).replacing(with: left, where: pickLeft)
    }

    @inline(__always)
    private static func paeth(_ left: Int, _ above: Int, _ corner: Int) -> UInt8 {
        let toLeft = abs(above - corner), toAbove = abs(left - corner), toCorner = abs(left + above - 2 * corner)
        return UInt8(truncatingIfNeeded: toLeft <= toAbove && toLeft <= toCorner ? left : (toAbove <= toCorner ? above : corner))
    }

    private static func unfilter(_ raw: inout [UInt8], at start: Int, count: Int, distance: Int, hasRowAbove: Bool) -> Bool {
        let filter = raw[start], row = start + 1, end = row + count, back = count + 1
        guard filter <= 4 else { return false }
        if filter == 0 || filter == 2 && !hasRowAbove { return true }
        if filter == 2 {
            for index in row..<end { raw[index] = raw[index] &+ raw[index - back] }
            return true
        }
        let head = min(end, row + distance)
        if hasRowAbove, filter > 2 {
            for index in row..<head { raw[index] = raw[index] &+ (filter == 3 ? raw[index - back] &>> 1 : raw[index - back]) }
        }
        if filter == 1 || filter == 4 && !hasRowAbove {
            for index in head..<end { raw[index] = raw[index] &+ raw[index - distance] }
        } else if filter == 3 {
            if hasRowAbove {
                for index in head..<end {
                    raw[index] = raw[index] &+ UInt8(truncatingIfNeeded: (Int(raw[index &- distance]) &+ Int(raw[index &- back])) &>> 1)
                }
            } else {
                for index in head..<end {
                    raw[index] = raw[index] &+ (raw[index &- distance] &>> 1)
                }
            }
        } else if distance == 4, head < end {
            var left = SIMD4<Int32>(Int32(raw[row]), Int32(raw[row &+ 1]), Int32(raw[row &+ 2]), Int32(raw[row &+ 3]))
            let cornerStart = row &- back
            var corner = SIMD4<Int32>(Int32(raw[cornerStart]), Int32(raw[cornerStart &+ 1]), Int32(raw[cornerStart &+ 2]), Int32(raw[cornerStart &+ 3]))
            var index = head
            while index &+ 3 < end {
                let up = index &- back
                let above = SIMD4<Int32>(Int32(raw[up]), Int32(raw[up &+ 1]), Int32(raw[up &+ 2]), Int32(raw[up &+ 3]))
                let cur = SIMD4<Int32>(Int32(raw[index]), Int32(raw[index &+ 1]), Int32(raw[index &+ 2]), Int32(raw[index &+ 3]))
                left = (cur &+ paeth4(left, above, corner)) & 0xFF
                raw[index] = UInt8(truncatingIfNeeded: left[0])
                raw[index &+ 1] = UInt8(truncatingIfNeeded: left[1])
                raw[index &+ 2] = UInt8(truncatingIfNeeded: left[2])
                raw[index &+ 3] = UInt8(truncatingIfNeeded: left[3])
                corner = above
                index &+= 4
            }
            while index < end {
                raw[index] = raw[index] &+ paeth(Int(raw[index &- 4]), Int(raw[index &- back]), Int(raw[index &- 4 &- back]))
                index &+= 1
            }
        } else if distance == 3, head < end {
            var left = SIMD4<Int32>(Int32(raw[row]), Int32(raw[row &+ 1]), Int32(raw[row &+ 2]), 0)
            let cornerStart = row &- back
            var corner = SIMD4<Int32>(Int32(raw[cornerStart]), Int32(raw[cornerStart &+ 1]), Int32(raw[cornerStart &+ 2]), 0)
            var index = head
            while index &+ 2 < end {
                let up = index &- back
                let above = SIMD4<Int32>(Int32(raw[up]), Int32(raw[up &+ 1]), Int32(raw[up &+ 2]), 0)
                let cur = SIMD4<Int32>(Int32(raw[index]), Int32(raw[index &+ 1]), Int32(raw[index &+ 2]), 0)
                left = (cur &+ paeth4(left, above, corner)) & 0xFF
                raw[index] = UInt8(truncatingIfNeeded: left[0])
                raw[index &+ 1] = UInt8(truncatingIfNeeded: left[1])
                raw[index &+ 2] = UInt8(truncatingIfNeeded: left[2])
                corner = above
                index &+= 3
            }
            while index < end {
                raw[index] = raw[index] &+ paeth(Int(raw[index &- 3]), Int(raw[index &- back]), Int(raw[index &- 3 &- back]))
                index &+= 1
            }
        } else {
            for channel in 0..<distance {
                var index = head + channel
                guard index < end else { break }
                var left = Int(raw[index - distance]), corner = Int(raw[index - distance - back])
                while index < end {
                    let above = Int(raw[index - back])
                    left = Int(raw[index] &+ paeth(left, above, corner))
                    raw[index] = UInt8(truncatingIfNeeded: left)
                    corner = above
                    index += distance
                }
            }
        }
        return true
    }

    private func sample(_ raw: [UInt8], _ row: Int, _ index: Int) -> Int {
        switch depth {
        case 8: return Int(raw[row + index])
        case 16: return Int(raw[row + index * 2]) << 8 | Int(raw[row + index * 2 + 1])
        default:
            let bit = index * depth
            return Int(raw[row + bit / 8]) >> (8 - depth - bit % 8) & ((1 << depth) - 1)
        }
    }

    private func isClear(_ values: Int...) -> Bool {
        clear.count == values.count * 2 && values.indices.allSatisfy { Int(clear[$0 * 2]) << 8 | Int(clear[$0 * 2 + 1]) == values[$0] }
    }

    private func byte(_ value: Int) -> Int {
        let top = (1 << depth) - 1
        return depth == 8 ? value : (value * 255 + top / 2) / top
    }

    private func color(_ value: Int) -> UInt32 {
        guard kind == 3 else {
            let gray = byte(value)
            return packed(gray, gray, gray, !clear.isEmpty && isClear(value) ? 0 : 255)
        }
        guard value * 3 + 2 < colors.count else { return packed(0, 0, 0, 255) }
        return packed(Int(colors[value * 3]), Int(colors[value * 3 + 1]), Int(colors[value * 3 + 2]), value < clear.count ? Int(clear[value]) : 255)
    }

    private func write(_ raw: [UInt8], row: Int, column: Int, to pixels: inout [UInt8], at target: Int) {
        let first = sample(raw, row, column * channels)
        switch kind {
        case 0:
            put(color(first), &pixels, target)
        case 4:
            let gray = byte(first)
            store(gray, gray, gray, byte(sample(raw, row, column * 2 + 1)), &pixels, target)
        default:
            let green = sample(raw, row, column * channels + 1)
            let blue = sample(raw, row, column * channels + 2)
            let alpha = kind == 6 ? byte(sample(raw, row, column * 4 + 3)) : (!clear.isEmpty && isClear(first, green, blue) ? 0 : 255)
            store(byte(first), byte(green), byte(blue), alpha, &pixels, target)
        }
    }

    @inline(__always)
    private func packed(_ red: Int, _ green: Int, _ blue: Int, _ alpha: Int) -> UInt32 {
        guard keepsAlpha, alpha < 255 else { return Self.joined(red, green, blue, 255) }
        return Self.joined((red * alpha + 127) / 255, (green * alpha + 127) / 255, (blue * alpha + 127) / 255, alpha)
    }

    @inline(__always)
    private static func joined(_ red: Int, _ green: Int, _ blue: Int, _ alpha: Int) -> UInt32 {
        UInt32(truncatingIfNeeded: red | (green << 8) | (blue << 16) | (alpha << 24))
    }

    @inline(__always)
    private func store(_ red: Int, _ green: Int, _ blue: Int, _ alpha: Int, _ pixels: inout [UInt8], _ target: Int) {
        put(packed(red, green, blue, alpha), &pixels, target)
    }

    @inline(__always)
    private func put(_ color: UInt32, _ pixels: inout [UInt8], _ target: Int) {
        precondition(target >= 0 && target < pixels.count - 3)
        for index in 0..<4 { pixels[target &+ index] = UInt8(truncatingIfNeeded: color &>> UInt32(index &* 8)) }
    }
}

extension GLTFPNG.Image {
    static func render(width: Int, height: Int, maxDimension: Int, row draw: (Int, inout [UInt8], Int) -> Void) -> Self {
        guard maxDimension >= 1, max(width, height) > maxDimension else {
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            for y in 0..<height { draw(y, &pixels, y * width * 4) }
            return Self(width: width, height: height, pixels: pixels)
        }
        var pixels = [UInt8](repeating: 0, count: width * 4)
        var current = -1
        let scale = Double(maxDimension) / Double(max(width, height))
        let outWidth = max(1, Int((Double(width) * scale).rounded()))
        let outHeight = max(1, Int((Double(height) * scale).rounded()))
        let (colStarts, colSources, colWeights) = Self.flatShares(width, outWidth)
        let rows = Self.shares(height, outHeight)
        var output = [UInt8](repeating: 0, count: outWidth * outHeight * 4)
        var line = [SIMD4<Float>](repeating: .zero, count: outWidth)
        var outOffset = 0
        for row in rows {
            for index in 0..<outWidth { line[index] = .zero }
            for (y, hWeight) in row {
                if current != y {
                    draw(y, &pixels, 0)
                    current = y
                }
                for x in 0..<outWidth {
                    var rowSum = SIMD4<Float>.zero
                    var k = colStarts[x]
                    let end = colStarts[x &+ 1]
                    while k < end {
                        let source = colSources[k]
                        let pixel = SIMD4<Float>(
                            Float(pixels[source]),
                            Float(pixels[source &+ 1]),
                            Float(pixels[source &+ 2]),
                            Float(pixels[source &+ 3])
                        )
                        rowSum += pixel * colWeights[k]
                        k &+= 1
                    }
                    line[x] += rowSum * hWeight
                }
            }
            for x in 0..<outWidth {
                let sum = line[x]
                let w0 = Int(sum[0]), l0 = sum[0] - Float(w0) >= 0.5 ? w0 &+ 1 : w0
                let w1 = Int(sum[1]), l1 = sum[1] - Float(w1) >= 0.5 ? w1 &+ 1 : w1
                let w2 = Int(sum[2]), l2 = sum[2] - Float(w2) >= 0.5 ? w2 &+ 1 : w2
                let w3 = Int(sum[3]), l3 = sum[3] - Float(w3) >= 0.5 ? w3 &+ 1 : w3
                output[outOffset] = UInt8(min(255, max(0, l0)))
                output[outOffset &+ 1] = UInt8(min(255, max(0, l1)))
                output[outOffset &+ 2] = UInt8(min(255, max(0, l2)))
                output[outOffset &+ 3] = UInt8(min(255, max(0, l3)))
                outOffset &+= 4
            }
        }
        return Self(width: outWidth, height: outHeight, pixels: output)
    }

    private static func flatShares(_ source: Int, _ target: Int) -> ([Int], [Int], [Float]) {
        let step = Double(source) / Double(target)
        var starts = [Int](repeating: 0, count: target + 1)
        var sources: [Int] = []
        var weights: [Float] = []
        sources.reserveCapacity(source + target)
        weights.reserveCapacity(source + target)
        for index in 0..<target {
            starts[index] = sources.count
            let from = Double(index) * step
            let to = min(Double(source), Double(index + 1) * step)
            let upper = max(Int(from) + 1, min(source, Int(to.rounded(.up))))
            for place in Int(from)..<upper {
                sources.append(place &* 4)
                weights.append(Float((min(to, Double(place + 1)) - max(from, Double(place))) / step))
            }
        }
        starts[target] = sources.count
        return (starts, sources, weights)
    }

    private static func shares(_ source: Int, _ target: Int) -> [[(Int, Float)]] {
        let step = Double(source) / Double(target)
        return (0..<target).map { index in
            let from = Double(index) * step
            let to = min(Double(source), Double(index + 1) * step)
            return (Int(from)..<max(Int(from) + 1, min(source, Int(to.rounded(.up))))).map { place in
                (place, Float((min(to, Double(place + 1)) - max(from, Double(place))) / step))
            }
        }
    }
}
