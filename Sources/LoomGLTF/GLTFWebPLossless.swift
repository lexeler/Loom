struct GLTFWebPBits {
    private let bytes: [UInt8]
    private let end: Int
    private var cursor: Int
    private var window: UInt64 = 0
    private var available = 0
    private(set) var isOverrun = false

    init(_ bytes: [UInt8], _ range: Range<Int>) {
        self.bytes = bytes
        cursor = range.lowerBound
        end = range.upperBound
    }

    @inline(__always)
    private mutating func fill() {
        if cursor <= end - 8, cursor >= 0, end <= bytes.count {
            @inline(__always) func byte(_ index: Int) -> UInt64 { UInt64(bytes[cursor &+ index]) &<< UInt64(index &* 8) }
            let low: UInt64 = byte(0) | byte(1) | byte(2) | byte(3)
            let high: UInt64 = byte(4) | byte(5) | byte(6) | byte(7)
            window |= (low | high) &<< UInt64(available)
            cursor += (63 - available) >> 3
            available |= 56
            return
        }
        while available <= 56, cursor < end {
            window |= UInt64(bytes[cursor]) << UInt64(available)
            cursor += 1
            available += 8
        }
    }

    @inline(__always)
    mutating func peek() -> Int {
        if available < 32 { fill() }
        return Int(truncatingIfNeeded: window & 0xFFFF_FFFF)
    }

    @inline(__always)
    mutating func skip(_ count: Int) {
        if count > available {
            isOverrun = true
            window = 0
            available = 0
            return
        }
        window &>>= UInt64(count)
        available -= count
    }

    @inline(__always)
    mutating func bits(_ count: Int) -> Int {
        let value = peek() & ((1 << count) - 1)
        skip(count)
        return value
    }
}

struct GLTFWebPCode {
    static let onlyOne: UInt32 = 1 << 24
    private static let longest = 16
    private var quick: [UInt32] = []
    private var quickBits = 0
    private var counts: [Int] = []
    private var symbols: [UInt16] = []
    private var firstLongCode = 0
    private var firstLongIndex = 0

    init(only symbol: Int) {
        quick = [UInt32(symbol) << 5]
    }

    init?(_ lengths: ArraySlice<Int>, isPartial: Bool = false) {
        var counts = [Int](repeating: 0, count: Self.longest + 1)
        for length in lengths { counts[length] += 1 }
        counts[0] = 0
        let used = counts.reduce(0, +)
        guard used > 0 || isPartial else { return nil }
        if used == 1, !isPartial {
            self = GLTFWebPCode(only: lengths.firstIndex { $0 > 0 }! - lengths.startIndex)
            return
        }
        var left = 1
        for length in 1...Self.longest {
            left = left * 2 - counts[length]
            if left < 0 { return nil }
        }
        guard left == 0 || used <= 1 else { return nil }
        var next = [Int](repeating: 0, count: Self.longest + 2)
        for length in 1...Self.longest { next[length + 1] = next[length] + counts[length] }
        symbols = [UInt16](repeating: 0, count: used)
        for (symbol, length) in lengths.enumerated() where length > 0 {
            symbols[next[length]] = UInt16(symbol)
            next[length] += 1
        }
        quickBits = min(9, counts.lastIndex { $0 > 0 } ?? 1)
        quick = [UInt32](repeating: 0, count: 1 << quickBits)
        var code = 0
        var index = 0
        for length in 1...quickBits {
            for _ in 0..<counts[length] {
                var reversed = 0
                for bit in 0..<length where code >> bit & 1 == 1 { reversed |= 1 << (length - 1 - bit) }
                for slot in stride(from: reversed, to: quick.count, by: 1 << length) { quick[slot] = UInt32(symbols[index]) << 5 | UInt32(length) }
                code += 1
                index += 1
            }
            code <<= 1
        }
        firstLongCode = code
        firstLongIndex = index
        self.counts = counts
    }

    var tableEntries: Int { quick.count + symbols.count }
    var onlySymbol: Int? { quickBits == 0 ? Int(quick[0] >> 5) : nil }

    mutating func move(to table: inout [UInt32]) {
        if quickBits == 0 { quick[0] |= Self.onlyOne }
        table += quick
        quick = []
    }

