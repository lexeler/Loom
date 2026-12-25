import Foundation
import LoomCore
import LoomGame

public struct LoomGamePixels {
    public let width: Int
    public let height: Int
    public let bytes: [UInt8]

    public init?(width: Int, height: Int, bytes: [UInt8]) {
        guard width > 0, height > 0, bytes.count == width * height * 4 else { return nil }
        (self.width, self.height, self.bytes) = (width, height, bytes)
    }

    public func scaled(_ part: LoomPixelRect, width: Int, height: Int, flipped: Bool = false) -> LoomGamePixels? {
        guard P2Atlas.contains((part.x, part.y, part.width, part.height), width: self.width, height: self.height), width > 0, height > 0 else { return nil }
        let columns = (0..<width).map { x in
            let column = (2 * x + 1) * part.width / (2 * width)
            return (part.x + (flipped ? part.width - 1 - column : column)) * 4
        }
        var made: [UInt8] = []
        made.reserveCapacity(width * height * 4)
        var row = [UInt8](repeating: 0, count: width * 4), last = -1
        for y in 0..<height {
            let line = part.y + (2 * y + 1) * part.height / (2 * height)
            if line != last {
                let start = line * self.width * 4
                for x in 0..<width {
                    let from = start + columns[x], to = x * 4
                    let red = bytes[from], green = bytes[from + 1], blue = bytes[from + 2], alpha = bytes[from + 3]
                    row[to + 3] = alpha
                    row[to] = red
                    row[to + 1] = green
                    row[to + 2] = blue
                }
                last = line
            }
            made.append(contentsOf: row)
        }
        return LoomGamePixels(width: width, height: height, bytes: made)
    }
}

extension LoomGamePixels {
    public func turned(_ part: LoomPixelRect, width: Int, height: Int, flips: UInt32, degrees: Double) -> LoomGamePixels? {
        guard P2Atlas.contains((part.x, part.y, part.width, part.height), width: self.width, height: self.height), width > 0, height > 0, degrees.isFinite else { return nil }
        let box = Self.box(width: width, height: height, degrees: degrees), angle = degrees * .pi / 180, c = cos(angle), s = sin(angle)
        guard box.width * box.height <= 1 << 24 else { return nil }
        let isTurned = flips & LoomTilemap.flipDiagonal != 0, isMirrored = flips & LoomTilemap.flipHorizontal != 0, isUpsideDown = flips & LoomTilemap.flipVertical != 0
        var made = [UInt8](repeating: 0, count: box.width * box.height * 4)
        for y in 0..<box.height {
            for x in 0..<box.width {
                let dx = Double(x) + 0.5 - Double(box.width) / 2, dy = Double(y) + 0.5 - Double(box.height) / 2
                let along = dx * c + dy * s, upright = dy * c - dx * s
                let across = along / Double(width), down = upright / Double(height)
                var u = across + 0.5, v = down + 0.5
                guard u >= 0, u < 1, v >= 0, v < 1 else { continue }
                if isMirrored { u = 1 - u }
                if isUpsideDown { v = 1 - v }
                if isTurned { swap(&u, &v) }
                let column = part.x + min(part.width - 1, Int(u * Double(part.width))), row = part.y + min(part.height - 1, Int(v * Double(part.height)))
                let from = (row * self.width + column) * 4, to = (y * box.width + x) * 4
                for channel in 0..<4 { made[to + channel] = bytes[from + channel] }
            }
        }
        return LoomGamePixels(width: box.width, height: box.height, bytes: made)
    }

    public func inked(_ ink: LoomTileInk) -> LoomGamePixels {
        guard ink != .plain else { return self }
        let factors = ink.factors.map { $0 * ink.opacity }
        var bytes = bytes
        for at in stride(from: 0, to: bytes.count, by: 4) {
            let isHidden = ink.hides(bytes, at: at)
            for channel in 0..<4 { bytes[at + channel] = isHidden ? 0 : UInt8((Int(bytes[at + channel]) * factors[channel] + 32_512) / 65_025) }
        }
        return LoomGamePixels(width: width, height: height, bytes: bytes) ?? self
    }

    public static func box(width: Int, height: Int, degrees: Double) -> (width: Int, height: Int) {
        guard degrees.truncatingRemainder(dividingBy: 180) != 0 else { return (width, height) }
        guard degrees.truncatingRemainder(dividingBy: 90) != 0 else { return (height, width) }
        let c = abs(cos(degrees * .pi / 180)), s = abs(sin(degrees * .pi / 180)), w = Double(width), h = Double(height)
        return (Int((w * c + h * s).rounded(.up)), Int((w * s + h * c).rounded(.up)))
    }
}

