import Foundation
import LoomGame
import LoomWireBytes
import LoomSIMD

public enum LoomTiled {
    public static let maxBytes = 8 << 20
    static let maxString = 256
    static let maxProperties = 64
    static let maxGroupDepth = 8
    static let maxFiles = 128
    static let maxTileEntries = 1 << 16
    static let maxShapePoints = 256
    static let maxShapeVertices = 8
    static let maxTileShapes = 8
    static let maxPixelSize = 4096
    static let maxImageSize = 1 << 16
    static let maxCoordinate = 1e7

    public static func parse(_ data: Data) throws -> LoomTilemap {
        try parse(data, resources: nil)
    }

    public static func parse(_ text: String, load: @escaping (String) throws -> String) throws -> LoomTilemap {
        try parse(mapData(text), resources: nil, load: load)
    }

    public static func parse(_ data: Data, mapPath: String, externalTilesets: [String: Data]) throws -> LoomTilemap {
        try parse(data, resources: TiledResources(mapPath: mapPath, tilesets: externalTilesets))
    }

    public static func parse(_ text: String, mapPath: String, externalTilesets: [String: Data]) throws -> LoomTilemap {
        try parse(mapData(text), mapPath: mapPath, externalTilesets: externalTilesets)
    }

    private static func parse(_ data: Data, resources: TiledResources?, load: ((String) throws -> String)? = nil) throws -> LoomTilemap {
        guard data.count <= maxBytes else { throw LoomTilemapError("map is \(data.count) bytes, limit \(maxBytes)") }
        let isXML = TiledXML.isXML(data), cellLists = TiledCellLists(isXML ? Data() : data)
        let map = try TiledDocument.object(isXML ? data : cellLists.text, root: "map", name: "map")
        var parser = LoomTiledParser(resources: resources, load: load, cellLists: cellLists, remainingBytes: maxBytes - data.count)
        return try parser.parseMap(map)
    }

    static func jsonObject(_ data: Data, name: String) throws -> [String: Any] {
        let root: Any
        do {
            root = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            throw LoomTilemapError("\(name) is not valid JSON")
        }
        guard let object = root as? [String: Any] else { throw LoomTilemapError("\(name) root must be an object") }
        return object
    }

    public static func parse(_ text: String) throws -> LoomTilemap {
        try parse(mapData(text))
    }

    private static func mapData(_ text: String) throws -> Data {
        guard text.utf8.count <= maxBytes else { throw LoomTilemapError("map is \(text.utf8.count) bytes, limit \(maxBytes)") }
        return Data(text.utf8)
    }
}

struct LoomTiledParser {
    typealias Object = [String: Any]

    let resources: TiledResources?
    let load: ((String) throws -> String)?
    let cellLists: TiledCellLists
    var remainingBytes: Int
    var files: [String: Object] = [:]
    var firstGids: [String: Int] = [:]
    var pictures: [LoomMapPicture] = []
    var placed: [LoomPlacedTiles] = []
    var steps: [LoomMapStep] = []
    var pointCount = 0
    var propertyBytes = 0
    var images: Set<String> = []
    var tilesets: [LoomTileset] = []
    var folder = ""
    var width = 0
    var height = 0
    var tileWidth = 0
    var tileHeight = 0
    var layers: [LoomTileLayer] = []
    var explicitCollides: [Bool] = []
    var objects: [LoomMapObject] = []
    var objectAnchors: [Int: SIMD2<Float>] = [:]
    var totalCells = 0

