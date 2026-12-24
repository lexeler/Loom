import XCTest
import LoomGame
import LoomTiledImport

final class TiledExternalTilesetTests: XCTestCase {
    private let mapPath = "maps/world/level.tmj"
    private let atlas = """
    {"type":"tileset","tilewidth":8,"tileheight":16,"image":"../art/tiles.png",
     "imagewidth":19,"imageheight":18,"spacing":1,"margin":1,
     "tiles":[{"id":0,"class":"solid"},{"id":1,"properties":{"trigger":"gate"},
       "objectgroup":{"objects":[{"y":8,"width":8,"height":8}]}}]}
    """

    private func map(_ entries: String) -> String {
        """
        {"width":3,"height":1,"tilewidth":16,"tileheight":16,"tilesets":[\(entries)],
         "layers":[{"type":"tilelayer","data":[1,12,2147483661]}]}
        """
    }

    private func parse(_ entry: String, _ tileset: String) throws -> LoomTilemap {
        try LoomTiled.parse(map(entry), mapPath: mapPath, externalTilesets: ["maps/world/a.tsj": Data(tileset.utf8)])
    }

    private func rejects(_ message: String, _ operation: @autoclosure () throws -> LoomTilemap, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try operation(), file: file, line: line) { error in
            XCTAssertTrue(error is LoomTilemapError && String(describing: error).contains(message), "\(error)", file: file, line: line)
        }
    }

    func testMixedMapResolvesImagesAgainstTheirOwnDocuments() throws {
        let text = map(#"{"firstgid":1,"image":"./tiles.png","tilecount":1},{"firstgid":12,"source":"..\\..\\sets\\./a.tsj"}"#)
        let files = ["sets/a.tsj": Data(atlas.utf8)]
        let result = try LoomTiled.parse(text, mapPath: mapPath, externalTilesets: files)
        XCTAssertEqual(result, try LoomTiled.parse(Data(text.utf8), mapPath: mapPath, externalTilesets: files))
        XCTAssertEqual(result.tilesets.map(\.image), ["maps/world/tiles.png", "art/tiles.png"])
        let external = result.tilesets[1]
        XCTAssertEqual(external.firstGid, 12)
        XCTAssertEqual(external.columns, 2)
        XCTAssertEqual(external.tileCount, 2)
        XCTAssertTrue(external.sourceRect(local: 1) == (10, 1, 8, 16))
        XCTAssertEqual(external.tiles[0]?.collision, .solid)
        XCTAssertEqual(external.tiles[1]?.trigger, "gate")
        XCTAssertEqual(external.tiles[1]?.shapes, [LoomTilePolygon([SIMD2(0, 0.5), SIMD2(1, 0.5), SIMD2(1, 1), SIMD2(0, 1)])])
        XCTAssertEqual(result.layers[0].gid(2, 0), LoomTilemap.flipHorizontal | 13)
        XCTAssertEqual(result.tileset(for: result.layers[0].gid(2, 0))?.local, 1)
        XCTAssertEqual(result.colliders().solids, [LoomTileRect(x: 1, y: 0, width: 1, height: 1)])
    }

    func testSameNameDifferentDirectoriesAndRepeatedSource() throws {
        let text = map(#"{"firstgid":1,"source":"a.json"},{"firstgid":6,"source":"../a.json"},{"firstgid":12,"source":"x/../a.json"}"#)
        let files = ["maps/world/a.json": Data(atlas.utf8), "maps/a.json": Data(atlas.utf8)]
        let result = try LoomTiled.parse(text, mapPath: mapPath, externalTilesets: files)
        XCTAssertEqual(result.tilesets.map(\.firstGid), [1, 6, 12])
        XCTAssertEqual(result.tilesets.map(\.image), ["maps/art/tiles.png", "art/tiles.png", "maps/art/tiles.png"])
        XCTAssertEqual(result.tilesets[0].tiles, result.tilesets[2].tiles)
    }

    func testLegacyImportStillRequiresEmbeddingAndUsesBasenames() throws {
        let text = map(#"{"firstgid":1,"source":"sets/a.tsj"}"#)
        rejects("external tileset a.tsj; embed it in the map", try LoomTiled.parse(text))
        rejects("external tileset a.tsj; embed it in the map", try LoomTiled.parse(Data(text.utf8)))
        let embedded = map(#"{"firstgid":1,"image":"../art/tiles.png"}"#)
        XCTAssertEqual(try LoomTiled.parse(embedded).tilesets.first?.image, "tiles.png")
    }

    func testMissingAndUnsupportedSourcesNeverFallBackToBasename() {
        rejects("maps/world/sets/a.tsj: not supplied", try parse(#"{"firstgid":1,"source":"sets/a.tsj"}"#, atlas))
        rejects(".tsj or .json", try parse(#"{"firstgid":1,"source":"a.tsx"}"#, atlas))
        rejects("source must be a string", try parse(#"{"firstgid":1,"source":false}"#, atlas))
        rejects("only firstgid and source", try parse(#"{"firstgid":1,"source":null}"#, atlas))
        rejects("only firstgid and source", try parse(#"{"firstgid":1,"source":"a.tsj","tiles":[]}"#, atlas))
    }

    func testRejectsUnrootedPathsAndDirectoryReferences() throws {
        for path in ["", "/a.tsj", "\\\\server\\a.tsj", "C:\\a.tsj", "https://example/a.tsj", "../../../a.tsj", "a//b.tsj", "a/", "a/..", ".", "a\u{0}.tsj"] {
            let data = try JSONSerialization.data(withJSONObject: ["firstgid": 1, "source": path])
            let entry = String(decoding: data, as: UTF8.self)
            rejects("path", try parse(entry, atlas))
            rejects("path", try LoomTiled.parse(map(""), mapPath: path, externalTilesets: [:]))
        }
        let reference = #"{"firstgid":1,"source":"a.tsj"}"#
        rejects("escapes", try parse(reference, #"{"tilewidth":8,"tileheight":8,"image":"../../../tile.png"}"#))
        rejects("escapes", try parse(#"{"firstgid":1,"image":"../../../tile.png"}"#, atlas))
        let long = String(repeating: "é", count: 125)
        rejects("resolved asset path", try parse("{\"firstgid\":1,\"source\":\"\(long).tsj\"}", atlas))
        rejects("longer than", try parse("{\"firstgid\":1,\"source\":\"\(long)abc.tsj\"}", atlas))
    }

    func testRejectsMalformedOrIndirectTilesetsWithSourceContext() {
        let entry = #"{"firstgid":1,"source":"a.tsj"}"#
        for body in ["{", "[]", "{}", #"{"type":"map","tilewidth":8,"tileheight":8}"#,
                     #"{"source":"a.tsj","tilewidth":8,"tileheight":8}"#, #"{"firstgid":2,"tilewidth":8,"tileheight":8}"#,
                     #"{"tilewidth":null,"tileheight":8}"#, #"{"tilewidth":1.5,"tileheight":8}"#,
                     #"{"tilewidth":8,"tileheight":8,"tiles":[{"id":0.5}]}"#] {
            rejects("external tileset maps/world/a.tsj:", try parse(entry, body))
        }
        rejects("outside the tileset", try parse(entry, #"{"tilewidth":8,"tileheight":8,"tilecount":1,"tiles":[{"id":1}]}"#))
        rejects("unknown collision", try parse(entry, #"{"tilewidth":8,"tileheight":8,"tiles":[{"id":0,"properties":{"collision":"bad"}}]}"#))
    }

    func testFirstGidBelongsToMapAndMustFit() {
        for gid in ["null", "0", "1.5", "true", "268435456"] {
            rejects("firstgid", try parse("{\"firstgid\":\(gid),\"source\":\"a.tsj\"}", atlas))
        }
        rejects("firstgid is missing", try parse(#"{"source":"a.tsj"}"#, atlas))
        rejects("too many tiles", try parse(#"{"firstgid":268435455,"source":"a.tsj"}"#, atlas))
        rejects("share firstgid", try parse(#"{"firstgid":1},{"firstgid":1,"source":"a.tsj"}"#, atlas))
    }

    func testSparseTilesMustBeDistinctAndAddressable() throws {
        let entry = #"{"firstgid":268435455,"source":"a.tsj"}"#
        let result = try parse(entry, #"{"tilewidth":8,"tileheight":8,"tiles":[{"id":0,"class":"solid"}]}"#)
        XCTAssertEqual(result.info(for: LoomTilemap.gidMask)?.collision, .solid)
        rejects("exceeds the gid range", try parse(entry, #"{"tilewidth":8,"tileheight":8,"tiles":[{"id":1}]}"#))
        rejects("duplicate tile id", try parse(entry, #"{"tilewidth":8,"tileheight":8,"tiles":[{"id":0},{"id":0}]}"#))
        rejects("imagewidth is missing", try parse(entry, #"{"tilewidth":8,"tileheight":8,"tiles":[{"id":0,"image":"tile.png"}]}"#))
    }

    func testTilesetLimitIncludesEmbeddedAndRepeatedReferences() throws {
        let references = (1..<LoomTilemap.maxTilesets).map { #"{"firstgid":\#($0 * 2),"source":"a.tsj"}"# }
        let entries = ([#"{"firstgid":1,"tilecount":1}"#] + references).joined(separator: ",")
        XCTAssertEqual(try parse(entries, atlas).tilesets.count, LoomTilemap.maxTilesets)
        rejects("tilesets, limit", try parse(entries + #",{"firstgid":100,"source":"missing.tsj"}"#, atlas))
    }

    func testByteLimitCountsMapAndEveryReferenceBeforeDecoding() throws {
        let entry = #"{"firstgid":1,"source":"a.tsj"},{"firstgid":12,"source":"./a.tsj"}"#
        var text = map(entry)
        if text.utf8.count % 2 == 1 { text += " " }
        let size = (LoomTiled.maxBytes - text.utf8.count) / 2
        let body = Data(atlas.utf8) + Data(repeating: 32, count: size - atlas.utf8.count)
        let files = ["maps/world/a.tsj": body, "unused.tsj": Data(count: LoomTiled.maxBytes + 1)]
        XCTAssertEqual(try LoomTiled.parse(text, mapPath: mapPath, externalTilesets: files).tilesets.count, 2)
        rejects("map and tilesets exceed", try LoomTiled.parse(text + " ", mapPath: mapPath, externalTilesets: files))
        rejects("map and tilesets exceed", try LoomTiled.parse(map(#"{"firstgid":1,"source":"unused.tsj"}"#), mapPath: "level.tmj", externalTilesets: files))
    }
}