public struct LoomPixelRect: Hashable {
    public let x: Int
    public let y: Int
    public let width: Int
    public let height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        (self.x, self.y, self.width, self.height) = (x, y, width, height)
    }
}

public struct LoomSceneryClock {
    private(set) var time = 0.0
    private var last: Double?

    public init() {}

    public mutating func advance(to now: Double, by scale: Double) -> Double {
        time += min(0.25, max(0, now - (last ?? now))) * scale
        last = now
        return time
    }
}

public struct LoomGameAtlas {
    public let key: String
    public let image: String
    let art: LoomPixelArt?

    public var isDrawnInDocument: Bool { art != nil }
    public func pixels() -> LoomGamePixels? { art.flatMap { LoomGamePixels(width: $0.width, height: $0.height, bytes: $0.premultipliedRGBA()) } }
}

public struct LoomTileInk: Hashable {
    static let plain = LoomTileInk(clear: nil, tint: LoomTilemap.untinted)

    let clear: UInt32?
    let tint: UInt32

    var opacity: Int { Int(tint & 255) }
    var factors: [Int] { [24, 16, 8].map { Int(tint >> $0 & 255) } + [255] }

    func hides(_ pixels: [UInt8], at start: Int) -> Bool {
        guard let clear, pixels[start + 3] == 255 else { return false }
        return UInt32(pixels[start]) << 16 | UInt32(pixels[start + 1]) << 8 | UInt32(pixels[start + 2]) == clear >> 8
    }
}

struct P2PictureBudget<Key: Hashable> {
    let most: Int
    private(set) var bytes = 0
    private var known: [Key: (bytes: Int, turn: Int)] = [:]
    private var turn = 0

    init(most: Int) { self.most = most }

    mutating func admits(_ key: Key, _ size: Int) -> Bool {
        guard known[key] == nil else {
            known[key]?.turn = turn
            return true
        }
        guard size <= most - bytes else { return false }
        known[key] = (size, turn)
        bytes += size
        return true
    }

    mutating func finish() -> [Key] {
        defer { turn += 1 }
        guard bytes > most / 2 else { return [] }
        let old = known.filter { $0.value.turn != turn }
        for (key, picture) in old {
            known[key] = nil
            bytes -= picture.bytes
        }
        return Array(old.keys)
    }

    mutating func clear() { (known, bytes) = ([:], 0) }
}

public struct LoomSpritePicture {
    public let atlas: LoomGameAtlas
    public let part: LoomPixelRect
    public let flipped: Bool
}

public struct LoomTilemapPicture {
    public struct Chunk {
        public let index: Int
        public let frame: CGRect
        public let change: Int
        public let part: Int
    }

    public struct Tile {
        public let sheet: Int
        public let part: LoomPixelRect
        public let frame: CGRect
        public let flips: UInt32
        public let opacity: Double
        public let ink: LoomTileInk
        public let degrees: Double
        let pivot: CGPoint

        public func pixelSize(scale: CGFloat, limit: Int) -> (width: Int, height: Int) {
            let longest = max(frame.width, frame.height) * scale
            guard longest.isFinite, longest > 0 else { return (1, 1) }
            let scale = scale * min(1, CGFloat(limit) / longest)
            return (max(1, Int((frame.width * scale).rounded())), max(1, Int((frame.height * scale).rounded())))
        }

        public func turnedFrame(width: Int, height: Int) -> CGRect {
            guard degrees != 0, width > 0, height > 0 else { return frame }
            let angle = degrees * .pi / 180, x = frame.midX - pivot.x, y = frame.midY - pivot.y, c = CGFloat(cos(angle)), s = CGFloat(sin(angle))
            let box = LoomGamePixels.box(width: width, height: height, degrees: degrees), pixel = max(frame.width, frame.height) / CGFloat(max(width, height))
            let size = CGSize(width: CGFloat(box.width) * pixel, height: CGFloat(box.height) * pixel)
            return CGRect(x: pivot.x + x * c - y * s - size.width / 2, y: pivot.y + x * s + y * c - size.height / 2, width: size.width, height: size.height)
        }
    }

    public struct Backdrop {
        static let mostRepeats = 1024

        public let sheet: Int
        public let opacity: Double
        public let ink: LoomTileInk
        let origin: CGPoint
        let scale: CGFloat
        let visible: CGRect
        let repeats: (x: Bool, y: Bool)