    mutating func parseMap(_ map: Object) throws -> LoomTilemap {
        let orientation = try Self.string(map, "orientation") ?? "orthogonal"
        guard orientation == "orthogonal" else { throw LoomTilemapError("orientation \(orientation) is not supported; only orthogonal maps are") }
        if try Self.bool(map, "infinite") == true { throw LoomTilemapError("infinite maps are not supported; disable Infinite in the map properties") }
        width = try Self.requiredInt(map, "width", 1...LoomTilemap.maxSide)
        height = try Self.requiredInt(map, "height", 1...LoomTilemap.maxSide)
        guard width * height <= LoomTilemap.maxCells else { throw LoomTilemapError("map has \(width * height) cells, limit \(LoomTilemap.maxCells)") }
        tileWidth = try Self.requiredInt(map, "tilewidth", 1...LoomTiled.maxPixelSize)
        tileHeight = try Self.requiredInt(map, "tileheight", 1...LoomTiled.maxPixelSize)

        let tilesetEntries = try Self.array(map, "tilesets") ?? []
        guard tilesetEntries.count <= LoomTilemap.maxTilesets else { throw LoomTilemapError("map has \(tilesetEntries.count) tilesets, limit \(LoomTilemap.maxTilesets)") }
        for entry in tilesetEntries {
            guard let object = entry as? Object else { throw LoomTilemapError("tileset must be an object") }
            let tileset = try parseTileset(object)
            guard !tilesets.contains(where: { $0.firstGid == tileset.firstGid }) else { throw LoomTilemapError("two tilesets share firstgid \(tileset.firstGid)") }
            tilesets.append(tileset)
        }

        let layerEntries = try Self.array(map, "layers") ?? []
        try parseLayers(layerEntries, depth: 1, prefix: "", offset: .zero, visible: true, opacity: 1, parallax: SIMD2(1, 1), tint: LoomTilemap.untinted, inheritedCollides: nil)
        if !layers.contains(where: \.collides) {
            for index in layers.indices where !explicitCollides[index] { layers[index].collides = true }
        }
        var result = LoomTilemap(width: width, height: height, tileWidth: tileWidth, tileHeight: tileHeight, tilesets: tilesets, layers: layers, objects: objects)
        result.pictures = pictures
        result.placed = placed
        result.steps = steps == layers.indices.map(LoomMapStep.layer) ? [] : steps
        result.background = try? Self.colorNumber(map, "backgroundcolor")
        result.parallaxOrigin = SIMD2(try Self.float(map, "parallaxoriginx") ?? 0, try Self.float(map, "parallaxoriginy") ?? 0)
        let order = try Self.string(map, "renderorder") ?? "right-down"
        (result.drawsLeftwards, result.drawsUpwards) = (order.hasPrefix("left"), order.hasSuffix("up"))
        if resources == nil { Self.shortenNames(of: &result) }
        return result
    }

