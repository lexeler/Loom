import Foundation
import LoomBridge
import LoomGame
import LoomWireBytes

struct TiledReply {
    private let bytes: Data
    private var at = 0

    init(_ bytes: [UInt8]) { self.bytes = Data(bytes) }

    private mutating func take(_ count: Int) throws -> Range<Int> {
        guard count >= 0, count <= bytes.count - at else { throw LoomBridgeError.failed }
        defer { at += count }
        return at ..< at + count
    }

    mutating func byte() throws -> UInt8 { bytes[try take(1).lowerBound] }

    private mutating func word() throws -> UInt32 {
        LoomWireBytes.word(bytes, at: try take(4).lowerBound, as: UInt32.self)
    }

    private mutating func number() throws -> Int { Int(try word()) }

    private mutating func float() throws -> Float { Float(bitPattern: try word()) }

    private mutating func pair() throws -> SIMD2<Float> {
        let x = try float()
        return SIMD2(x, try float())
    }

    mutating func text() throws -> String {
        String(decoding: bytes[try take(number())], as: UTF8.self)
    }

    private mutating func list<Element>(_ element: (inout TiledReply) throws -> Element) throws -> [Element] {
        let count = try number()
        guard count <= bytes.count - at else { throw LoomBridgeError.failed }
        return try (0 ..< count).map { _ in try element(&self) }
    }

    mutating func map() throws -> LoomTilemap {
        let width = try number(), height = try number(), tileWidth = try number(), tileHeight = try number()
        let tilesets = try list { try $0.tileset() }
        let layers = try list { try $0.layer() }
        let objects = try list { try $0.object() }
        guard at == bytes.count else { throw LoomBridgeError.failed }
        return LoomTilemap(width: width, height: height, tileWidth: tileWidth, tileHeight: tileHeight, tilesets: tilesets, layers: layers, objects: objects)
    }

    private mutating func tileset() throws -> LoomTileset {
        let firstGid = try word(), image = try text()
        let imageWidth = try number(), imageHeight = try number(), tileWidth = try number(), tileHeight = try number()
        let columns = try number(), tileCount = try number(), margin = try number(), spacing = try number()
        let tiles = try list { try $0.tile() }
        return LoomTileset(firstGid: firstGid, image: image, imageWidth: imageWidth, imageHeight: imageHeight, tileWidth: tileWidth, tileHeight: tileHeight, columns: columns, tileCount: tileCount, margin: margin, spacing: spacing, tiles: Dictionary(tiles) { $1 })
    }

    private mutating func tile() throws -> (UInt32, LoomTileInfo) {
        let id = try word()
        guard let raw = UInt8(exactly: try word()), let collision = LoomTileCollision(rawValue: raw) else { throw LoomBridgeError.failed }
        let trigger = try text()
        let shapes = try list { reply in LoomTilePolygon(try reply.list { try $0.pair() }) }
        return (id, LoomTileInfo(collision: collision, shapes: shapes, trigger: trigger.isEmpty ? nil : trigger))
    }

    private mutating func layer() throws -> LoomTileLayer {
        let name = try text()
        let width = try number(), height = try number(), visible = try number() != 0, collides = try number() != 0
        let opacity = try float(), offset = try pair(), parallax = try pair()
        let gids = LoomWireBytes.words32(bytes, in: try take(number() * 4))
        return LoomTileLayer(name: name, width: width, height: height, gids: gids, visible: visible, opacity: opacity, collides: collides, offset: offset, parallax: parallax)
    }

    private mutating func object() throws -> LoomMapObject {
        let id = try number(), name = try text(), type = try text()
        let origin = try pair(), size = try pair()
        let properties = try list { reply in
            let key = try reply.text()
            return (key, try reply.text())
        }
        return LoomMapObject(id: id, name: name, type: type, x: origin.x, y: origin.y, width: size.x, height: size.y, properties: Dictionary(properties) { $1 })
    }
}