        public func frames(width: Int, height: Int) -> [CGRect] {
            let size = CGSize(width: CGFloat(width) * scale, height: CGFloat(height) * scale)
            guard size.width > 0, size.height > 0, visible.width > 0, visible.height > 0 else { return [] }
            func places(_ origin: CGFloat, _ length: CGFloat, _ low: CGFloat, _ high: CGFloat, _ repeats: Bool) -> [CGFloat] {
                guard repeats else { return origin < high && origin + length > low ? [origin] : [] }
                let first = ((low - origin) / length).rounded(.down), last = ((high - origin) / length).rounded(.up)
                guard first.isFinite, last.isFinite, last - first <= CGFloat(Self.mostRepeats) else { return [] }
                return (0..<Int(last - first)).map { origin + (first + CGFloat($0)) * length }
            }
            let columns = places(origin.x, size.width, visible.minX, visible.maxX, repeats.x), rows = places(origin.y, size.height, visible.minY, visible.maxY, repeats.y)
            guard columns.count * rows.count <= Self.mostRepeats else { return [] }
            return rows.flatMap { y in columns.map { CGRect(origin: CGPoint(x: $0, y: y), size: size) } }
        }
    }

    public enum Part {
        case chunks([Chunk])
        case tiles([Tile])
        case backdrop(Backdrop)
    }

    public static let chunkDrawsPerFrame = 6
    static let mostMovingTiles = 1 << 14

    public private(set) var parts: [Part] = []
    public private(set) var nextFrame: Double?
    public let atlases: [LoomGameAtlas]
    public let chunkWidth: Int
    public let chunkHeight: Int
    private let map: LoomTilemap
    private let plan: P2MapPlan
    private let columns: Int
    private var moves = 0

    public var chunks: [Chunk] {
        parts.flatMap { part in
            guard case let .chunks(chunks) = part else { return [Chunk]() }
            return chunks
        }
    }

    init(_ t: LoomGameRules2D.Tilemap, visible: CGRect, isFollowed: Bool = false, arts: [String: LoomPixelArt], time: Double = 0) {
        let layout = t.layout, columns = layout.columns
        (map, plan, self.columns) = (t.map, t.plan, columns)
        (chunkWidth, chunkHeight) = (P2TileLayout.chunkTiles * t.map.tileWidth, P2TileLayout.chunkTiles * t.map.tileHeight)
        atlases = t.plan.sheets.map { sheet in
            let key = sheet.tileset.map { t.atlasKeys[$0] } ?? t.pictureKeys[sheet.image] ?? "image:" + sheet.image
            return LoomGameAtlas(key: key, image: sheet.image, art: arts[key])
        }
        let scale = CGFloat(t.scale), local = visible.offsetBy(dx: -t.origin.x, dy: -t.origin.y)
        func moved(_ shift: P2MapPlan.Shift) -> CGPoint {
            var place = CGPoint(x: CGFloat(shift.offset.x) * scale, y: CGFloat(shift.offset.y) * scale)
            guard isFollowed else { return place }
            place.x += (local.midX - CGFloat(t.map.parallaxOrigin.x) * scale) * CGFloat(1 - shift.parallax.x)
            place.y += (local.midY - CGFloat(t.map.parallaxOrigin.y) * scale) * CGFloat(1 - shift.parallax.y)
            return place
        }
        for (index, part) in t.plan.parts.enumerated() {
            switch part {
            case let .tiles(_, shift):
                let by = moved(shift)
                guard let range = layout.chunks(in: visible.offsetBy(dx: -by.x, dy: -by.y)), range.x <= range.z, range.y <= range.w else {
                    parts.append(.chunks([]))
                    continue
                }
                parts.append(.chunks((Int(range.y)...Int(range.w)).flatMap { cy in
                    (Int(range.x)...Int(range.z)).map { cx in
                        Chunk(index: cy * columns + cx, frame: layout.chunkFrame(cx, cy).offsetBy(dx: by.x, dy: by.y), change: t.changes[cy * columns + cx], part: index)
                    }
                }))
            case let .frames(layer, shift):
                parts.append(.tiles(moving(t.map.layers[layer], at: moved(shift), scale: scale, visible: local, time: time)))
            case let .placed(i):
                let group = t.map.placed[i]
                parts.append(.tiles(placed(group, at: moved(P2MapPlan.Shift(parallax: group.parallax)), scale: scale, visible: local, time: time)))
            case let .picture(i):
                let picture = t.map.pictures[i]
                guard let sheet = t.plan.index(of: picture) else {
                    parts.append(.tiles([]))
                    continue
                }
                parts.append(.backdrop(Backdrop(sheet: sheet, opacity: Double(picture.opacity), ink: LoomTileInk(clear: picture.transparentColor, tint: picture.tint), origin: moved(P2MapPlan.Shift(offset: picture.offset, parallax: picture.parallax)),
                                                scale: scale, visible: local, repeats: (picture.repeatsX, picture.repeatsY))))
            }
        }
    }