    mutating func parseLayers(_ entries: [Any], depth: Int, prefix: String, offset: SIMD2<Float>, visible: Bool, opacity: Float, parallax: SIMD2<Float>, tint: UInt32, inheritedCollides: Bool?) throws {
        guard depth <= LoomTiled.maxGroupDepth else { throw LoomTilemapError("layer groups nest deeper than \(LoomTiled.maxGroupDepth)") }
        for entry in entries {
            guard let layer = entry as? Object else { throw LoomTilemapError("layer must be an object") }
            guard let type = try Self.string(layer, "type") else { throw LoomTilemapError("layer has no type") }
            let name = try Self.string(layer, "name") ?? ""
            let fullName = prefix.isEmpty ? name : prefix + "/" + name
            let offsetX = try Self.float(layer, "offsetx") ?? 0
            let offsetY = try Self.float(layer, "offsety") ?? 0
            let ownVisible = try Self.bool(layer, "visible") ?? true
            let ownOpacity = try Self.float(layer, "opacity") ?? 1
            let parallaxX = try Self.float(layer, "parallaxx") ?? 1
            let parallaxY = try Self.float(layer, "parallaxy") ?? 1
            let layerOffset = offset + SIMD2(offsetX, offsetY)
            let layerVisible = visible && ownVisible
            let layerOpacity = opacity * max(0, min(1, ownOpacity))
            let layerParallax = parallax * SIMD2(parallaxX, parallaxY)
            guard abs(layerParallax.x) <= Float(LoomTiled.maxCoordinate),
                  abs(layerParallax.y) <= Float(LoomTiled.maxCoordinate) else {
                throw LoomTilemapError("Combined parallax exceeds the coordinate range for layer \(fullName)")
            }
            let layerTint = Self.product(tint, try Self.colorNumber(layer, "tintcolor") ?? LoomTilemap.untinted)
            let properties = try Self.properties(layer)
            let collides = try Self.boolValue(properties["collides"], "collides") ?? inheritedCollides
            switch type {
            case "tilelayer":
                if layer["chunks"] != nil { throw LoomTilemapError("infinite maps are not supported; disable Infinite in the map properties") }
                guard layers.count < LoomTilemap.maxLayers else { throw LoomTilemapError("map has more than \(LoomTilemap.maxLayers) tile layers") }
                let layerWidth = try Self.int(layer, "width", 1...LoomTilemap.maxSide) ?? width
                let layerHeight = try Self.int(layer, "height", 1...LoomTilemap.maxSide) ?? height
                let cells = layerWidth * layerHeight
                guard totalCells + cells <= LoomTilemap.maxCells else { throw LoomTilemapError("tile layers have more than \(LoomTilemap.maxCells) cells in total") }
                totalCells += cells
                let gids = try (layer["data"] as? TiledCells)?.checked(cells) ?? Self.gids(layer, count: cells, lists: cellLists)
                layers.append(LoomTileLayer(name: fullName, width: layerWidth, height: layerHeight, gids: gids, visible: layerVisible, opacity: layerOpacity, collides: collides ?? false, offset: layerOffset, parallax: layerParallax))
                layers[layers.count - 1].tint = layerTint
                steps.append(.layer(layers.count - 1))
                explicitCollides.append(collides != nil)
            case "group":
                let children = try Self.array(layer, "layers") ?? []
                try parseLayers(children, depth: depth + 1, prefix: fullName, offset: layerOffset, visible: layerVisible, opacity: layerOpacity, parallax: layerParallax, tint: layerTint, inheritedCollides: collides)
            case "imagelayer":
                guard let image = try Self.string(layer, "image"), !image.isEmpty else { continue }
                guard pictures.count < LoomTilemap.maxPictures else { throw LoomTilemapError("map has more than \(LoomTilemap.maxPictures) image layers") }
                var picture = LoomMapPicture(name: fullName, image: try imageName(image, path: resources?.mapPath), offset: layerOffset)
                picture.transparentColor = try Self.transparentColor(layer)
                picture.parallax = layerParallax
                picture.repeatsX = try Self.bool(layer, "repeatx") ?? false
                picture.repeatsY = try Self.bool(layer, "repeaty") ?? false
                picture.visible = layerVisible
                picture.opacity = layerOpacity
                picture.tint = layerTint
                pictures.append(picture)
                steps.append(.picture(pictures.count - 1))
            case "objectgroup":
                var tiles: [LoomPlacedTile] = []
                for item in try Self.array(layer, "objects") ?? [] {
                    guard let own = item as? Object else { throw LoomTilemapError("object must be an object") }
                    let object = try sized(withTemplate(own))
                    guard objects.count < LoomTilemap.maxObjects else { throw LoomTilemapError("map has more than \(LoomTilemap.maxObjects) objects") }
                    var parsed = try Self.mapObject(object, anchors: objectAnchors)
                    parsed.x += layerOffset.x
                    parsed.y += layerOffset.y
                    pointCount += parsed.points.count
                    guard pointCount <= LoomTilemap.maxPoints else { throw LoomTilemapError("objects have more than \(LoomTilemap.maxPoints) points") }
                    propertyBytes += parsed.properties.reduce(0) { $0 + $1.key.utf8.count + $1.value.utf8.count }
                    guard propertyBytes <= LoomTiled.maxBytes else { throw LoomTilemapError("the properties of all objects exceed \(LoomTiled.maxBytes) bytes") }
                    objects.append(parsed)
                    if let tile = try placedTile(object, offset: layerOffset) { tiles.append(tile) }
                }
                if try Self.string(layer, "draworder") != "index" { tiles = Self.fromTop(tiles) }
                guard layerVisible, !tiles.isEmpty else { continue }
                var group = LoomPlacedTiles(name: fullName, tiles: tiles)
                (group.parallax, group.opacity, group.tint) = (layerParallax, layerOpacity, layerTint)
                placed.append(group)
                steps.append(.placed(placed.count - 1))
            default:
                continue
            }
        }
    }

    mutating func parseTileset(_ entry: Object) throws -> LoomTileset {
        if let source = entry["source"], resources == nil, load == nil {
            let name = (source as? String).map(Self.lastPathComponent) ?? "?"
            throw LoomTilemapError("external tileset \(name.prefix(LoomTiled.maxString)); embed it in the map")
        }
        let firstGid = try Self.requiredInt(entry, "firstgid", 1...Int(LoomTilemap.gidMask), strict: resources != nil)
        if load != nil, let source = try Self.string(entry, "source") {
            let path = try Self.joined(source, to: "")
            guard firstGids.updateValue(firstGid, forKey: path) == nil else { throw LoomTilemapError("tileset \(path) is used twice") }
            folder = path
            defer { folder = "" }
            return try tileset(file(path, root: "tileset"), firstGid: firstGid, path: nil)
        }
        guard let resources, entry["source"] != nil else {
            return try tileset(entry, firstGid: firstGid, path: resources?.mapPath)
        }
        guard entry.count == 2, let source = try Self.string(entry, "source") else {
            throw LoomTilemapError("external tileset reference must contain only firstgid and source")
        }
        let path = try TiledResources.resolve(source, relativeTo: resources.mapPath)
        do {
            let object = try resources.load(path, remainingBytes: &remainingBytes)
            return try tileset(object, firstGid: firstGid, path: path)
        } catch let error as LoomTilemapError {
            throw LoomTilemapError("external tileset \(path): \(error)")
        }
    }

