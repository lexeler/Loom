struct GLTFETC1STables {
    let prediction: GLTFWebPCode
    let endpointStep: GLTFWebPCode
    let selector: GLTFWebPCode
    let run: GLTFWebPCode
    let recent: Int
}

struct GLTFETC1S: GLTFBlockRows {
    private static let sharedHeader = 20
    private static let imageEntry = 20
    private static let steps: [[Int]] = [[-8, -2, 2, 8], [-17, -5, 5, 17], [-29, -9, 9, 29], [-42, -13, 13, 42], [-60, -18, 18, 60], [-80, -24, 24, 80], [-106, -33, 33, 106], [-183, -47, 47, 183]]

    private let palettes: [UInt32]
    private let masks: [UInt32]
    private let tables: GLTFETC1STables
    private let columns: Int
    private var slices: [GLTFETC1SSlice]

    init?(_ bytes: [UInt8], shared: Range<Int>, level: Range<Int>, image: Int, images: Int, hasAlpha: Bool, columns: Int) {
        guard shared.count >= Self.sharedHeader + images * Self.imageEntry else { return nil }
        func word(_ index: Int) -> Int { GLTFWebP.number(bytes, index, 4) }
        let start = shared.lowerBound, sizes = (1...4).map { word(start + $0 * 4) }
        guard sizes[3] == 0, Self.sharedHeader + images * Self.imageEntry + sizes.reduce(0, +) == shared.count else { return nil }
        let endpoints = start + Self.sharedHeader + images * Self.imageEntry, selectors = endpoints + sizes[0], tables = selectors + sizes[1]
        guard let palettes = Self.palettes(bytes, endpoints..<selectors, count: GLTFWebP.number(bytes, start, 2)),
              let masks = Self.selectors(bytes, selectors..<tables, count: GLTFWebP.number(bytes, start + 2, 2)),
              let shapes = Self.tables(bytes, tables..<shared.upperBound) else { return nil }
        (self.palettes, self.masks, self.tables, self.columns) = (palettes, masks, shapes, columns)
        let entry = start + Self.sharedHeader + image * Self.imageEntry
        func slice(_ offset: Int) -> GLTFETC1SSlice? {
            guard word(entry + offset + 4) > 0, let part = GLTFKTX2.range(word(entry + offset), word(entry + offset + 4), within: level.count) else { return nil }
            return GLTFETC1SSlice(GLTFWebPBits(bytes, (level.lowerBound + part.lowerBound)..<(level.lowerBound + part.upperBound)), columns: columns, recent: shapes.recent)
        }
        let slices = (hasAlpha ? [4, 12] : [4]).compactMap(slice)
        guard word(entry) == 0, slices.count == (hasAlpha ? 2 : 1) else { return nil }
        self.slices = slices
    }

    mutating func next(_ pixels: inout [UInt32]) -> Bool {
        let stride = columns &* 4
        guard slices[0].row(tables, endpoints: palettes.count / 4, selectors: masks.count) else { return false }
        let colorEndpoints = slices[0].endpoints
        let colorSelectors = slices[0].selectors
        for column in 0..<columns {
            let palette = Int(colorEndpoints[column]) &* 4
            let colors = SIMD4<UInt32>(palettes[palette], palettes[palette &+ 1], palettes[palette &+ 2], palettes[palette &+ 3])
            var mask = masks[Int(colorSelectors[column])]
            var place = column &* 4
            for _ in 0..<4 {
                pixels[place] = colors[Int(mask & 3)]; mask &>>= 2
                pixels[place &+ 1] = colors[Int(mask & 3)]; mask &>>= 2
                pixels[place &+ 2] = colors[Int(mask & 3)]; mask &>>= 2
                pixels[place &+ 3] = colors[Int(mask & 3)]; mask &>>= 2
                place &+= stride
            }
        }
        if slices.count > 1 {
            guard slices[1].row(tables, endpoints: palettes.count / 4, selectors: masks.count) else { return false }
            let alphaEndpoints = slices[1].endpoints
            let alphaSelectors = slices[1].selectors
            for column in 0..<columns {
                let palette = Int(alphaEndpoints[column]) &* 4
                let alphas = SIMD4<UInt32>(
                    (palettes[palette] & 0xFF00) &<< 16,
                    (palettes[palette &+ 1] & 0xFF00) &<< 16,
                    (palettes[palette &+ 2] & 0xFF00) &<< 16,
                    (palettes[palette &+ 3] & 0xFF00) &<< 16
                )
                var mask = masks[Int(alphaSelectors[column])]
                var place = column &* 4
                for _ in 0..<4 {
                    pixels[place] = (pixels[place] & 0xFF_FFFF) | alphas[Int(mask & 3)]; mask &>>= 2
                    pixels[place &+ 1] = (pixels[place &+ 1] & 0xFF_FFFF) | alphas[Int(mask & 3)]; mask &>>= 2
                    pixels[place &+ 2] = (pixels[place &+ 2] & 0xFF_FFFF) | alphas[Int(mask & 3)]; mask &>>= 2
                    pixels[place &+ 3] = (pixels[place &+ 3] & 0xFF_FFFF) | alphas[Int(mask & 3)]; mask &>>= 2
                    place &+= stride
                }
            }
        }
        return true
    }