    func read(_ reader: inout GLTFWebPBits) -> Int {
        let window = reader.peek()
        let entry = quick[window & (quick.count - 1)]
        if entry & 31 != 0 || quickBits == 0 {
            reader.skip(Int(entry & 31))
            return Int(entry >> 5)
        }
        return readLong(&reader, window)
    }

    func readLong(_ reader: inout GLTFWebPBits, _ window: Int) -> Int {
        var code = 0
        for bit in 0..<quickBits { code = code << 1 | window >> bit & 1 }
        var first = firstLongCode
        var index = firstLongIndex
        for length in (quickBits + 1)...Self.longest {
            code = code << 1 | window >> (length - 1) & 1
            if code - first < counts[length] {
                reader.skip(length)
                return Int(symbols[index + code - first])
            }
            index += counts[length]
            first = (first + counts[length]) << 1
        }
        reader.skip(.max)
        return 0
    }
}

enum GLTFWebPLossless {
    private enum Transform {
        case prediction(bits: Int, modes: [UInt32])
        case crossColor(bits: Int, factors: [UInt32])
        case addGreen
        case palette(width: Int, bits: Int, colors: [UInt32])
    }

    private struct Place {
        let start: Int
        let mask: Int
        let code: Int
    }

    private struct Group {
        let green: Place
        let red: Place
        let blue: Place
        let alpha: Place
        let distance: Place
        let fixedColor: UInt32?
    }

    private struct Codes {
        var groups: [Group] = []
        var table: [UInt32] = []
        var codes: [GLTFWebPCode] = []

        mutating func add(_ code: GLTFWebPCode) -> Place {
            var code = code
            let start = table.count
            code.move(to: &table)
            codes.append(code)
            return Place(start: start, mask: table.count - start - 1, code: codes.count - 1)
        }

        @inline(__always)
        func read(_ place: Place, _ reader: inout GLTFWebPBits) -> Int {
            let window = reader.peek()
            let entry = table[place.start &+ window & place.mask]
            if entry & 31 == 0, entry & GLTFWebPCode.onlyOne == 0 { return codes[place.code].readLong(&reader, window) }
            reader.skip(Int(entry & 31))
            return Int(entry & (GLTFWebPCode.onlyOne - 1)) >> 5
        }
    }

    private static let lengthOrder = [17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]
    private static let maxTableEntries = 1 << 24
    private static let black: UInt32 = 0xFF00_0000

    static func pixels(_ reader: inout GLTFWebPBits, width: Int, height: Int) -> [UInt32]? {
        var transforms: [Transform] = []
        var seen: Set<Int> = []
        var packedWidth = width
        while reader.bits(1) == 1 {
            let kind = reader.bits(2)
            guard seen.insert(kind).inserted else { return nil }
            switch kind {
            case 0, 1:
                let bits = reader.bits(3) + 2
                guard let tiles = image(&reader, width: blocks(packedWidth, bits), height: blocks(height, bits), isMain: false) else { return nil }
                transforms.append(kind == 0 ? .prediction(bits: bits, modes: tiles) : .crossColor(bits: bits, factors: tiles))
            case 2:
                transforms.append(.addGreen)
            default:
                let count = reader.bits(8) + 1
                let bits = count > 16 ? 0 : (count > 4 ? 1 : (count > 2 ? 2 : 3))
                guard var colors = image(&reader, width: count, height: 1, isMain: false) else { return nil }
                for index in 1..<count { colors[index] = add(colors[index], colors[index - 1]) }
                colors += [UInt32](repeating: 0, count: 1 << (8 >> bits) - count)
                transforms.append(.palette(width: packedWidth, bits: bits, colors: colors))
                packedWidth = blocks(packedWidth, bits)
            }
        }
        guard var pixels = image(&reader, width: packedWidth, height: height, isMain: true) else { return nil }
        for transform in transforms.reversed() {
            switch transform {
            case let .prediction(bits, modes): predict(&pixels, packedWidth, height, bits, modes)
            case let .crossColor(bits, factors): mixColors(&pixels, packedWidth, height, bits, factors)
            case .addGreen:
                for index in pixels.indices {
                    let color = pixels[index]
                    let green = color >> 8 & 255
                    pixels[index] = color & 0xFF00_FF00 | ((color & 0x00FF_00FF) &+ (green << 16 | green)) & 0x00FF_00FF
                }
            case let .palette(width, bits, colors):
                if bits == 0 {
                    for index in pixels.indices { pixels[index] = colors[Int(pixels[index] >> 8 & 255)] }
                } else {
                    pixels = unpack(pixels, packedWidth, width, height, bits, colors)
                }
                packedWidth = width
            }
        }
        return pixels
    }