    mutating func tileset(_ object: Object, firstGid: Int, path: String?) throws -> LoomTileset {
        func field(_ key: String, _ range: ClosedRange<Int>) throws -> Int? {
            try Self.int(object, key, range, strict: resources != nil)
        }

        let width = try field("tilewidth", 1...LoomTiled.maxPixelSize) ?? tileWidth
        let height = try field("tileheight", 1...LoomTiled.maxPixelSize) ?? tileHeight
        let margin = try field("margin", 0...LoomTiled.maxPixelSize) ?? 0
        let spacing = try field("spacing", 0...LoomTiled.maxPixelSize) ?? 0
        let imageWidth = try field("imagewidth", 0...LoomTiled.maxImageSize) ?? 0
        let imageHeight = try field("imageheight", 0...LoomTiled.maxImageSize) ?? 0
        let image = try Self.string(object, "image").map { try imageName($0, path: path) } ?? ""
        let fittedColumns = imageWidth > 0 ? max(0, (imageWidth - 2 * margin + spacing) / (width + spacing)) : 0
        let fittedRows = imageHeight > 0 ? max(0, (imageHeight - 2 * margin + spacing) / (height + spacing)) : 0
        let columns = try field("columns", 0...LoomTiled.maxImageSize) ?? fittedColumns
        var tileCount = try field("tilecount", 0...LoomTilemap.maxCells) ?? columns * fittedRows
        guard tileCount <= LoomTilemap.maxCells, firstGid + tileCount <= Int(LoomTilemap.gidMask) + 1 else { throw LoomTilemapError("tileset at firstgid \(firstGid) has too many tiles") }

        var tiles: [UInt32: LoomTileInfo] = [:]
        let entries = try Self.array(object, "tiles") ?? []
        guard entries.count <= LoomTiled.maxTileEntries else { throw LoomTilemapError("tileset has more than \(LoomTiled.maxTileEntries) tile entries") }
        var seenIDs: Set<Int> = []
        for entry in entries {
            guard let tile = entry as? Object else { throw LoomTilemapError("tile entry must be an object") }
            let id = try Self.requiredInt(tile, "id", 0...LoomTilemap.maxCells, strict: resources != nil)
            if tile["image"] != nil { tileCount = max(tileCount, id + 1) }
            if resources != nil {
                guard firstGid + id <= Int(LoomTilemap.gidMask) else { throw LoomTilemapError("tile id \(id) exceeds the gid range") }
                guard seenIDs.insert(id).inserted else { throw LoomTilemapError("duplicate tile id \(id)") }
            }
            guard tileCount == 0 || id < tileCount else { throw LoomTilemapError("tile id \(id) is outside the tileset (\(tileCount) tiles)") }
            var info = try Self.tileInfo(tile, tileWidth: width, tileHeight: height) ?? LoomTileInfo()
            info.picture = try tilePicture(tile, path: path)
            if let image = info.picture?.image { images.insert(image) }
            guard images.count <= LoomTilemap.maxImages else { throw LoomTilemapError("tilesets use more than \(LoomTilemap.maxImages) single pictures") }
            info.frames = try Self.frames(tile)
            if info != LoomTileInfo() { tiles[UInt32(id)] = info }
        }
        guard firstGid + tileCount <= Int(LoomTilemap.gidMask) + 1 else { throw LoomTilemapError("tileset at firstgid \(firstGid) has too many tiles") }
        for (id, info) in tiles {
            guard info.frames.allSatisfy({ tileCount == 0 || Int($0.tile) < tileCount }) else { throw LoomTilemapError("the animation of tile \(id) uses a tile outside the tileset (\(tileCount) tiles)") }
        }
        objectAnchors[firstGid] = try Self.objectAnchor(object)
        var result = LoomTileset(firstGid: UInt32(firstGid), image: image, imageWidth: imageWidth, imageHeight: imageHeight, tileWidth: width, tileHeight: height, columns: columns, tileCount: tileCount, margin: margin, spacing: spacing, tiles: tiles)
        result.transparentColor = try Self.transparentColor(object)
        if let offset = object["tileoffset"] as? Object {
            let limit = LoomTiled.maxPixelSize
            result.offset = SIMD2(try Self.int(offset, "x", -limit...limit) ?? 0, try Self.int(offset, "y", -limit...limit) ?? 0)
        }
        return result
    }