    private static func table(_ reader: inout GLTFWebPBits) -> GLTFWebPCode? {
        let order = [17, 18, 19, 20, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15, 16]
        let count = reader.bits(14)
        guard count > 0 else { return GLTFWebPCode([], isPartial: true) }
        let used = reader.bits(5)
        guard (1...order.count).contains(used) else { return nil }
        var sizes = [Int](repeating: 0, count: order.count)
        for symbol in order.prefix(used) { sizes[symbol] = reader.bits(3) }
        guard let code = GLTFWebPCode(sizes[...], isPartial: true) else { return nil }
        var lengths: [Int] = []
        lengths.reserveCapacity(count)
        while lengths.count < count {
            let symbol = code.read(&reader)
            guard !reader.isOverrun else { return nil }
            var length = 0, times = 1
            switch symbol {
            case 17: times = 3 + reader.bits(3)
            case 18: times = 11 + reader.bits(7)
            case 19, 20:
                guard let last = lengths.last, last > 0 else { return nil }
                (length, times) = (last, symbol == 19 ? 3 + reader.bits(2) : 7 + reader.bits(7))
            default: length = symbol
            }
            guard times <= count - lengths.count else { return nil }
            lengths.append(contentsOf: repeatElement(length, count: times))
        }
        return reader.isOverrun ? nil : GLTFWebPCode(lengths[...], isPartial: true)
    }

    private static func palettes(_ bytes: [UInt8], _ range: Range<Int>, count: Int) -> [UInt32]? {
        var reader = GLTFWebPBits(bytes, range)
        guard count > 0, let low = table(&reader), let middle = table(&reader), let high = table(&reader), let strength = table(&reader) else { return nil }
        let isGray = reader.bits(1) == 1
        var palettes = [UInt32](repeating: 0, count: count * 4)
        var step = 0, last = [16, 16, 16]
        for index in 0..<count {
            step = (step + strength.read(&reader)) & 7
            for channel in 0..<(isGray ? 1 : 3) {
                let code = last[channel] < 10 ? low : last[channel] < 22 ? middle : high
                last[channel] = (last[channel] + code.read(&reader)) & 31
            }
            if isGray { (last[1], last[2]) = (last[0], last[0]) }
            guard !reader.isOverrun else { return nil }
            for (shade, change) in steps[step].enumerated() {
                var color: UInt32 = 0xFF00_0000
                for channel in 0..<3 {
                    let whole = last[channel] << 3 | last[channel] >> 2
                    color |= UInt32(min(255, max(0, whole + change))) << UInt32(channel * 8)
                }
                palettes[index * 4 + shade] = color
            }
        }
        return palettes
    }

    private static func selectors(_ bytes: [UInt8], _ range: Range<Int>, count: Int) -> [UInt32]? {
        var reader = GLTFWebPBits(bytes, range)
        guard count > 0, reader.bits(2) == 0 else { return nil }
        var masks = [UInt32](repeating: 0, count: count)
        if reader.bits(1) == 1 {
            for index in 0..<count { for row in 0..<4 { masks[index] |= UInt32(reader.bits(8)) << UInt32(row * 8) } }
        } else {
            guard let change = table(&reader) else { return nil }
            for row in 0..<4 { masks[0] |= UInt32(reader.bits(8)) << UInt32(row * 8) }
            for index in 1..<count {
                var mask: UInt32 = 0
                for row in 0..<4 { mask |= UInt32(truncatingIfNeeded: change.read(&reader) & 255) << UInt32(row * 8) }
                masks[index] = mask ^ masks[index - 1]
                guard !reader.isOverrun else { return nil }
            }
        }
        return reader.isOverrun ? nil : masks
    }

