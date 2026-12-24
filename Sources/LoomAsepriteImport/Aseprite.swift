import LoomWireBytes

public struct LoomAsepriteError: Error, Equatable, CustomStringConvertible {
    public let description: String
    init(_ description: String) { self.description = description }
}

public struct LoomAseprite: Equatable {
    public static let maxBytes = 1 << 20
    public static let maxSide = 2048
    public static let maxFrames = 1024
    public static let maxLayers = 256
    public static let maxNames = 256
    public static let maxPixels = 1 << 26

    public enum Direction: UInt8 {
        case forward, reverse, pingPong, pingPongReverse
    }

    public struct Tag: Equatable {
        public let name: String
        public let frames: ClosedRange<Int>
        public let direction: Direction
        public let repeats: Int

        public var order: [Int] {
            let forward = Array(frames), backward = Array(frames.reversed()), inner = 1..<max(1, forward.count - 1)
            switch direction {
            case .forward: return forward
            case .reverse: return backward
            case .pingPong: return forward + backward[inner]
            case .pingPongReverse: return backward + forward[inner]
            }
        }
    }

    public struct Area: Equatable {
        public let x: Int
        public let y: Int
        public let width: Int
        public let height: Int
    }

    public struct SliceKey: Equatable {
        public let frame: Int
        public let area: Area
        public let center: Area?
        public let pivot: SIMD2<Int>?
    }

    public struct Slice: Equatable {
        public let name: String
        public let keys: [SliceKey]
    }

    public let width: Int
    public let height: Int
    public internal(set) var durations: [Int] = []
    public internal(set) var pictures: [[UInt32]] = []
    public internal(set) var tags: [Tag] = []
    public internal(set) var slices: [Slice] = []

    public static func parse(_ bytes: [UInt8]) throws -> LoomAseprite {
        guard bytes.count <= maxBytes else { throw LoomAsepriteError("the file is larger than \(maxBytes >> 20) MB") }
        var file = AsepriteFile(bytes: bytes)
        return try file.read()
    }
}

struct AsepriteReader {
    let bytes: [UInt8]
    private(set) var at: Int
    let end: Int

    var rest: Int { end - at }

    init(_ bytes: [UInt8], _ range: Range<Int>) { (self.bytes, at, end) = (bytes, range.lowerBound, range.upperBound) }

    mutating func skip(_ count: Int) throws {
        guard count >= 0, count <= rest else { throw LoomAsepriteError("the file is cut off at byte \(at)") }
        at += count
    }

    mutating func byte() throws -> UInt8 {
        try skip(1)
        return bytes[at - 1]
    }

    mutating func word() throws -> Int { Int(try byte()) | Int(try byte()) << 8 }
    mutating func short() throws -> Int { Int(Int16(truncatingIfNeeded: try word())) }
    mutating func long() throws -> Int { try word() | word() << 16 }
    mutating func signed() throws -> Int { Int(Int32(truncatingIfNeeded: try long())) }

    mutating func text() throws -> String {
        let count = try word(), start = at
        try skip(count)
        return String(decoding: bytes[start..<at], as: UTF8.self)
    }

    mutating func part(_ count: Int) throws -> AsepriteReader {
        let start = at
        try skip(count)
        return AsepriteReader(bytes, start..<at)
    }
}

struct AsepriteFile {
    struct Layer {
        let name: String
        let isGroup: Bool
        let isTilemap: Bool
        let isBackground: Bool
        let isShown: Bool
        let parent: Int?
        let mode: Int
        let opacity: Int
    }

    struct Cel {
        var x: Int
        var y: Int
        var opacity: Int
        var order: Int
        var width = 0
        var height = 0
        var data = 0..<0
        var isPacked = false
    }

    let bytes: [UInt8]
    var depth = 4
    var clear = 0
    var hasOpacity = false
    var blendsGroups = false
    var hasNames = false
    var layers: [Layer] = []
    var path: [Int] = []
    var cels: [[Int: Cel]] = []
    var palettes: [[UInt32]] = []
    var hasNewPalette = false
    var budget = LoomAseprite.maxPixels

    init(bytes: [UInt8]) { self.bytes = bytes }