    private mutating func shown(_ gid: UInt32, at time: Double) -> UInt32 {
        guard plan.animated.contains(gid & LoomTilemap.gidMask), let (now, wait) = P2MapPlan.frame(gid, in: map, at: time) else { return gid }
        nextFrame = min(nextFrame ?? .infinity, wait)
        return now
    }

    private mutating func moving(_ layer: LoomTileLayer, at place: CGPoint, scale: CGFloat, visible: CGRect, time: Double) -> [Tile] {
        let width = CGFloat(map.tileWidth) * scale, height = CGFloat(map.tileHeight) * scale, over = plan.overhang
        func cells(_ low: CGFloat, _ high: CGFloat, _ size: CGFloat, _ before: Int, _ after: Int, _ count: Int) -> Range<Int> {
            guard size > 0, low.isFinite, high.isFinite, low < high else { return 0..<0 }
            let first = min(CGFloat(count), max(0, (low / size).rounded(.down) - CGFloat(before))), last = min(CGFloat(count), max(0, (high / size).rounded(.up) + CGFloat(after)))
            return Int(first)..<max(Int(first), Int(last))
        }
        let columns = cells(visible.minX - place.x, visible.maxX - place.x, width, over.right, over.left, layer.width)
        let rows = cells(visible.minY - place.y, visible.maxY - place.y, height, over.down, over.up, layer.height)
        var tiles: [Tile] = []
        for y in ordered(rows, map.drawsUpwards) {
            for x in ordered(columns, map.drawsLeftwards) {
                let gid = layer.gids[y * layer.width + x]
                guard gid != 0, plan.animated.contains(gid & LoomTilemap.gidMask) else { continue }
                guard moves < Self.mostMovingTiles else { return tiles }
                moves += 1
                let now = shown(gid, at: time)
                guard let source = plan.source(now, in: map) else { continue }
                let size = CGSize(width: CGFloat(source.part.width) * scale, height: CGFloat(source.part.height) * scale)
                let corner = CGPoint(x: place.x + CGFloat(x) * width + CGFloat(source.offset.x) * scale, y: place.y + CGFloat(y + 1) * height - size.height + CGFloat(source.offset.y) * scale)
                tiles.append(Tile(sheet: source.sheet, part: source.part, frame: CGRect(origin: corner, size: size), flips: now & ~LoomTilemap.gidMask, opacity: Double(layer.opacity), ink: LoomTileInk(clear: source.clear, tint: layer.tint), degrees: 0, pivot: .zero))
            }
        }
        return tiles
    }

    private func ordered(_ range: Range<Int>, _ isReversed: Bool) -> StrideTo<Int> {
        isReversed ? stride(from: range.upperBound - 1, to: range.lowerBound - 1, by: -1) : stride(from: range.lowerBound, to: range.upperBound, by: 1)
    }

    private mutating func placed(_ group: LoomPlacedTiles, at place: CGPoint, scale: CGFloat, visible: CGRect, time: Double) -> [Tile] {
        group.tiles.compactMap { tile in
            let pivot = CGPoint(x: place.x + CGFloat(tile.x) * scale, y: place.y + CGFloat(tile.y) * scale), reach = CGFloat(tile.width + tile.height) * scale
            guard pivot.x + reach > visible.minX, pivot.x - reach < visible.maxX, pivot.y + reach > visible.minY, pivot.y - reach < visible.maxY else { return nil }
            let now = shown(tile.gid, at: time)
            guard let source = plan.source(now, in: map), source.part.width > 0, source.part.height > 0 else { return nil }
            let size = CGSize(width: CGFloat(tile.width) * scale, height: CGFloat(tile.height) * scale)
            let offset = CGPoint(x: CGFloat(source.offset.x) * size.width / CGFloat(source.part.width), y: CGFloat(source.offset.y) * size.height / CGFloat(source.part.height))
            let frame = CGRect(x: pivot.x - CGFloat(tile.anchor.x) * size.width + offset.x, y: pivot.y - CGFloat(tile.anchor.y) * size.height + offset.y, width: size.width, height: size.height)
            return Tile(sheet: source.sheet, part: source.part, frame: frame, flips: now & ~LoomTilemap.gidMask, opacity: Double(group.opacity), ink: LoomTileInk(clear: source.clear, tint: group.tint), degrees: Double(tile.rotation), pivot: pivot)
        }
    }

