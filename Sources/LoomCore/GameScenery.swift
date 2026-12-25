import LoomGame

extension LoomGameValues {
    static func tint(_ value: Value?) -> UInt32 { UInt32(int(value, Int(LoomTilemap.untinted), 0...Int(UInt32.max))) }

    private static func pair(_ value: SIMD2<Float>) -> Value { .list([.double(Double(value.x)), .double(Double(value.y))]) }

    private static func pair(_ value: Value?, _ fallback: SIMD2<Float> = .zero) -> SIMD2<Float> {
        guard let list = value?.asList, list.count == 2 else { return fallback }
        return SIMD2(float(list[0], fallback.x), float(list[1], fallback.y))
    }

    static func looks(_ tileset: LoomTileset) -> [(String, Value)] {
        var pairs: [(String, Value)] = []
        if tileset.offset != SIMD2() { pairs.append(("offset", .list([.int(tileset.offset.x), .int(tileset.offset.y)]))) }
        if let color = tileset.transparentColor { pairs.append(("clear", .int(Int(color)))) }
        let tiles = tileset.tiles.sorted { $0.key < $1.key }
        let frames = tiles.filter { !$0.value.frames.isEmpty }, pictures = tiles.compactMap { id, info in info.picture.map { (id, $0) } }
        if !frames.isEmpty {
            pairs.append(("frames", .list(frames.map { id, info in .list([.int(Int(id))] + info.frames.flatMap { [.int(Int($0.tile)), .int(Int($0.milliseconds))] }) })))
        }
        if !pictures.isEmpty {
            pairs.append(("pictures", .list(pictures.map { id, picture in
                .list([.int(Int(id)), .string(picture.image), .int(picture.x), .int(picture.y), .int(picture.width), .int(picture.height)])
            })))
        }
        return pairs
    }

    static func readLooks(_ record: LoomRecord, into tileset: inout LoomTileset) {
        if let offset = record["offset"]?.asList, offset.count == 2 { tileset.offset = SIMD2(int(offset[0], 0, -4096...4096), int(offset[1], 0, -4096...4096)) }
        if let color = record["clear"] { tileset.transparentColor = tint(color) | 0xFF }
        for item in (record["frames"]?.asList ?? []).prefix(65_536) {
            guard let list = item.asList, list.count >= 3, list.count <= LoomTilemap.maxFrames * 2 + 1, list.count % 2 == 1, let id = tile(list[0]) else { continue }
            let frames = stride(from: 1, to: list.count, by: 2).map { LoomTileFrame(tile: UInt32(int(list[$0], 0, 0...(1 << 28) - 1)), milliseconds: Int32(int(list[$0 + 1], 0, 0...3_600_000))) }
            guard frames.contains(where: { $0.milliseconds > 0 }) else { continue }
            tileset.tiles[id, default: LoomTileInfo()].frames = frames
        }
        for item in (record["pictures"]?.asList ?? []).prefix(65_536) {
            guard let list = item.asList, list.count == 6, let id = tile(list[0]) else { continue }
            tileset.tiles[id, default: LoomTileInfo()].picture = LoomTilePicture(image: string(list[1]), x: int(list[2], 0, 0...65_536), y: int(list[3], 0, 0...65_536),
                                                                                width: int(list[4], 1, 1...1024), height: int(list[5], 1, 1...1024))
        }
    }

    private static func tile(_ value: Value) -> UInt32? { value.asInt.flatMap { (0..<1 << 28).contains($0) ? UInt32($0) : nil } }

    static func outline(_ object: LoomMapObject) -> [(String, Value)] {
        var pairs: [(String, Value)] = []
        if object.shape != .rectangle { pairs.append(("shape", .string(object.shape.rawValue))) }
        if object.rotation != 0 { pairs.append(("rotation", .double(Double(object.rotation)))) }
        if !object.points.isEmpty { pairs.append(("points", .list(object.points.map(pair)))) }
        return pairs
    }

    static func readOutline(_ record: LoomRecord, into object: inout LoomMapObject) {
        object.shape = LoomMapObject.Shape(rawValue: string(record["shape"])) ?? .rectangle
        object.rotation = float(record["rotation"])
        object.points = (record["points"]?.asList ?? []).prefix(LoomTilemap.maxObjectPoints).map { pair($0) }
    }

