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

public struct LoomPixelRect: Hashable {
    public let x: Int
    public let y: Int
    public let width: Int
    public let height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        (self.x, self.y, self.width, self.height) = (x, y, width, height)
    }
}

public struct LoomGameAtlas {
    public let key: String
    public let image: String
    let art: LoomPixelArt?

    public var isDrawnInDocument: Bool { art != nil }
    public func pixels() -> LoomGamePixels? { art.flatMap { LoomGamePixels(width: $0.width, height: $0.height, bytes: $0.premultipliedRGBA()) } }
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
    }

    public static let chunkDrawsPerFrame = 6

    public let chunks: [Chunk]
    public let atlases: [LoomGameAtlas]
    public let chunkWidth: Int
    public let chunkHeight: Int
    private let map: LoomTilemap
    private let draw: Set<String>?
    private let columns: Int

    init(_ t: LoomGameRules2D.Tilemap, visible: CGRect, arts: [String: LoomPixelArt]) {
        let layout = t.layout, columns = layout.columns
        (map, draw, self.columns) = (t.map, t.draw, columns)
        (chunkWidth, chunkHeight) = (P2TileLayout.chunkTiles * t.map.tileWidth, P2TileLayout.chunkTiles * t.map.tileHeight)
        atlases = zip(t.atlasKeys, t.map.tilesets).map { LoomGameAtlas(key: $0, image: $1.image, art: arts[$0]) }
        guard let range = layout.chunks(in: visible), range.x <= range.z, range.y <= range.w else {
            chunks = []
            return
        }
        chunks = (Int(range.y)...Int(range.w)).flatMap { cy in
            (Int(range.x)...Int(range.z)).map { cx in
                Chunk(index: cy * columns + cx, frame: layout.chunkFrame(cx, cy), change: t.changes[cy * columns + cx])
            }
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
        let n = P2TileLayout.chunkTiles, left = chunk.index % columns * n, top = chunk.index / columns * n
        guard var sheet = P2TileSheet(part, width: width, height: height) else { return nil }
        for layer in map.layers where layer.visible && layer.hasValidExtent && (draw?.contains(layer.name) ?? true) {
            for y in top..<max(top, min(top + n, layer.height)) {
                for x in left..<max(left, min(left + n, layer.width)) {
                    let gid = layer.gids[y * layer.width + x]
                    guard gid != 0, let (k, local) = map.tileset(for: gid), atlases.indices.contains(k), let atlas = atlases[k] else { continue }
                    let tiles = map.tilesets[k], source = tiles.sourceRect(local: local)
                    guard P2Atlas.contains(source, width: atlas.width, height: atlas.height) else { continue }
                    sheet.draw(atlas, LoomPixelRect(x: source.x, y: source.y, width: source.width, height: source.height),
                               x: (x - left) * map.tileWidth, y: (y - top + 1) * map.tileHeight - tiles.tileHeight, flips: gid, opacity: layer.opacity)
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

    mutating func draw(_ atlas: LoomGamePixels, _ part: LoomPixelRect, x: Int, y: Int, flips: UInt32, opacity: Float) {
        let turned = flips & LoomTilemap.flipDiagonal != 0, mirrored = flips & LoomTilemap.flipHorizontal != 0, upsideDown = flips & LoomTilemap.flipVertical != 0
        let tileWidth = turned ? part.height : part.width, tileHeight = turned ? part.width : part.height
        let left = x + (part.width - tileWidth) / 2, top = y + (part.height - tileHeight) / 2
        let alpha = Int((min(1, max(0, opacity)) * 255).rounded()), columns = across.pixels(left, tileWidth)
        guard alpha > 0 else { return }
        let pixels = atlas.bytes, start = mirrored ? tileWidth - 1 : 0, step = (turned ? atlas.width : 1) * (mirrored ? -4 : 4)
        let isCopied = isTexelWide && !turned && !mirrored && alpha == 255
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
                if below == 0 {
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

    public func tilemap(of element: Element) -> LoomTilemapPicture? {
        for w in worlds {
            guard let i = w.game.tilemapIndex[ObjectIdentifier(element)], w.game.tilemaps[i].element === element else { continue }
            return LoomTilemapPicture(w.game.tilemaps[i], visible: w.visibleRect(), arts: w.game.arts)
        }
        return nil
    }
}