    public func pixels(of chunk: Chunk, _ part: LoomPixelRect, width: Int, height: Int, atlases: [LoomGamePixels?]) -> LoomGamePixels? {
        guard let drawn = drawn(chunk, part, width: width, height: height, atlases: atlases) else { return nil }
        guard (drawn.width, drawn.height) != (width, height) else { return drawn }
        return drawn.scaled(LoomPixelRect(x: 0, y: 0, width: drawn.width, height: drawn.height), width: width, height: height)
    }

    func drawn(_ chunk: Chunk, _ part: LoomPixelRect, width: Int, height: Int, atlases: [LoomGamePixels?]) -> LoomGamePixels? {
        let isEnlarged = width * height >= 2 * part.width * part.height
        let width = isEnlarged ? min(width, part.width) : width, height = isEnlarged ? min(height, part.height) : height
        let n = P2TileLayout.chunkTiles, left = chunk.index % columns * n, top = chunk.index / columns * n, over = plan.overhang
        guard var sheet = P2TileSheet(part, width: width, height: height), plan.parts.indices.contains(chunk.part), case let .tiles(layers, _) = plan.parts[chunk.part] else { return nil }
        for layer in layers.map({ map.layers[$0] }) {
            let rows = max(0, top - over.down)..<max(top, min(top + n + over.up, layer.height)), cells = max(0, left - over.right)..<max(left, min(left + n + over.left, layer.width))
            for y in ordered(rows, map.drawsUpwards) {
                for x in ordered(cells, map.drawsLeftwards) {
                    let gid = layer.gids[y * layer.width + x]
                    guard gid != 0, plan.animated.isEmpty || !plan.animated.contains(gid & LoomTilemap.gidMask), let source = plan.source(gid, in: map),
                          atlases.indices.contains(source.sheet), let atlas = atlases[source.sheet] else { continue }
                    let part = source.part
                    guard P2Atlas.contains((part.x, part.y, part.width, part.height), width: atlas.width, height: atlas.height) else { continue }
                    sheet.draw(atlas, part, x: (x - left) * map.tileWidth + source.offset.x, y: (y - top + 1) * map.tileHeight - part.height + source.offset.y, flips: gid, opacity: layer.opacity, ink: LoomTileInk(clear: source.clear, tint: layer.tint))
                }
            }
        }
        return sheet.isEmpty ? nil : LoomGamePixels(width: width, height: height, bytes: sheet.bytes)
    }
}

struct P2TileSheet {
    private struct Axis {
        let texels: [Int]
        private let first: Int
        private let starts: [Int]

        init(_ first: Int, _ length: Int, _ count: Int) {
            self.first = first
            let texels = (0..<count).map { first + (2 * $0 + 1) * length / (2 * count) }
            var starts = [Int](repeating: count, count: length + 1), next = 0
            for texel in 0..<length {
                while next < count, texels[next] < first + texel { next += 1 }
                starts[texel] = next
            }
            (self.texels, self.starts) = (texels, starts)
        }

        func pixels(_ from: Int, _ length: Int) -> Range<Int> {
            let last = starts.count - 1, low = starts[min(last, max(0, from - first))]
            return low..<max(low, starts[min(last, max(0, from + length - first))])
        }
    }

    private let across: Axis
    private let down: Axis
    private let width: Int
    private let isTexelWide: Bool
    private(set) var bytes: [UInt8]
    private(set) var isEmpty = true

    init?(_ part: LoomPixelRect, width: Int, height: Int) {
        guard part.width > 0, part.height > 0, width > 0, height > 0 else { return nil }
        (across, down) = (Axis(part.x, part.width, width), Axis(part.y, part.height, height))
        self.width = width
        isTexelWide = width == part.width
        bytes = [UInt8](repeating: 0, count: width * height * 4)
    }

