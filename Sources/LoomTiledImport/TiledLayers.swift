import Foundation
import LoomGame

extension LoomTiledParser {
    mutating func file(_ path: String, root: String) throws -> Object {
        if let known = files[path] { return known }
        guard let load else { throw LoomTilemapError("\(path) is a file of its own; embed it in the map") }
        guard files.count < LoomTiled.maxFiles else { throw LoomTilemapError("map uses more than \(LoomTiled.maxFiles) files") }
        let text = try load(path)
        guard text.utf8.count <= remainingBytes else { throw LoomTilemapError("map and its files exceed \(LoomTiled.maxBytes) bytes") }
        remainingBytes -= text.utf8.count
        let object = try TiledDocument.object(Data(text.utf8), root: root, name: path)
        guard object["source"] == nil else { throw LoomTilemapError("\(path) refers to another tileset") }
        files[path] = object
        return object
    }

    static func joined(_ path: String, to file: String) throws -> String {
        guard !path.isEmpty, path.utf8.count <= LoomTiled.maxString, !path.hasPrefix("/"), !path.hasPrefix("\\"), !path.contains(":"),
              !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw LoomTilemapError("\(path.prefix(64)) is not a relative path") }
        var parts = file.split(separator: "/").dropLast().map(String.init)
        for part in path.split(whereSeparator: { $0 == "/" || $0 == "\\" }) where part != "." {
            if part == "..", let last = parts.last, last != ".." { parts.removeLast() } else { parts.append(String(part)) }
        }
        return parts.joined(separator: "/")
    }

    mutating func withTemplate(_ object: Object) throws -> Object {
        guard let path = try Self.string(object, "template"), load != nil else { return object }
        let name = try Self.joined(path, to: ""), template = try file(name, root: "template")
        guard var result = template["object"] as? Object else { throw LoomTilemapError("template \(name) has no object") }
        if let gid = result["gid"].flatMap(Self.number) {
            guard let source = try (template["tileset"] as? Object).flatMap({ try Self.string($0, "source") }), let whole = UInt32(exactly: gid) else {
                throw LoomTilemapError("template \(name) has a tile without a tileset")
            }
            let first = try Self.int(template["tileset"] as? Object ?? [:], "firstgid", 1...Int(LoomTilemap.gidMask)) ?? 1
            let tile = Int(whole & LoomTilemap.gidMask) - first, set = try Self.joined(source, to: name)
            guard let known = firstGids[set], tile >= 0, known + tile <= Int(LoomTilemap.gidMask) else { throw LoomTilemapError("template \(name) uses \(set), which the map doesn't") }
            result["gid"] = NSNumber(value: Double(whole & ~LoomTilemap.gidMask | UInt32(known + tile)))
        }
        let own = try Self.properties(object), inherited = try Self.properties(result)
        result.merge(object) { $1 }
        if !inherited.isEmpty { result["properties"] = inherited.merging(own) { $1 } as Object }
        return result
    }

    func imageName(_ reference: String, path: String?) throws -> String {
        guard let path else { return Self.lastPathComponent(reference) }
        return try TiledResources.resolve(reference, relativeTo: path)
    }

    func tilePicture(_ tile: Object, path: String?) throws -> LoomTilePicture? {
        guard let image = try Self.string(tile, "image"), !image.isEmpty else { return nil }
        let range = 1...LoomTiled.maxPixelSize, place = 0...LoomTiled.maxImageSize
        let width = try Self.int(tile, "width", range) ?? Self.requiredInt(tile, "imagewidth", range)
        let height = try Self.int(tile, "height", range) ?? Self.requiredInt(tile, "imageheight", range)
        return LoomTilePicture(image: try imageName(image, path: path), x: try Self.int(tile, "x", place) ?? 0, y: try Self.int(tile, "y", place) ?? 0, width: width, height: height)
    }

    static func frames(_ tile: Object) throws -> [LoomTileFrame] {
        guard let list = try array(tile, "animation") else { return [] }
        guard list.count <= LoomTilemap.maxFrames else { throw LoomTilemapError("tile animation has more than \(LoomTilemap.maxFrames) frames") }
        let frames = try list.map { item in
            guard let frame = item as? Object else { throw LoomTilemapError("animation frame must be an object") }
            return LoomTileFrame(tile: UInt32(try requiredInt(frame, "tileid", 0...LoomTilemap.maxCells)), milliseconds: Int32(try requiredInt(frame, "duration", 0...3_600_000)))
        }
        return frames.contains { $0.milliseconds > 0 } ? frames : []
    }

    func placedTile(_ object: Object, offset: SIMD2<Float>) throws -> LoomPlacedTile? {
        guard let value = object["gid"], let number = Self.number(value), let gid = UInt32(exactly: number), gid & LoomTilemap.gidMask != 0,
              try Self.bool(object, "visible") ?? true else { return nil }
        let masked = Int(gid & LoomTilemap.gidMask)
        let anchor = objectAnchors.filter { $0.key <= masked }.max { $0.key < $1.key }?.value ?? SIMD2(0, 1)
        var tile = LoomPlacedTile(gid: gid, x: (try Self.float(object, "x") ?? 0) + offset.x, y: (try Self.float(object, "y") ?? 0) + offset.y,
                                  width: try Self.float(object, "width") ?? 0, height: try Self.float(object, "height") ?? 0, anchor: anchor)
        guard tile.width > 0, tile.height > 0 else { return nil }
        tile.rotation = try Self.float(object, "rotation") ?? 0
        return tile
    }

    static func fromTop(_ tiles: [LoomPlacedTile]) -> [LoomPlacedTile] {
        tiles.enumerated().sorted { ($0.element.y, $0.offset) < ($1.element.y, $1.offset) }.map(\.element)
    }

    static func shape(_ object: Object) throws -> (LoomMapObject.Shape, [SIMD2<Float>]) {
        if object["gid"] != nil { return (.tile, []) }
        if try bool(object, "point") == true { return (.point, []) }
        if try bool(object, "ellipse") == true { return (.ellipse, []) }
        if object["text"] != nil { return (.text, []) }
        for (key, shape) in [("polygon", LoomMapObject.Shape.polygon), ("polyline", .polyline)] {
            guard let list = try array(object, key) else { continue }
            guard list.count <= LoomTilemap.maxObjectPoints else { throw LoomTilemapError("object has more than \(LoomTilemap.maxObjectPoints) points") }
            return (shape, try list.map { item in
                guard let point = item as? Object else { throw LoomTilemapError("\(key) point must be an object") }
                return SIMD2(try float(point, "x") ?? 0, try float(point, "y") ?? 0)
            })
        }
        return (.rectangle, [])
    }

    static func colorNumber(_ object: Object, _ key: String) throws -> UInt32? {
        guard let text = try string(object, key), !text.isEmpty else { return nil }
        let isMarked = text.hasPrefix("#"), digits = isMarked ? text.dropFirst() : text[...]
        guard isMarked || key == "transparentcolor", digits.utf8.count == 6 || digits.utf8.count == 8, digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else { throw LoomTilemapError("\(key) must be a color such as #ff8000") }
        return digits.utf8.count == 6 ? value << 8 | 0xFF : value << 8 | value >> 24
    }

    static func transparentColor(_ object: Object) throws -> UInt32? {
        try colorNumber(object, "transparentcolor").map { $0 | 0xFF }
    }

    static func product(_ a: UInt32, _ b: UInt32) -> UInt32 {
        guard a != LoomTilemap.untinted else { return b }
        guard b != LoomTilemap.untinted else { return a }
        var product: UInt32 = 0
        for shift: UInt32 in [24, 16, 8, 0] {
            let value = (a >> shift & 255) * (b >> shift & 255) + 127
            product |= (value / 255) << shift
        }
        return product
    }
}
