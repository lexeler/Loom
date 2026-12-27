import CLoomBridge
import Foundation
import LoomBridge
import LoomGame
import LoomWireBytes

public enum LoomTiled {
    public static let maxBytes = 8 << 20

    public static func parse(_ data: Data) throws -> LoomTilemap {
        try read(data, resources: [])
    }

    public static func parse(_ data: Data, mapPath: String, externalTilesets: [String: Data]) throws -> LoomTilemap {
        var resources = Data()
        append(Data(mapPath.utf8), to: &resources)
        for (path, tileset) in externalTilesets {
            append(Data(path.utf8), to: &resources)
            append(tileset.prefix(maxBytes + 1), to: &resources)
        }
        return try read(data, resources: [UInt8](resources))
    }

    public static func parse(_ text: String, mapPath: String, externalTilesets: [String: Data]) throws -> LoomTilemap {
        try parse(mapData(text), mapPath: mapPath, externalTilesets: externalTilesets)
    }

    public static func parse(_ text: String) throws -> LoomTilemap {
        try parse(mapData(text))
    }

    private static func mapData(_ text: String) throws -> Data {
        guard text.utf8.count <= maxBytes else { throw LoomTilemapError("map is \(text.utf8.count) bytes, limit \(maxBytes)") }
        return Data(text.utf8)
    }

    private static func append(_ bytes: Data, to resources: inout Data) {
        LoomWireBytes.append(UInt64(bytes.count), to: &resources)
        resources.append(bytes)
    }

    private static func read(_ data: Data, resources: [UInt8]) throws -> LoomTilemap {
        let map = [UInt8](data)
        var reply: TiledReply
        do {
            reply = TiledReply(try loom_tiled_read(map, map.count, resources, resources.count).bytes())
            if try reply.byte() == 1 { return try reply.map() }
        } catch {
            throw LoomTilemapError("the map could not be read")
        }
        throw LoomTilemapError((try? reply.text()) ?? "the map could not be read")
    }
}