    mutating func read() throws -> LoomAseprite {
        var header = AsepriteReader(bytes, 0..<bytes.count)
        guard bytes.count >= 128 else { throw LoomAsepriteError("this is no Aseprite file") }
        try header.skip(4)
        guard try header.word() == 0xA5E0 else { throw LoomAsepriteError("this is no Aseprite file") }
        let count = try header.word(), width = try header.word(), height = try header.word(), bits = try header.word(), flags = try header.long()
        guard (1...LoomAseprite.maxFrames).contains(count) else { throw LoomAsepriteError("has \(count) frames, 1…\(LoomAseprite.maxFrames) are possible") }
        guard (1...LoomAseprite.maxSide).contains(width), (1...LoomAseprite.maxSide).contains(height) else { throw LoomAsepriteError("is \(width) × \(height) pixels, 1…\(LoomAseprite.maxSide) per side are possible") }
        guard [8, 16, 32].contains(bits) else { throw LoomAsepriteError("has \(bits) bits per pixel, 8, 16 and 32 are possible") }
        (depth, hasOpacity, blendsGroups, hasNames) = (bits / 8, flags & 1 != 0, flags & 2 != 0, flags & 4 != 0)
        try header.skip(10)
        clear = Int(try header.byte())
        try header.skip(5)
        let ratio = (try header.byte(), try header.byte())
        guard ratio.0 == ratio.1 || ratio.0 == 0 || ratio.1 == 0 else { throw LoomAsepriteError("has pixels of \(ratio.0):\(ratio.1), only square ones are possible") }
        try header.skip(128 - header.at)
        var sprite = LoomAseprite(width: width, height: height), palette = [UInt32](repeating: 255, count: 256)
        for index in 0..<count {
            let size = try header.long()
            guard size >= 16 else { throw LoomAsepriteError("frame \(index) is damaged") }
            var frame = try header.part(size - 4)
            guard try frame.word() == 0xF1FA else { throw LoomAsepriteError("frame \(index) is damaged") }
            let few = try frame.word()
            sprite.durations.append(max(1, try frame.word()))
            try frame.skip(2)
            let many = try frame.long()
            cels.append([:])
            for _ in 0..<(many == 0 ? few : many) {
                let size = try frame.long()
                guard size >= 6 else { throw LoomAsepriteError("frame \(index) is damaged") }
                var chunk = try frame.part(size - 4)
                let kind = try chunk.word()
                try read(kind, &chunk, &sprite, &palette, frames: count)
            }
            palettes.append(palette)
        }
        for index in 0..<count { sprite.pictures.append(try picture(index, width: width, height: height)) }
        return sprite
    }

    private mutating func read(_ kind: Int, _ chunk: inout AsepriteReader, _ sprite: inout LoomAseprite, _ palette: inout [UInt32], frames: Int) throws {
        switch kind {
        case 0x2004: try layer(&chunk)
        case 0x2005: try cel(&chunk)
        case 0x2018: try tags(&chunk, &sprite, frames: frames)
        case 0x2022: try slice(&chunk, &sprite)
        case 0x2019:
            if !hasNewPalette { (hasNewPalette, palette) = (true, [UInt32](repeating: 255, count: 256)) }
            try chunk.skip(4)
            let first = try chunk.long(), last = try chunk.long()
            try chunk.skip(8)
            guard first <= last, last - first < chunk.rest / 6 + 1 else { throw LoomAsepriteError("the palette is damaged") }
            for index in first...last {
                let isNamed = try chunk.word() & 1 != 0
                let red = try chunk.byte(), green = try chunk.byte(), blue = try chunk.byte(), alpha = try chunk.byte()
                if isNamed { _ = try chunk.text() }
                if index < 256 { palette[index] = AsepriteBlend.color(red, green, blue, alpha) }
            }
        case 0x0004, 0x0011:
            guard !hasNewPalette else { return }
            var index = 0
            for _ in 0..<(try chunk.word()) {
                index += Int(try chunk.byte())
                let count = Int(try chunk.byte())
                for _ in 0..<(count == 0 ? 256 : count) {
                    var parts = (try chunk.byte(), try chunk.byte(), try chunk.byte())
                    if kind == 0x0011 { parts = (Self.wide(parts.0), Self.wide(parts.1), Self.wide(parts.2)) }
                    if index < 256 { palette[index] = AsepriteBlend.color(parts.0, parts.1, parts.2, 255) }
                    index += 1
                }
            }
        default: break
        }
    }