    private static func tables(_ bytes: [UInt8], _ range: Range<Int>) -> GLTFETC1STables? {
        var reader = GLTFWebPBits(bytes, range)
        guard let prediction = table(&reader), let endpointStep = table(&reader), let selector = table(&reader), let run = table(&reader) else { return nil }
        let recent = reader.bits(13)
        return reader.isOverrun ? nil : GLTFETC1STables(prediction: prediction, endpointStep: endpointStep, selector: selector, run: run, recent: recent)
    }
}

struct GLTFETC1SSlice {
    private static let repeatsPrediction = 256
    private static let shortestPredictionRun = 3
    private static let shortestRun = 3
    private static let longRun = 63

    private(set) var endpoints: [UInt16]
    private(set) var selectors: [UInt16]
    private var predictions: [UInt8]
    private var reader: GLTFWebPBits
    private var recent: [UInt16]
    private var rover: Int
    private var isOdd = false
    private var isFirst = true
    private var prediction = 0
    private var predictionRun = 0
    private var run = 0
    private var endpoint = 0

    init(_ reader: GLTFWebPBits, columns: Int, recent: Int) {
        self.reader = reader
        endpoints = [UInt16](repeating: 0, count: columns)
        selectors = [UInt16](repeating: 0, count: columns)
        predictions = [UInt8](repeating: 0, count: (columns + 1) / 2)
        self.recent = [UInt16](repeating: 0, count: recent)
        rover = recent / 2
    }

    mutating func row(_ tables: GLTFETC1STables, endpoints count: Int, selectors choices: Int) -> Bool {
        var bits = 0, corner = 0
        for column in endpoints.indices {
            if column & 1 == 0 {
                if isOdd {
                    bits = Int(predictions[column >> 1])
                } else {
                    bits = nextPrediction(tables.prediction)
                    predictions[column >> 1] = UInt8(truncatingIfNeeded: bits >> 4)
                }
            }
            let above = Int(endpoints[column])
            switch bits & 3 {
            case 0:
                guard column > 0 else { return false }
            case 1:
                guard !isFirst else { return false }
                endpoint = above
            case 2:
                guard !isFirst, column > 0 else { return false }
                endpoint = corner
            default:
                endpoint += tables.endpointStep.read(&reader)
                if endpoint >= count { endpoint -= count }
            }
            guard endpoint < count, let selector = nextSelector(tables, choices), selector < choices, !reader.isOverrun else { return false }
            bits >>= 2
            corner = above
            endpoints[column] = UInt16(endpoint)
            selectors[column] = UInt16(selector)
        }
        isOdd.toggle()
        isFirst = false
        return true
    }

    private mutating func nextPrediction(_ code: GLTFWebPCode) -> Int {
        if predictionRun > 0 {
            predictionRun -= 1
            return prediction
        }
        let symbol = code.read(&reader)
        if symbol == Self.repeatsPrediction {
            predictionRun = number(4) + Self.shortestPredictionRun - 1
        } else {
            prediction = symbol
        }
        return prediction
    }

    @inline(__always)
    private mutating func nextSelector(_ tables: GLTFETC1STables, _ choices: Int) -> Int? {
        var symbol = choices
        if run > 0 {
            run -= 1
        } else {
            symbol = tables.selector.read(&reader)
            if symbol == choices + recent.count {
                let length = tables.run.read(&reader)
                run = (length == Self.longRun ? number(7) : length) + Self.shortestRun - 1
                symbol = choices
            }
        }
        guard symbol >= choices else {
            if !recent.isEmpty {
                recent[rover] = UInt16(symbol)
                rover = rover + 1 == recent.count ? recent.count / 2 : rover + 1
            }
            return symbol
        }
        let index = symbol - choices
        guard index < recent.count else { return nil }
        let selector = recent[index]
        if index > 0 { recent.swapAt(index / 2, index) }
        return Int(selector)
    }

    private mutating func number(_ size: Int) -> Int {
        var value = 0
        for shift in stride(from: 0, to: 32, by: size) {
            let part = reader.bits(size + 1)
            value |= (part & (1 << size - 1)) << shift
            if part >> size == 0 { break }
        }
        return value
    }
}