    static func tileInfo(_ tile: Object, tileWidth: Int, tileHeight: Int) throws -> LoomTileInfo? {
        let properties = try Self.properties(tile)
        var collision: LoomTileCollision?
        if let value = properties["collision"] {
            guard let name = value as? String else { throw LoomTilemapError("tile property collision must be a string") }
            guard let parsed = collisionNamed(name) else { throw LoomTilemapError("unknown collision \(name)") }
            collision = parsed
        } else if try boolValue(properties["solid"], "solid") == true {
            collision = .solid
        } else if try boolValue(properties["oneWay"] ?? properties["oneway"], "oneWay") == true {
            collision = .oneWay
        } else if let kind = try typeName(tile), let parsed = collisionNamed(kind) {
            collision = parsed
        }
        var trigger: String?
        if let value = properties["trigger"] {
            guard let name = value as? String else { throw LoomTilemapError("tile property trigger must be a string") }
            trigger = name.isEmpty ? nil : name
        }
        var shapes: [LoomTilePolygon] = []
        if let group = tile["objectgroup"] {
            guard let group = group as? Object else { throw LoomTilemapError("tile objectgroup must be an object") }
            let items = try array(group, "objects") ?? []
            guard items.count <= LoomTiled.maxProperties else { throw LoomTilemapError("tile has more than \(LoomTiled.maxProperties) collision objects") }
            let preserveConcavity = try boolValue(properties["preserveConcavity"], "preserveConcavity") ?? false
            let scale = SIMD2<Double>(1 / Double(tileWidth), 1 / Double(tileHeight))
            var splitsShapes = preserveConcavity
            for item in items {
                guard let object = item as? Object else { throw LoomTilemapError("tile collision object must be an object") }
                let pieces = try shapesOf(object, scale: scale, preserveConcavity: preserveConcavity)
                shapes += pieces
                splitsShapes = splitsShapes || pieces.count > 1
                guard !splitsShapes || shapes.count <= LoomTiled.maxTileShapes else {
                    throw LoomTilemapError("tile collision needs more than \(LoomTiled.maxTileShapes) convex shapes; simplify its objects")
                }
            }
        }
        if collision == nil && !shapes.isEmpty { collision = .custom }
        let info = LoomTileInfo(collision: collision ?? .none, shapes: shapes, trigger: trigger)
        return info == LoomTileInfo() ? nil : info
    }

    static func shapesOf(_ object: Object, scale: SIMD2<Double>, preserveConcavity: Bool) throws -> [LoomTilePolygon] {
        let origin = SIMD2(Double(try float(object, "x") ?? 0), Double(try float(object, "y") ?? 0))
        var points: [SIMD2<Double>] = []
        let isPoint = try bool(object, "point") ?? false
        let isEllipse = try bool(object, "ellipse") ?? false, isCapsule = try bool(object, "capsule") ?? false
        if let polygon = try array(object, "polygon") {
            guard polygon.count <= LoomTiled.maxShapePoints else { throw LoomTilemapError("collision polygon has more than \(LoomTiled.maxShapePoints) points") }
            points.reserveCapacity(polygon.count)
            for entry in polygon {
                guard let point = entry as? Object else { throw LoomTilemapError("polygon point must be an object") }
                let x = try float(point, "x") ?? 0
                let y = try float(point, "y") ?? 0
                points.append(SIMD2(Double(x), Double(y)))
            }
        } else if object["polyline"] != nil || object["text"] != nil || isPoint {
            return []
        } else {
            let width = Double(try float(object, "width") ?? 0)
            let height = Double(try float(object, "height") ?? 0)
            guard width > 0, height > 0 else { return [] }
            if isEllipse {
                let center = SIMD2(width, height) / 2
                points = (0..<LoomTiled.maxShapeVertices).map { corner in
                    let angle = 2 * Double.pi * Double(corner) / Double(LoomTiled.maxShapeVertices)
                    return center + center * SIMD2(cos(angle), sin(angle))
                }
            } else if isCapsule {
                points = capsule(width, height)
            } else {
                points = [.zero, SIMD2(width, 0), SIMD2(width, height), SIMD2(0, height)]
            }
        }
        let rotation = Double(try float(object, "rotation") ?? 0).truncatingRemainder(dividingBy: 360)
        let angle = rotation * .pi / 180
        let c = abs(rotation) == 90 || abs(rotation) == 270 ? 0 : cos(angle)
        let s = abs(rotation) == 180 ? 0 : sin(angle)
        func transform(_ p: SIMD2<Double>) -> SIMD2<Double> {
            (origin + SIMD2(c * p.x - s * p.y, s * p.x + c * p.y)) * scale
        }
        if preserveConcavity || isEllipse || isCapsule { return try TiledCollision.polygons(points, transform: transform) }
        var normalized = points.map { SIMD2<Float>(transform($0)) }
        if normalized.contains(where: { $0.x < 0 || $0.y < 0 || $0.x > 1 || $0.y > 1 }) {
            let outline = convexHull(normalized, maxVertices: normalized.count)
            normalized = TiledCollision.clip(outline.map { SIMD2<Double>($0) }).map { SIMD2<Float>($0) }
        }
        let hull = convexHull(normalized, maxVertices: LoomTiled.maxShapeVertices)
        return hull.count >= 3 ? [LoomTilePolygon(hull)] : []
    }