    private static func wide(_ value: UInt8) -> UInt8 { min(value, 63) << 2 | min(value, 63) >> 4 }

    private mutating func layer(_ chunk: inout AsepriteReader) throws {
        guard layers.count < LoomAseprite.maxLayers else { throw LoomAsepriteError("has more than \(LoomAseprite.maxLayers) layers") }
        let flags = try chunk.word(), kind = try chunk.word(), level = try chunk.word()
        try chunk.skip(4)
        let mode = try chunk.word(), opacity = Int(try chunk.byte())
        try chunk.skip(3)
        let name = try chunk.text()
        guard level <= path.count else { throw LoomAsepriteError("the layer \"\(name)\" has no group") }
        path.removeSubrange(level...)
        let parent = path.last, isShown = flags & 1 != 0 && flags & 64 == 0 && (parent.map { layers[$0].isShown } ?? true)
        guard !isShown || mode <= 18 else { throw LoomAsepriteError("the layer \"\(name)\" has an unknown blend mode, \(mode)") }
        layers.append(Layer(name: name, isGroup: kind == 1, isTilemap: kind == 2, isBackground: flags & 8 != 0, isShown: isShown, parent: parent,
                            mode: kind == 1 && !blendsGroups ? 0 : mode, opacity: hasOpacity && (kind != 1 || blendsGroups) ? opacity : 255))
        if kind == 1 { path.append(layers.count - 1) }
    }

    private mutating func cel(_ chunk: inout AsepriteReader) throws {
        let index = try chunk.word(), x = try chunk.short(), y = try chunk.short(), opacity = Int(try chunk.byte()), kind = try chunk.word(), z = try chunk.short(), frame = cels.count - 1
        try chunk.skip(5)
        guard layers.indices.contains(index) else { throw LoomAsepriteError("frame \(frame) draws on a layer that does not exist") }
        let layer = layers[index]
        guard layer.isShown, !layer.isGroup else { return }
        guard !layer.isTilemap, kind != 3 else { throw LoomAsepriteError("the layer \"\(layer.name)\" is a tilemap, convert it to a normal layer") }
        var cel = Cel(x: x, y: y, opacity: opacity, order: z)
        switch kind {
        case 0, 2:
            (cel.width, cel.height, cel.isPacked) = (try chunk.word(), try chunk.word(), kind == 2)
            cel.data = chunk.at..<chunk.end
            let size = cel.width * cel.height * depth
            guard cel.width * cel.height <= LoomAseprite.maxSide * LoomAseprite.maxSide, size <= (cel.isPacked ? cel.data.count * 1032 : cel.data.count) else { throw LoomAsepriteError("a picture in frame \(frame) is damaged") }
        case 1:
            let other = try chunk.word()
            guard other < frame else { throw LoomAsepriteError("frame \(frame) links to frame \(other)") }
            guard let source = cels[other][index] else { return }
            cel = source
            (cel.x, cel.y, cel.opacity, cel.order) = (x, y, opacity, z)
        default: throw LoomAsepriteError("a picture in frame \(frame) has the unknown type \(kind)")
        }
        cels[frame][index] = cel
    }

    private func tags(_ chunk: inout AsepriteReader, _ sprite: inout LoomAseprite, frames: Int) throws {
        let count = try chunk.word()
        try chunk.skip(8)
        guard sprite.tags.count + count <= LoomAseprite.maxNames else { throw LoomAsepriteError("has more than \(LoomAseprite.maxNames) tags") }
        for _ in 0..<count {
            let first = try chunk.word(), last = try chunk.word(), direction = LoomAseprite.Direction(rawValue: try chunk.byte()) ?? .forward, repeats = try chunk.word()
            try chunk.skip(10)
            let name = try chunk.text()
            guard first <= last, last < frames else { throw LoomAsepriteError("the tag \"\(name)\" names frames that do not exist") }
            sprite.tags.append(LoomAseprite.Tag(name: name, frames: first...last, direction: direction, repeats: repeats))
        }
    }