    static func scenery(_ map: LoomTilemap, pixels: [String: Value]) -> [(String, Value)] {
        var pairs: [(String, Value)] = []
        let art = map.singlePictures.sorted().compactMap { name in pixels[name].map { Value.list([.string(name), $0]) } }
        if !art.isEmpty { pairs.append(("art", .list(art))) }
        if !map.steps.isEmpty {
            pairs.append(("steps", .list(map.steps.flatMap { step -> [Value] in
                switch step {
                case let .layer(i): return [.int(0), .int(i)]
                case let .picture(i): return [.int(1), .int(i)]
                case let .placed(i): return [.int(2), .int(i)]
                }
            })))
        }
        if !map.pictures.isEmpty {
            pairs.append(("pictures", .list(map.pictures.map { p in
                .record(LoomRecord(pairs: [
                    ("name", .string(p.name)), ("image", .string(p.image)), ("at", pair(p.offset)), ("parallax", pair(p.parallax)), ("rx", .bool(p.repeatsX)), ("ry", .bool(p.repeatsY)),
                    ("visible", .bool(p.visible)), ("opacity", .double(Double(p.opacity))), ("tint", .int(Int(p.tint))), ("clear", p.transparentColor.map { .int(Int($0)) } ?? .null)
                ]))
            })))
        }
        if !map.placed.isEmpty {
            pairs.append(("placed", .list(map.placed.map { group in
                .record(LoomRecord(pairs: [
                    ("name", .string(group.name)), ("parallax", pair(group.parallax)), ("opacity", .double(Double(group.opacity))), ("tint", .int(Int(group.tint))),
                    ("tiles", .list(group.tiles.map { t -> Value in
                        let numbers = [t.x, t.y, t.width, t.height, t.anchor.x, t.anchor.y, t.rotation] + (t.opacity == 1 ? [] : [t.opacity])
                        return .list([.int(Int(t.gid))] + numbers.map { .double(Double($0)) })
                    }))
                ]))
            })))
        }
        if let color = map.background { pairs.append(("background", .int(Int(color)))) }
        if map.parallaxOrigin != .zero { pairs.append(("origin", pair(map.parallaxOrigin))) }
        if map.drawsLeftwards { pairs.append(("leftwards", .bool(true))) }
        if map.drawsUpwards { pairs.append(("upwards", .bool(true))) }
        return pairs
    }

    static func readScenery(_ record: LoomRecord, into map: inout LoomTilemap) {
        map.pictures = (record["pictures"]?.asList ?? []).prefix(LoomTilemap.maxPictures).compactMap { item in
            guard case let .record(p) = item else { return nil }
            var picture = LoomMapPicture(name: string(p["name"]), image: string(p["image"]), offset: pair(p["at"]))
            picture.parallax = pair(p["parallax"], SIMD2(1, 1))
            (picture.repeatsX, picture.repeatsY) = (p["rx"]?.isTruthy ?? false, p["ry"]?.isTruthy ?? false)
            picture.visible = p["visible"]?.isTruthy ?? true
            picture.opacity = max(0, min(1, float(p["opacity"], 1)))
            picture.tint = tint(p["tint"])
            if let color = p["clear"], color != .null { picture.transparentColor = tint(color) | 0xFF }
            return picture
        }
        var count = 0
        map.placed = (record["placed"]?.asList ?? []).prefix(LoomTilemap.maxObjects).compactMap { item in
            guard case let .record(g) = item else { return nil }
            let tiles = (g["tiles"]?.asList ?? []).prefix(LoomTilemap.maxObjects - count).compactMap { value -> LoomPlacedTile? in
                guard let t = value.asList, t.count == 8 || t.count == 9, let gid = t[0].asInt, gid > 0, gid <= Int(UInt32.max) else { return nil }
                let n = t.dropFirst().map { float($0) }
                guard n[2] > 0, n[3] > 0, n[2] <= 65_536, n[3] <= 65_536 else { return nil }
                var tile = LoomPlacedTile(gid: UInt32(gid), x: n[0], y: n[1], width: n[2], height: n[3], anchor: SIMD2(n[4], n[5]))
                tile.rotation = n[6]
                if n.count == 8 { tile.opacity = max(0, min(1, n[7])) }
                return tile
            }
            count += tiles.count
            var group = LoomPlacedTiles(name: string(g["name"]), tiles: tiles)
            (group.parallax, group.opacity, group.tint) = (pair(g["parallax"], SIMD2(1, 1)), max(0, min(1, float(g["opacity"], 1))), tint(g["tint"]))
            return group
        }
        map.background = record["background"].map(tint)
        map.parallaxOrigin = pair(record["origin"])
        (map.drawsLeftwards, map.drawsUpwards) = (record["leftwards"]?.isTruthy ?? false, record["upwards"]?.isTruthy ?? false)
        let steps = record["steps"]?.asList ?? [], most = map.layers.count + map.pictures.count + map.placed.count
        guard steps.count % 2 == 0, steps.count <= most * 2 else { return }
        map.steps = stride(from: 0, to: steps.count, by: 2).compactMap { at in
            let i = int(steps[at + 1], -1)
            switch steps[at].asInt {
            case 0: return map.layers.indices.contains(i) ? .layer(i) : nil
            case 1: return map.pictures.indices.contains(i) ? .picture(i) : nil
            case 2: return map.placed.indices.contains(i) ? .placed(i) : nil
            default: return nil
            }
        }
    }
}