    static func capsule(_ width: Double, _ height: Double) -> [SIMD2<Double>] {
        let radius = min(width, height) / 2
        let centers = [SIMD2(width - radius, height - radius), SIMD2(radius, height - radius), SIMD2(radius, radius), SIMD2(width - radius, radius)]
        return centers.enumerated().flatMap { corner, center in
            [0.125, 0.375].map { part in
                let angle = (Double(corner) + 2 * part) * Double.pi / 2
                return center + SIMD2(cos(angle), sin(angle)) * radius
            }
        }
    }

    static func convexHull(_ input: [SIMD2<Float>], maxVertices: Int) -> [SIMD2<Float>] {
        let sorted = input.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        guard sorted.count >= 3 else { return [] }
        func cross(_ o: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
            (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
        }
        var hull: [SIMD2<Float>] = []
        hull.reserveCapacity(sorted.count * 2)
        for point in sorted {
            while hull.count >= 2 && cross(hull[hull.count - 2], hull[hull.count - 1], point) <= 1e-7 { hull.removeLast() }
            hull.append(point)
        }
        let lowerCount = hull.count + 1
        for point in sorted.reversed().dropFirst() {
            while hull.count >= lowerCount && cross(hull[hull.count - 2], hull[hull.count - 1], point) <= 1e-7 { hull.removeLast() }
            hull.append(point)
        }
        hull.removeLast()
        guard hull.count >= 3 else { return [] }
        while hull.count > maxVertices {
            var shortest = 0
            var shortestLength = Float.infinity
            for index in hull.indices {
                let length = simd_length_squared(hull[(index + 1) % hull.count] - hull[index])
                if length < shortestLength {
                    shortestLength = length
                    shortest = index
                }
            }
            hull.remove(at: (shortest + 1) % hull.count)
        }
        return hull
    }

    static func collisionNamed(_ name: String) -> LoomTileCollision? {
        switch name.lowercased() {
        case "none": return LoomTileCollision.none
        case "solid": return .solid
        case "oneway", "one-way", "one_way": return .oneWay
        case "sloperight", "slope-right", "slope_right", "/": return .slopeRight
        case "slopeleft", "slope-left", "slope_left", "\\": return .slopeLeft
        case "custom": return .custom
        default: return nil
        }
    }

    static func typeName(_ object: Object) throws -> String? {
        if let type = try string(object, "type"), !type.isEmpty { return type }
        return try string(object, "class")
    }

    static func objectAnchor(_ tileset: Object) throws -> SIMD2<Float> {
        switch try string(tileset, "objectalignment") {
        case "topleft": return SIMD2(0, 0)
        case "top": return SIMD2(0.5, 0)
        case "topright": return SIMD2(1, 0)
        case "left": return SIMD2(0, 0.5)
        case "center": return SIMD2(0.5, 0.5)
        case "right": return SIMD2(1, 0.5)
        case "bottom": return SIMD2(0.5, 1)
        case "bottomright": return SIMD2(1, 1)
        default: return SIMD2(0, 1)
        }
    }

    static func mapObject(_ object: Object, anchors: [Int: SIMD2<Float>]) throws -> LoomMapObject {
        let id = try int(object, "id", 0...Int(Int32.max)) ?? 0
        let name = try string(object, "name") ?? ""
        let type = try typeName(object) ?? ""
        var x = try float(object, "x") ?? 0
        var y = try float(object, "y") ?? 0
        let width = max(0, try float(object, "width") ?? 0)
        let height = max(0, try float(object, "height") ?? 0)
        if let value = object["gid"] {
            guard let gid = number(value) else { throw LoomTilemapError("object gid must be a number") }
            let tile = Int((UInt32(exactly: gid) ?? 0) & LoomTilemap.gidMask)
            let anchor = anchors.filter { $0.key <= tile }.max { $0.key < $1.key }?.value ?? SIMD2(0, 1)
            x -= anchor.x * width
            y -= anchor.y * height
        }
        var properties: [String: String] = [:]
        for (key, value) in try Self.properties(object) {
            if let text = propertyText(value) { properties[key] = text }
        }
        var result = LoomMapObject(id: id, name: name, type: type, x: x, y: y, width: width, height: height, properties: properties)
        result.rotation = try float(object, "rotation") ?? 0
        (result.shape, result.points) = try shape(object)
        return result
    }

    static func propertyText(_ value: Any) -> String? {
        if let text = value as? String { return text }
        guard let number = value as? NSNumber else { return nil }
        if isBoolean(number) { return number.boolValue ? "true" : "false" }
        let double = number.doubleValue
        guard double.isFinite else { return nil }
        if double == double.rounded(), abs(double) < 1e15 { return String(Int64(double)) }
        return String(double)
    }

    static func gids(_ layer: Object, count: Int, lists: TiledCellLists) throws -> [UInt32] {
        guard let data = layer["data"] else { throw LoomTilemapError("tile layer has no data") }
        let encoding = try string(layer, "encoding") ?? "csv"
        if encoding == "csv" {
            if let gids = lists.list(data) {
                guard gids.count == count else { throw LoomTilemapError("tile layer data has \(gids.count) cells, expected \(count)") }
                return gids
            }
            guard let values = data as? [Any] else { throw LoomTilemapError("tile layer data must be an array") }
            guard values.count == count else { throw LoomTilemapError("tile layer data has \(values.count) cells, expected \(count)") }
            var gids = [UInt32](repeating: 0, count: count)
            for (index, value) in values.enumerated() {
                guard let number = number(value), number >= 0, number <= Double(UInt32.max), number == number.rounded() else { throw LoomTilemapError("tile layer data holds an invalid gid") }
                gids[index] = UInt32(number)
            }
            return gids
        }
        guard encoding == "base64" else { throw LoomTilemapError("tile layer encoding \(encoding) is not supported") }
        guard let text = data as? String else { throw LoomTilemapError("base64 tile layer data must be a string") }
        guard let bytes = Data(base64Encoded: text, options: .ignoreUnknownCharacters) else { throw LoomTilemapError("tile layer data is not valid base64") }
        let compression = try string(layer, "compression") ?? ""
        let expected = count * 4
        let raw: Data
        switch compression {
        case "":
            raw = bytes
        case "zlib", "gzip", "zstd":
            let inflated = try unpackLayer(bytes, expected: expected, compression: compression)
            if #available(macOS 26, iOS 26, tvOS 26, watchOS 26, visionOS 26, *) {
                let source = inflated.span
                var result = [UInt32](repeating: 0, count: count)
                for i in result.indices { result[i] = LoomWireBytes.u32(source, at: i * 4) }
                return result
            }
            raw = Data(inflated)
        default:
            throw LoomTilemapError("compression \(compression) is not supported")
        }
        guard raw.count == expected else { throw LoomTilemapError("tile layer data has \(raw.count) bytes, expected \(expected)") }
        return LoomWireBytes.words32(raw, in: raw.startIndex..<raw.endIndex)
    }