    private static func blocks(_ size: Int, _ bits: Int) -> Int { (size + (1 << bits) - 1) >> bits }

    private static func image(_ reader: inout GLTFWebPBits, width: Int, height: Int, isMain: Bool) -> [UInt32]? {
        var cacheBits = 0
        if reader.bits(1) == 1 {
            cacheBits = reader.bits(4)
            guard (1...11).contains(cacheBits) else { return nil }
        }
        var tileBits = 0
        var tiles: [UInt32] = []
        if isMain, reader.bits(1) == 1 {
            tileBits = reader.bits(3) + 2
            guard let found = image(&reader, width: blocks(width, tileBits), height: blocks(height, tileBits), isMain: false) else { return nil }
            tiles = found.map { $0 >> 8 & 0xFFFF }
        }
        guard let groups = groups(&reader, tiles: &tiles, cacheBits: cacheBits) else { return nil }
        return colors(&reader, width: width, height: height, codes: groups, tiles: tiles, tileBits: tileBits, cacheBits: cacheBits)
    }

    private static func groups(_ reader: inout GLTFWebPBits, tiles: inout [UInt32], cacheBits: Int) -> Codes? {
        let count = Int(tiles.max() ?? 0) + 1
        var isUsed = [Bool](repeating: tiles.isEmpty, count: count)
        for tile in tiles { isUsed[Int(tile)] = true }
        var places = [UInt32](repeating: 0, count: count)
        var codes = Codes()
        var tableEntries = 0
        let greens = 280 + (cacheBits > 0 ? 1 << cacheBits : 0)
        var lengths = [Int](repeating: 0, count: greens)
        for index in 0..<count {
            guard let green = code(&reader, greens, &lengths), let red = code(&reader, 256, &lengths), let blue = code(&reader, 256, &lengths),
                  let alpha = code(&reader, 256, &lengths), let distance = code(&reader, 40, &lengths) else { return nil }
            guard isUsed[index] else { continue }
            tableEntries += [green, red, blue, alpha, distance].reduce(0) { $0 + $1.tableEntries }
            guard tableEntries <= maxTableEntries else { return nil }
            places[index] = UInt32(codes.groups.count)
            var fixedColor: UInt32?
            if let red = red.onlySymbol, let blue = blue.onlySymbol, let alpha = alpha.onlySymbol {
                fixedColor = UInt32(alpha) << 24 | UInt32(red) << 16 | UInt32(blue)
            }
            codes.groups.append(Group(green: codes.add(green), red: codes.add(red), blue: codes.add(blue), alpha: codes.add(alpha),
                                      distance: codes.add(distance), fixedColor: fixedColor))
        }
        for index in tiles.indices { tiles[index] = places[Int(tiles[index])] }
        return codes
    }

    private static func code(_ reader: inout GLTFWebPBits, _ count: Int, _ lengths: inout [Int]) -> GLTFWebPCode? {
        let isSimple = reader.bits(1) == 1
        let hasTwo = isSimple && reader.bits(1) == 1
        let first = isSimple ? reader.bits(reader.bits(1) == 1 ? 8 : 1) : 0
        if isSimple, !hasTwo { return reader.isOverrun || first >= count ? nil : GLTFWebPCode(only: first) }
        for index in 0..<max(256, count) { lengths[index] = 0 }
        if isSimple {
            lengths[first] = 1
            lengths[reader.bits(8)] = 1
        } else {
            var orders = [Int](repeating: 0, count: 19)
            for index in 0..<(reader.bits(4) + 4) { orders[lengthOrder[index]] = reader.bits(3) }
            guard let order = GLTFWebPCode(orders[...]) else { return nil }
            var remaining = count
            if reader.bits(1) == 1 {
                remaining = 2 + reader.bits(2 + 2 * reader.bits(3))
                guard remaining <= count else { return nil }
            }
            var symbol = 0
            var previous = 8
            while symbol < count, remaining > 0 {
                guard !reader.isOverrun else { return nil }
                remaining -= 1
                let length = order.read(&reader)
                if length < 16 {
                    lengths[symbol] = length
                    symbol += 1
                    if length > 0 { previous = length }
                } else {
                    let times = length == 16 ? 3 + reader.bits(2) : (length == 17 ? 3 + reader.bits(3) : 11 + reader.bits(7))
                    guard symbol + times <= count else { return nil }
                    if length == 16 { for index in symbol..<(symbol + times) { lengths[index] = previous } }
                    symbol += times
                }
            }
        }
        return reader.isOverrun ? nil : GLTFWebPCode(lengths[..<count])
    }

