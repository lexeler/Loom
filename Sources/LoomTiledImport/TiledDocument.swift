import Foundation
import LoomGame

struct TiledCells {
    let gids: [UInt32]

    init(gids: [UInt32]) { self.gids = gids }

    init(csv text: [UInt8]) throws {
        var gids: [UInt32] = [], value: UInt64?, isEnded = false
        for byte in text {
            switch byte {
            case 48...57:
                guard !isEnded else { throw Self.invalid }
                let next = (value ?? 0) * 10 + UInt64(byte - 48)
                guard next <= UInt32.max else { throw Self.invalid }
                value = next
            case UInt8(ascii: ","):
                guard let cell = value, gids.count < LoomTilemap.maxCells else { throw Self.invalid }
                gids.append(UInt32(cell))
                (value, isEnded) = (nil, false)
            default:
                guard TiledXML.isSpace(byte) else { throw Self.invalid }
                isEnded = value != nil
            }
        }
        if let value { gids.append(UInt32(value)) }
        self.gids = gids
    }

    func checked(_ count: Int) throws -> [UInt32] {
        guard gids.count == count else { throw LoomTilemapError("tile layer data has \(gids.count) cells, expected \(count)") }
        return gids
    }

    private static let invalid = LoomTilemapError("tile layer data holds an invalid gid")
}

enum TiledDocument {
    typealias Object = LoomTiledParser.Object

    private static let texts: Set<String> = ["name", "class", "type", "orientation", "renderorder", "source", "image", "template", "objectalignment", "encoding", "compression",
                                             "tintcolor", "backgroundcolor", "trans", "draworder", "mode", "staggeraxis", "staggerindex", "version", "tiledversion", "color", "fillmode", "tilerendersize"]

    static func object(_ data: Data, root: String, name: String) throws -> Object {
        guard TiledXML.isXML(data) else { return try LoomTiled.jsonObject(data, name: name) }
        let node = try TiledXML.root(data, name: name)
        guard node.name == root else { throw LoomTilemapError("\(name) starts with <\(node.name)>, not <\(root)>") }
        switch root {
        case "map": return try map(node)
        case "template": return try template(node)
        default: return try tileset(node)
        }
    }

    private static func fields(_ node: TiledXML.Node) -> Object {
        var fields: Object = [:]
        for (key, value) in node.attributes {
            if !texts.contains(key), let number = Double(value), number.isFinite { fields[key] = NSNumber(value: number) } else { fields[key] = value }
        }
        if let properties = node.first("properties") { fields["properties"] = properties.all("property").map(property) }
        return fields
    }

    private static func property(_ node: TiledXML.Node) -> Any {
        let type = node.attributes["type"] ?? "string", text = node.attributes["value"] ?? TiledXML.string(node.text)
        var field: Object = ["name": node.attributes["name"] ?? "", "type": type]
        switch type {
        case "bool": field["value"] = NSNumber(value: text == "true")
        case "int", "float", "object": field["value"] = Double(text).map { NSNumber(value: $0) } ?? text
        case "class": break
        default: field["value"] = text
        }
        return field
    }

    private static func map(_ node: TiledXML.Node) throws -> Object {
        var map = fields(node)
        map["tilesets"] = try node.all("tileset").map(tileset)
        map["layers"] = try layers(node)
        return map
    }

    private static func template(_ node: TiledXML.Node) throws -> Object {
        var template: Object = [:]
        template["tileset"] = try node.first("tileset").map(tileset)
        template["object"] = try node.first("object").map(object)
        return template
    }

    private static func layers(_ node: TiledXML.Node) throws -> [Any] {
        try node.children.compactMap { child in
            var layer = fields(child)
            switch child.name {
            case "layer":
                layer["type"] = "tilelayer"
                try add(child.first("data"), to: &layer)
            case "objectgroup":
                layer["type"] = "objectgroup"
                layer["objects"] = try child.all("object").map(object)
            case "imagelayer":
                layer["type"] = "imagelayer"
                if layer["offsetx"] == nil { (layer["offsetx"], layer["offsety"]) = (layer["x"], layer["y"]) }
                addImage(child.first("image"), to: &layer)
            case "group":
                layer["type"] = "group"
                layer["layers"] = try layers(child)
            default: return nil
            }
            return layer
        }
    }

    private static func add(_ data: TiledXML.Node?, to layer: inout Object) throws {
        guard let data else { return }
        if data.first("chunk") != nil {
            layer["chunks"] = [Any]()
            return
        }
        switch data.attributes["encoding"] {
        case nil:
            layer["data"] = TiledCells(gids: try data.all("tile").map { tile in
                guard let gid = UInt32(tile.attributes["gid"] ?? "0") else { throw LoomTilemapError("tile layer data holds an invalid gid") }
                return gid
            })
        case "csv": layer["data"] = try TiledCells(csv: data.text)
        case let encoding?:
            layer["encoding"] = encoding
            layer["compression"] = data.attributes["compression"]
            layer["data"] = String(decoding: data.text, as: UTF8.self)
        }
    }

    private static func addImage(_ image: TiledXML.Node?, to object: inout Object) {
        guard let image else { return }
        let fields = fields(image)
        object["image"] = fields["source"]
        object["imagewidth"] = fields["width"]
        object["imageheight"] = fields["height"]
        object["transparentcolor"] = fields["trans"]
    }

    private static func tileset(_ node: TiledXML.Node) throws -> Object {
        var tileset = fields(node)
        addImage(node.first("image"), to: &tileset)
        guard tileset["image"] == nil || tileset["columns"] != nil || tileset["imagewidth"] != nil else { throw LoomTilemapError("the tileset has neither columns nor the width of its picture; save it again with Tiled") }
        tileset["tileoffset"] = node.first("tileoffset").map(fields)
        let tiles = try node.all("tile").map { child in
            var tile = fields(child)
            addImage(child.first("image"), to: &tile)
            if let group = child.first("objectgroup") { tile["objectgroup"] = ["objects": try group.all("object").map(object)] as Object }
            if let animation = child.first("animation") { tile["animation"] = animation.all("frame").map(fields) }
            return tile
        }
        if !tiles.isEmpty { tileset["tiles"] = tiles }
        return tileset
    }

    private static func object(_ node: TiledXML.Node) throws -> Object {
        var object = fields(node)
        for child in node.children {
            switch child.name {
            case "ellipse", "capsule", "point": object[child.name] = NSNumber(value: true)
            case "polygon", "polyline": object[child.name] = try points(child.attributes["points"] ?? "")
            case "text": object["text"] = ["text": TiledXML.string(child.text)] as Object
            default: break
            }
        }
        return object
    }

    private static func points(_ text: String) throws -> [Any] {
        let pairs = text.split(separator: " ", maxSplits: LoomTilemap.maxObjectPoints)
        guard pairs.count <= LoomTilemap.maxObjectPoints else { throw LoomTilemapError("object has more than \(LoomTilemap.maxObjectPoints) points") }
        return try pairs.map { pair in
            let numbers = pair.split(separator: ",", omittingEmptySubsequences: false).map { Double($0) }
            guard numbers.count == 2, let x = numbers[0], let y = numbers[1] else { throw LoomTilemapError("polygon points must be numbers") }
            return ["x": NSNumber(value: x), "y": NSNumber(value: y)] as Object
        }
    }
}
