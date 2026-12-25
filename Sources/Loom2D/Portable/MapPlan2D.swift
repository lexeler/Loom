import Foundation
import LoomGame

struct P2MapPlan {
    struct Shift: Equatable {
        var offset = SIMD2<Float>()
        var parallax = SIMD2<Float>(1, 1)
    }

    enum Part {
        case tiles([Int], Shift)
        case frames(Int, Shift)
        case picture(Int)
        case placed(Int)
    }

    struct Sheet: Hashable {
        let image: String
        let tileset: Int?
        let clear: UInt32?
        let tint: UInt32
    }

    private(set) var parts: [Part] = []
    private(set) var sheets: [Sheet] = []
    private(set) var overhang = (left: 0, right: 0, up: 0, down: 0)
    private(set) var animated: Set<UInt32> = []
    private let holdsPictures: [Bool]
    private var indices: [Sheet: Int] = [:]

    var spreads: Bool { overhang != (0, 0, 0, 0) }
    private(set) var isPlain = false

    static let empty = P2MapPlan(LoomTilemap(width: 1, height: 1, tileWidth: 1, tileHeight: 1), draw: nil)

    init(_ map: LoomTilemap, draw: Set<String>?) {
        holdsPictures = map.tilesets.map { $0.tiles.values.contains { $0.picture != nil } }
        for (k, tileset) in map.tilesets.enumerated() { _ = add(Self.sheet(k, tileset, tint: LoomTilemap.untinted)) }
        for (k, tileset) in map.tilesets.enumerated() {
            for (id, info) in tileset.tiles where !info.frames.isEmpty && map.tileset(for: tileset.firstGid + id)?.index == k { animated.insert(tileset.firstGid + id) }
        }
        measure(map)
        func isDrawn(_ name: String) -> Bool { draw?.contains(name) ?? true }
        for step in map.drawingOrder {
            switch step {
            case let .layer(i):
                let layer = map.layers[i], shift = Shift(offset: layer.offset, parallax: layer.parallax)
                guard layer.visible, layer.hasValidExtent, isDrawn(layer.name) else { continue }
                prepare(map, tint: layer.tint)
                if case let .tiles(known, same)? = parts.last, same == shift {
                    parts[parts.count - 1] = .tiles(known + [i], shift)
                } else {
                    parts.append(.tiles([i], shift))
                }
                if !animated.isEmpty, layer.gids.contains(where: { animated.contains($0 & LoomTilemap.gidMask) }) { parts.append(.frames(i, shift)) }
            case let .picture(i):
                let picture = map.pictures[i]
                guard picture.visible, isDrawn(picture.name) else { continue }
                _ = add(Sheet(image: picture.image, tileset: nil, clear: picture.transparentColor, tint: picture.tint))
                parts.append(.picture(i))
            case let .placed(i):
                guard isDrawn(map.placed[i].name) else { continue }
                prepare(map, tint: map.placed[i].tint)
                parts.append(.placed(i))
            }
        }
        isPlain = hasOnePicture(map)
    }

    private func hasOnePicture(_ map: LoomTilemap) -> Bool {
        guard parts.count <= 1, sheets.count == map.tilesets.count, !sheets.contains(where: { $0.clear != nil || $0.tint != LoomTilemap.untinted }) else { return false }
        guard animated.isEmpty, !spreads, !map.drawsLeftwards, !map.drawsUpwards else { return false }
        guard case let .tiles(_, shift)? = parts.first else { return parts.isEmpty }
        return shift == Shift()
    }

    private mutating func measure(_ map: LoomTilemap) {
        func reach(_ length: Int, _ cell: Int) -> Int { min(64, max(0, (length + cell - 1) / cell)) }
        let (w, h) = (map.tileWidth, map.tileHeight)
        for (k, tileset) in map.tilesets.enumerated() {
            let offset = tileset.offset
            func cover(_ width: Int, _ height: Int) {
                overhang.left = max(overhang.left, reach(-offset.x, w))
                overhang.right = max(overhang.right, reach(offset.x + width - w, w))
                overhang.up = max(overhang.up, reach(height - h - offset.y, h))
                overhang.down = max(overhang.down, reach(offset.y, h))
            }
            if !tileset.image.isEmpty { cover(tileset.tileWidth, tileset.tileHeight) }
            if holdsPictures[k] {
                for case let picture? in tileset.tiles.values.map(\.picture) { cover(picture.width, picture.height) }
            }
        }
    }

    private static func sheet(_ k: Int, _ tileset: LoomTileset, tint: UInt32) -> Sheet {
        Sheet(image: tileset.image, tileset: k, clear: tileset.transparentColor, tint: tint)
    }

    private mutating func prepare(_ map: LoomTilemap, tint: UInt32) {
        guard tint != LoomTilemap.untinted || holdsPictures.contains(true) else { return }
        for (k, tileset) in map.tilesets.enumerated() {
            _ = add(Self.sheet(k, tileset, tint: tint))
            guard holdsPictures[k] else { continue }
            for case let picture? in tileset.tiles.values.map(\.picture) { _ = add(Sheet(image: picture.image, tileset: nil, clear: tileset.transparentColor, tint: tint)) }
        }
    }

    private mutating func add(_ sheet: Sheet) -> Int {
        if let known = indices[sheet] { return known }
        sheets.append(sheet)
        indices[sheet] = sheets.count - 1
        return sheets.count - 1
    }

    func index(of picture: LoomMapPicture) -> Int? {
        indices[Sheet(image: picture.image, tileset: nil, clear: picture.transparentColor, tint: picture.tint)]
    }

    func source(_ gid: UInt32, in map: LoomTilemap, tint: UInt32) -> (sheet: Int, part: LoomPixelRect, offset: SIMD2<Int>)? {
        guard let (k, local) = map.tileset(for: gid) else { return nil }
        let tileset = map.tilesets[k]
        if holdsPictures[k], let picture = tileset.tiles[local]?.picture {
            guard let sheet = indices[Sheet(image: picture.image, tileset: nil, clear: tileset.transparentColor, tint: tint)] else { return nil }
            return (sheet, LoomPixelRect(x: picture.x, y: picture.y, width: picture.width, height: picture.height), tileset.offset)
        }
        let rect = tileset.sourceRect(local: local)
        guard let sheet = tint == LoomTilemap.untinted ? k : indices[Self.sheet(k, tileset, tint: tint)] else { return nil }
        return (sheet, LoomPixelRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height), tileset.offset)
    }

    static func frame(_ gid: UInt32, in map: LoomTilemap, at time: Double) -> (gid: UInt32, wait: Double)? {
        guard let (k, local) = map.tileset(for: gid), let frames = map.tilesets[k].tiles[local]?.frames, !frames.isEmpty else { return nil }
        let total = frames.reduce(0) { $0 + Int($1.milliseconds) }
        guard total > 0, time.isFinite else { return nil }
        var rest = (max(0, time) * 1000).truncatingRemainder(dividingBy: Double(total))
        for frame in frames {
            let length = Double(frame.milliseconds)
            if rest < length { return (map.tilesets[k].firstGid + frame.tile | gid & ~LoomTilemap.gidMask, (length - rest) / 1000) }
            rest -= length
        }
        return (map.tilesets[k].firstGid + frames[0].tile | gid & ~LoomTilemap.gidMask, 0.001)
    }
}