    private func slice(_ chunk: inout AsepriteReader, _ sprite: inout LoomAseprite) throws {
        let count = try chunk.long(), flags = try chunk.long()
        try chunk.skip(4)
        let name = try chunk.text()
        guard sprite.slices.count < LoomAseprite.maxNames else { throw LoomAsepriteError("has more than \(LoomAseprite.maxNames) slices") }
        guard count <= chunk.rest / 20 else { throw LoomAsepriteError("the slice \"\(name)\" is damaged") }
        var keys: [LoomAseprite.SliceKey] = []
        for _ in 0..<count {
            let frame = try chunk.long(), area = try Self.area(&chunk)
            let center = flags & 1 != 0 ? try Self.area(&chunk) : nil
            let pivot = flags & 2 != 0 ? SIMD2(try chunk.signed(), try chunk.signed()) : nil
            keys.append(LoomAseprite.SliceKey(frame: frame, area: area, center: center, pivot: pivot))
        }
        sprite.slices.append(LoomAseprite.Slice(name: name, keys: keys))
    }

    private static func area(_ chunk: inout AsepriteReader) throws -> LoomAseprite.Area {
        LoomAseprite.Area(x: try chunk.signed(), y: try chunk.signed(), width: try chunk.long(), height: try chunk.long())
    }

    private mutating func spend(_ pixels: Int) throws {
        budget -= pixels
        guard budget >= 0 else { throw LoomAsepriteError("has too many pixels in all its layers and frames") }
    }

    private mutating func picture(_ frame: Int, width: Int, height: Int) throws -> [UInt32] {
        var groups: [Int?: [(order: Int, z: Int, layer: Int)]] = [:]
        for (index, cel) in cels[frame] {
            var parent = blendsGroups ? layers[index].parent : nil
            groups[parent, default: []].append((index + cel.order, cel.order, index))
            while let group = parent {
                parent = layers[group].parent
                guard groups[parent]?.contains(where: { $0.layer == group }) != true else { break }
                groups[parent, default: []].append((group, 0, group))
            }
        }
        return try picture(of: nil, groups, frame, width: width, height: height)
    }

    private mutating func picture(of group: Int?, _ groups: [Int?: [(order: Int, z: Int, layer: Int)]], _ frame: Int, width: Int, height: Int) throws -> [UInt32] {
        try spend(width * height)
        var image = [UInt32](repeating: 0, count: width * height)
        for item in (groups[group] ?? []).sorted(by: { ($0.order, $0.z, $0.layer) < ($1.order, $1.z, $1.layer) }) {
            let layer = layers[item.layer]
            if layer.isGroup {
                let inner = try picture(of: item.layer, groups, frame, width: width, height: height)
                for at in 0..<inner.count { image[at] = AsepriteBlend.over(image[at], inner[at], layer.opacity, layer.mode) }
                continue
            }
            guard let cel = cels[frame][item.layer] else { continue }
            let left = max(0, -cel.x), right = min(cel.width, width - cel.x), top = max(0, -cel.y), bottom = min(cel.height, height - cel.y)
            guard left < right, top < bottom else { continue }
            try spend(cel.width * cel.height)
            let raw = try pixels(cel, frame), opacity = AsepriteBlend.product(cel.opacity, layer.opacity)
            for y in top..<bottom {
                for x in left..<right {
                    let at = (cel.y + y) * width + cel.x + x
                    image[at] = AsepriteBlend.over(image[at], color(raw, y * cel.width + x, frame, layer), opacity, layer.mode)
                }
            }
        }
        return image
    }

    private func pixels(_ cel: Cel, _ frame: Int) throws -> [UInt8] {
        let size = cel.width * cel.height * depth
        guard cel.isPacked else { return Array(bytes[cel.data.lowerBound..<cel.data.lowerBound + size]) }
        guard let raw = LoomInflater.zlib(Array(bytes[cel.data]), expected: size) else { throw LoomAsepriteError("a picture in frame \(frame) is damaged") }
        return raw
    }

    private func color(_ raw: [UInt8], _ index: Int, _ frame: Int, _ layer: Layer) -> UInt32 {
        switch depth {
        case 4: return AsepriteBlend.color(raw[index * 4], raw[index * 4 + 1], raw[index * 4 + 2], raw[index * 4 + 3])
        case 2: return AsepriteBlend.color(raw[index * 2], raw[index * 2], raw[index * 2], raw[index * 2 + 1])
        default: return Int(raw[index]) == clear && !layer.isBackground ? 0 : palettes[frame][Int(raw[index])]
        }
    }
}