    private static func unpackLayer(_ data: Data, expected: Int, compression: String) throws -> [UInt8] {
        if compression == "zlib" { return try inflateZlib(data, expected: expected) }
        guard expected <= LoomTilemap.maxCells * 4,
              let decoded = compression == "gzip" ? TiledCompression.gunzip(data, expected: expected) : LoomZstandard.frames(Array(data)[...], expected: expected) else {
            throw LoomTilemapError("invalid \(compression) tile layer or incorrect size, expected \(expected) bytes")
        }
        return decoded
    }

    static func inflateZlib(_ data: Data, expected: Int) throws -> [UInt8] {
        guard data.count > 6 else { throw LoomTilemapError("zlib data is truncated") }
        let cmf = data[data.startIndex]
        let flg = data[data.startIndex + 1]
        guard cmf & 0x0F == 8, (Int(cmf) * 256 + Int(flg)) % 31 == 0, flg & 0x20 == 0 else { throw LoomTilemapError("zlib header is invalid") }
        guard let output = TiledCompression.inflate(data, expected: expected) else { throw LoomTilemapError("zlib data does not inflate to \(expected) bytes") }
        return output
    }

    static func properties(_ object: Object) throws -> [String: Any] {
        guard let raw = object["properties"] else { return [:] }
        var result: [String: Any] = [:]
        if let list = raw as? [Any] {
            guard list.count <= LoomTiled.maxProperties else { throw LoomTilemapError("more than \(LoomTiled.maxProperties) properties") }
            for entry in list {
                guard let property = entry as? Object, let name = try string(property, "name") else { throw LoomTilemapError("property must have a name") }
                if let value = property["value"] {
                    if let text = value as? String, text.utf8.count > LoomTiled.maxString { throw LoomTilemapError("property \(name) is longer than \(LoomTiled.maxString) bytes") }
                    result[name] = property["type"] as? String == "color" ? color(value) : value
                }
            }
        } else if let dictionary = raw as? Object {
            guard dictionary.count <= LoomTiled.maxProperties else { throw LoomTilemapError("more than \(LoomTiled.maxProperties) properties") }
            let types = object["propertytypes"] as? Object
            for (name, value) in dictionary {
                guard name.utf8.count <= LoomTiled.maxString else { throw LoomTilemapError("property name is longer than \(LoomTiled.maxString) bytes") }
                if let text = value as? String, text.utf8.count > LoomTiled.maxString { throw LoomTilemapError("property \(name) is longer than \(LoomTiled.maxString) bytes") }
                result[name] = types?[name] as? String == "color" ? color(value) : value
            }
        } else {
            throw LoomTilemapError("properties must be an array")
        }
        return result
    }