    mutating func draw(_ atlas: LoomGamePixels, _ part: LoomPixelRect, x: Int, y: Int, flips: UInt32, opacity: Float, ink: LoomTileInk = .plain) {
        let turned = flips & LoomTilemap.flipDiagonal != 0, mirrored = flips & LoomTilemap.flipHorizontal != 0, upsideDown = flips & LoomTilemap.flipVertical != 0
        let tileWidth = turned ? part.height : part.width, tileHeight = turned ? part.width : part.height
        let left = x + (part.width - tileWidth) / 2, top = y + (part.height - tileHeight) / 2
        let isPlain = ink == .plain, factors = isPlain ? [] : ink.factors
        let alpha = Int((min(1, max(0, opacity)) * Float(ink.opacity)).rounded()), columns = across.pixels(left, tileWidth)
        guard alpha > 0 else { return }
        let pixels = atlas.bytes, start = mirrored ? tileWidth - 1 : 0, step = (turned ? atlas.width : 1) * (mirrored ? -4 : 4)
        let isCopied = isTexelWide && !turned && !mirrored && alpha == 255 && isPlain
        for row in down.pixels(top, tileHeight) {
            let line = down.texels[row] - top, v = upsideDown ? tileHeight - 1 - line : line
            let first = ((part.y + (turned ? start : v)) * atlas.width + part.x + (turned ? v : start)) * 4
            if isCopied, let column = columns.first {
                let from = first + (across.texels[column] - left) * 4
                let to = (row * width + column) * 4, count = columns.count * 4
                if stride(from: from + 3, to: from + count, by: 4).allSatisfy({ pixels[$0] == 255 }) {
                    bytes.replaceSubrange(to..<to + count, with: pixels[from..<from + count])
                    isEmpty = false
                    continue
                }
            }
            for column in columns {
                let from = first + (across.texels[column] - left) * step, to = (row * width + column) * 4
                let below = 255 * 255 - Int(pixels[from + 3]) * alpha
                if !isPlain, below < 255 * 255 {
                    if ink.hides(pixels, at: from) { continue }
                    for channel in 0..<4 {
                        let value = (Int(pixels[from + channel]) * factors[channel] + 127) / 255
                        bytes[to + channel] = UInt8(min(255, (value * alpha * 255 + Int(bytes[to + channel]) * below + 32_512) / 65_025))
                    }
                } else if below == 0 {
                    let red = pixels[from], green = pixels[from + 1], blue = pixels[from + 2]
                    bytes[to + 3] = pixels[from + 3]
                    bytes[to] = red
                    bytes[to + 1] = green
                    bytes[to + 2] = blue
                } else if below < 255 * 255 {
                    for channel in 0..<4 {
                        bytes[to + channel] = UInt8(min(255, (Int(pixels[from + channel]) * alpha * 255 + Int(bytes[to + channel]) * below + 32_512) / 65_025))
                    }
                } else { continue }
                isEmpty = false
            }
        }
    }
}

extension LoomPhysicsSimulation {
    public func camera(of container: Element) -> (offset: CGPoint, zoom: CGFloat)? {
        guard container.style.physics != .null, let shown = worlds.first(where: { $0.container === container })?.cameraView else { return nil }
        let origin = shown.contentOrigin, zoom = CGFloat(shown.zoom)
        return (CGPoint(x: -origin.x * zoom, y: -origin.y * zoom), zoom)
    }

    public func sprite(of element: Element) -> LoomSpritePicture? {
        for w in worlds {
            guard let i = w.game.spriteIndex[ObjectIdentifier(element)], w.game.sprites[i].element === element else { continue }
            let s = w.game.sprites[i], r = s.sheet.sourceRect(frame: s.animator.frame(in: s.sheet))
            return LoomSpritePicture(atlas: LoomGameAtlas(key: s.atlas, image: s.sheet.image, art: w.game.arts[s.atlas]),
                                     part: LoomPixelRect(x: r.x, y: r.y, width: r.width, height: r.height), flipped: w.facesLeft(s))
        }
        return nil
    }

    public func timeScale(of element: Element) -> Double {
        guard let world = worlds.first(where: { $0.game.tilemapIndex[ObjectIdentifier(element)] != nil }), !world.config.paused else { return 0 }
        return world.game.clock.timeScale
    }

    public func tilemap(of element: Element, time: Double = 0) -> LoomTilemapPicture? {
        for w in worlds {
            guard let i = w.game.tilemapIndex[ObjectIdentifier(element)], w.game.tilemaps[i].element === element else { continue }
            return LoomTilemapPicture(w.game.tilemaps[i], visible: w.visibleRect(), isFollowed: w.cameraView != nil, arts: w.game.arts, time: time)
        }
        return nil
    }
}