    @inline(__always)
    private static func span(_ symbol: Int, _ reader: inout GLTFWebPBits) -> Int {
        if symbol < 4 { return symbol + 1 }
        let extra = (symbol - 2) >> 1
        return (2 + symbol & 1) << extra + reader.bits(extra) + 1
    }

    private static func colors(_ reader: inout GLTFWebPBits, width: Int, height: Int, codes: Codes, tiles: [UInt32], tileBits: Int, cacheBits: Int) -> [UInt32]? {
        let count = width * height
        var pixels = [UInt32](repeating: 0, count: count)
        var cache = [UInt32](repeating: 0, count: cacheBits > 0 ? 1 << cacheBits : 0)
        let cacheShift = UInt32(32 - cacheBits)
        let tileColumns = blocks(width, tileBits)
        let tileMask = tiles.isEmpty ? Int.max : (1 << tileBits) - 1
        var place = 0
        var column = 0
        var row = 0
        let groups = codes.groups
        var group = groups[tiles.isEmpty ? 0 : Int(tiles[0])]
        var needsGroup = false
        while place < count {
            if needsGroup || (column & tileMask == 0 && !tiles.isEmpty) {
                if !tiles.isEmpty { group = groups[Int(tiles[(row >> tileBits) * tileColumns + column >> tileBits])] }
                needsGroup = false
            }
            let symbol = codes.read(group.green, &reader)
            if symbol >= 256, symbol < 280 {
                let length = span(symbol - 256, &reader)
                let code = span(codes.read(group.distance, &reader), &reader)
                var distance = code - 120
                if code <= 120 {
                    let nearby = GLTFWebPTables.nearbyPixels[code - 1]
                    distance = max(1, (nearby >> 4) * width + 8 - nearby & 15)
                }
                guard !reader.isOverrun, distance <= place, length <= count - place else { return nil }
                for index in place..<(place + length) { pixels[index] = pixels[index - distance] }
                if cacheBits > 0 {
                    for index in place..<(place + length) { cache[Int((pixels[index] &* 0x1E35_A7BD) &>> cacheShift)] = pixels[index] }
                }
                place += length
                column += length
                row += column / width
                column %= width
                needsGroup = true
                continue
            }
            let color: UInt32
            if symbol < 256 {
                if let fixed = group.fixedColor {
                    color = fixed | UInt32(symbol) << 8
                } else {
                    let red = codes.read(group.red, &reader)
                    let blue = codes.read(group.blue, &reader)
                    let alpha = codes.read(group.alpha, &reader)
                    color = UInt32(alpha) << 24 | UInt32(red) << 16 | UInt32(symbol) << 8 | UInt32(blue)
                }
            } else {
                color = cache[symbol - 280]
            }
            guard !reader.isOverrun else { return nil }
            pixels[place] = color
            if cacheBits > 0 { cache[Int((color &* 0x1E35_A7BD) &>> cacheShift)] = color }
            place += 1
            column += 1
            if column == width {
                column = 0
                row += 1
            }
        }
        return pixels
    }

    @inline(__always)
    private static func add(_ first: UInt32, _ second: UInt32) -> UInt32 {
        ((first & 0xFF00_FF00) &+ (second & 0xFF00_FF00)) & 0xFF00_FF00 | ((first & 0x00FF_00FF) &+ (second & 0x00FF_00FF)) & 0x00FF_00FF
    }

    @inline(__always)
    private static func average(_ first: UInt32, _ second: UInt32) -> UInt32 {
        ((first ^ second) & 0xFEFE_FEFE) >> 1 &+ (first & second)
    }

    @inline(__always)
    private static func channels(_ first: UInt32, _ second: UInt32, _ third: UInt32, _ mix: (Int, Int, Int) -> Int) -> UInt32 {
        var result: UInt32 = 0
        for index in 0..<4 {
            let shift = UInt32(index * 8)
            let value = mix(Int(first >> shift & 255), Int(second >> shift & 255), Int(third >> shift & 255))
            result |= UInt32(min(255, max(0, value))) << shift
        }
        return result
    }