    static func color(_ value: Any) -> Any {
        guard let text = value as? String, text.utf8.count == 9, text.hasPrefix("#") else { return value }
        let digits = text.dropFirst()
        return "#\(digits.dropFirst(2))\(digits.prefix(2))"
    }

    static func lastPathComponent(_ path: String) -> String {
        let component = path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        return component == "." || component == ".." ? "" : component
    }

    private static func isBoolean(_ number: NSNumber) -> Bool {
        #if canImport(Darwin)
        return CFGetTypeID(number) == CFBooleanGetTypeID()
        #else
        return String(cString: number.objCType) == "c"
        #endif
    }

    static func number(_ value: Any) -> Double? {
        guard let number = value as? NSNumber, !isBoolean(number) else { return nil }
        let double = number.doubleValue
        return double.isFinite ? double : nil
    }

    static func string(_ object: Object, _ key: String) throws -> String? {
        guard let value = object[key], !(value is NSNull) else { return nil }
        guard let text = value as? String else { throw LoomTilemapError("\(key) must be a string") }
        guard text.utf8.count <= LoomTiled.maxString else { throw LoomTilemapError("\(key) is longer than \(LoomTiled.maxString) bytes") }
        return text
    }

    static func array(_ object: Object, _ key: String) throws -> [Any]? {
        guard let value = object[key] else { return nil }
        if let list = value as? [Any] { return list }
        guard value is NSNull else { throw LoomTilemapError("\(key) must be an array") }
        return nil
    }

    static func bool(_ object: Object, _ key: String) throws -> Bool? {
        guard let value = object[key], !(value is NSNull) else { return nil }
        return try boolValue(value, key)
    }

    static func boolValue(_ value: Any?, _ key: String) throws -> Bool? {
        guard let value else { return nil }
        if let number = value as? NSNumber { return number.boolValue }
        if let text = value as? String {
            if text == "true" { return true }
            if text == "false" { return false }
        }
        throw LoomTilemapError("\(key) must be a bool")
    }

    static func float(_ object: Object, _ key: String) throws -> Float? {
        guard let value = object[key], !(value is NSNull) else { return nil }
        guard let double = number(value), abs(double) <= LoomTiled.maxCoordinate else { throw LoomTilemapError("\(key) must be a finite number within ±\(Int(LoomTiled.maxCoordinate))") }
        return Float(double)
    }

    static func int(_ object: Object, _ key: String, _ range: ClosedRange<Int>, strict: Bool = false) throws -> Int? {
        guard let value = object[key], strict || !(value is NSNull) else { return nil }
        guard let double = number(value), double >= Double(range.lowerBound), double <= Double(range.upperBound) else {
            throw LoomTilemapError("\(key) must be a number in \(range.lowerBound)...\(range.upperBound)")
        }
        guard !strict || double == double.rounded() else { throw LoomTilemapError("\(key) must be an integer") }
        return Int(double)
    }

    static func requiredInt(_ object: Object, _ key: String, _ range: ClosedRange<Int>, strict: Bool = false) throws -> Int {
        guard let value = try int(object, key, range, strict: strict) else { throw LoomTilemapError("\(key) is missing") }
        return value
    }
}