    private static func closest(_ top: UInt32, _ left: UInt32, _ corner: UInt32) -> UInt32 {
        var balance = 0
        for index in 0..<4 {
            let shift = UInt32(index * 8)
            let base = Int(corner >> shift & 255)
            balance += abs(Int(left >> shift & 255) - base) - abs(Int(top >> shift & 255) - base)
        }
        return balance <= 0 ? top : left
    }

    private static func predict(_ pixels: inout [UInt32], _ width: Int, _ height: Int, _ bits: Int, _ modes: [UInt32]) {
        let tileColumns = blocks(width, bits)
        pixels[0] = add(pixels[0], black)
        for index in 1..<width { pixels[index] = add(pixels[index], pixels[index - 1]) }
        for row in 1..<height {
            let start = row * width
            pixels[start] = add(pixels[start], pixels[start - width])
            var left = pixels[start]
            var column = 1
            while column < width {
                let stop = min(width, (column >> bits + 1) << bits), above = start - width
                let columns = column..<stop
                @inline(__always) func fill(_ guess: (UInt32, Int) -> UInt32) {
                    for column in columns {
                        left = add(pixels[start + column], guess(left, above + column))
                        pixels[start + column] = left
                    }
                }
                switch modes[(row >> bits) * tileColumns + column >> bits] >> 8 & 15 {
                case 1: fill { left, _ in left }
                case 2: fill { pixels[$1] }
                case 3: fill { pixels[$1 + 1] }
                case 4: fill { pixels[$1 - 1] }
                case 5: fill { average(average($0, pixels[$1 + 1]), pixels[$1]) }
                case 6: fill { average($0, pixels[$1 - 1]) }
                case 7: fill { average($0, pixels[$1]) }
                case 8: fill { average(pixels[$1 - 1], pixels[$1]) }
                case 9: fill { average(pixels[$1], pixels[$1 + 1]) }
                case 10: fill { average(average($0, pixels[$1 - 1]), average(pixels[$1], pixels[$1 + 1])) }
                case 11: fill { closest(pixels[$1], $0, pixels[$1 - 1]) }
                case 12: fill { left, above in channels(left, pixels[above], pixels[above - 1]) { $0 + $1 - $2 } }
                case 13: fill { left, above in channels(average(left, pixels[above]), pixels[above - 1], 0) { first, second, _ in first + (first - second) / 2 } }
                default: fill { _, _ in black }
                }
                column = stop
            }
        }
    }

    private static func mixColors(_ pixels: inout [UInt32], _ width: Int, _ height: Int, _ bits: Int, _ factors: [UInt32]) {
        let columns = blocks(width, bits)
        func share(_ factor: UInt32, _ color: UInt32) -> UInt32 {
            UInt32(bitPattern: (Int32(Int8(truncatingIfNeeded: factor)) &* Int32(Int8(truncatingIfNeeded: color))) >> 5)
        }
        for row in 0..<height {
            for tile in 0..<columns {
                let factor = factors[(row >> bits) * columns + tile], start = row * width + tile << bits
                for index in start..<min(start + 1 << bits, (row + 1) * width) {
                    let color = pixels[index]
                    let green = color >> 8
                    let red = (color >> 16 &+ share(factor, green)) & 255
                    let blue = (color &+ share(factor >> 8, green) &+ share(factor >> 16, red)) & 255
                    pixels[index] = color & 0xFF00_FF00 | red << 16 | blue
                }
            }
        }
    }

    private static func unpack(_ pixels: [UInt32], _ packedWidth: Int, _ width: Int, _ height: Int, _ bits: Int, _ colors: [UInt32]) -> [UInt32] {
        var result = [UInt32](repeating: 0, count: width * height)
        let depth = 8 >> bits
        let mask = UInt32(1 << depth - 1)
        for row in 0..<height {
            for place in 0..<packedWidth {
                var packed = pixels[row * packedWidth + place] >> 8 & 255
                let start = row * width + place << bits
                for index in start..<min(start + 1 << bits, (row + 1) * width) {
                    result[index] = colors[Int(packed & mask)]
                    packed &>>= UInt32(depth)
                }
            }
        }
        return result
    }
}
