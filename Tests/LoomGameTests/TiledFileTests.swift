import Foundation
import LoomGame
@testable import LoomTiledImport
import XCTest

final class TiledFileTests: XCTestCase {
    private static let set = #"""
    <?xml version="1.0" encoding="UTF-8"?>
    <tileset version="1.10" name="set" tilewidth="16" tileheight="16" spacing="1" margin="2" tilecount="6" columns="3">
     <tileoffset x="2" y="-3"/><image source="../art/set.png" trans="ff00ff" width="54" height="37"/>
     <tile id="1" type="solid"/>
     <tile id="2"><animation><frame tileid="2" duration="100"/><frame tileid="5" duration="50"/></animation></tile>
    </tileset>
    """#

    private static let coin = #"<template><tileset firstgid="1" source="../sets/set.tsx"/><object name="coin" type="item" gid="3" width="16" height="16"><properties><property name="value" type="int" value="5"/><property name="kind" value="gold"/></properties></object></template>"#

    private func map(_ body: String, sets: String = #"<tileset firstgid="1" source="sets/set.tsx"/>"#, attributes: String = "") -> String {
        #"<map version="1.10" orientation="orthogonal" width="3" height="2" tilewidth="16" tileheight="16" infinite="0" \#(attributes)>\#(sets)\#(body)</map>"#
    }

    private func layer(_ data: String, _ attributes: String = "") -> String { #"<layer id="1" name="ground" width="3" height="2" \#(attributes)>\#(data)</layer>"# }

    private let cells = #"<data encoding="csv">1,2,3,4,5,2147483654</data>"#

    private func parse(_ text: String) throws -> LoomTilemap {
        try LoomTiled.parse(text) { path in
            switch path {
            case "sets/set.tsx": return Self.set
            case "objects/coin.tx": return Self.coin
            default: throw LoomTilemapError("\(path) is unknown")
            }
        }
    }

    private func rejects(_ message: String, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try parse(text), file: file, line: line) { XCTAssertTrue("\($0)".contains(message), "\($0)", file: file, line: line) }
    }

    func testAMapReadsItsTilesetFromAFileOfItsOwn() throws {
        let read = try parse(map(layer(cells)))
        XCTAssertEqual(read.layers.map(\.gids), [[1, 2, 3, 4, 5, 6 | LoomTilemap.flipHorizontal]])
        let set = try XCTUnwrap(read.tilesets.first)
        XCTAssertEqual([set.image], ["set.png"])
        XCTAssertEqual([set.tileWidth, set.columns, set.tileCount, set.margin, set.spacing, set.imageWidth], [16, 3, 6, 2, 1, 54])
        XCTAssertEqual(set.offset, SIMD2(2, -3))
        XCTAssertEqual(set.transparentColor, 0xFF00_FFFF)
        XCTAssertEqual(set.tiles[1]?.collision, .solid)
        XCTAssertEqual(set.tiles[2]?.frames, [LoomTileFrame(tile: 2, milliseconds: 100), LoomTileFrame(tile: 5, milliseconds: 50)])
        XCTAssertEqual(read.steps, [])
    }

    func testEveryWayToWriteCellsGivesTheSameLayer() throws {
        let expected = try parse(map(layer(cells))).layers
        let base64 = "AQAAAAIAAAADAAAABAAAAAUAAAAGAACA"
        for data in [#"<data><tile gid="1"/><tile gid="2"/><tile gid="3"/><tile gid="4"/><tile gid="5"/><tile gid="2147483654"/></data>"#,
                     "<data encoding=\"base64\">\n   \(base64)\n  </data>", "<data encoding='csv'>\n1,2,3,\n4, 5 ,2147483654\n</data>"] {
            XCTAssertEqual(try parse(map(layer(data))).layers, expected, data)
        }
    }

    func testLayersKeepTheirOrderOffsetParallaxAndTint() throws {
        let read = try parse(map(#"""
        <imagelayer id="1" name="sky" offsetx="4" parallaxx="0.5" repeatx="1"><image source="art/sky.png" trans="010203" width="8" height="8"/></imagelayer>
        <group id="2" name="all" offsetx="10" offsety="5" opacity="0.5" parallaxx="0.5" tintcolor="#80ff8000">
         \#(layer(cells, "offsetx='1' parallaxx='0.5' tintcolor='#80ffff'"))
        </group>
        <imagelayer id="3" name="fog" visible="0"><image source="fog.png"/></imagelayer><imagelayer id="4" name="empty"/>
        """#, attributes: #"renderorder="left-up" parallaxoriginx="7""#))
        XCTAssertEqual(read.steps, [.picture(0), .layer(0), .picture(1)])
        XCTAssertEqual(read.pictures.map(\.image), ["sky.png", "fog.png"])
        XCTAssertEqual(read.pictures.map(\.visible), [true, false])
        XCTAssertEqual([read.pictures[0].repeatsX, read.pictures[0].repeatsY], [true, false])
        XCTAssertEqual([read.pictures[0].offset, read.pictures[0].parallax], [SIMD2(4, 0), SIMD2(0.5, 1)])
        XCTAssertEqual(read.pictures[0].transparentColor, 0x0102_03FF)
        let ground = read.layers[0]
        XCTAssertEqual([ground.offset, ground.parallax], [SIMD2(11, 5), SIMD2(0.25, 1)])
        XCTAssertEqual(ground.name, "all/ground")
        XCTAssertEqual(ground.opacity, 0.5)
        XCTAssertEqual(ground.tint, 0x8080_0080)
        XCTAssertEqual(read.parallaxOrigin, SIMD2(7, 0))
        XCTAssertTrue(read.drawsLeftwards && read.drawsUpwards)
    }

    func testObjectsKeepTheirShapesAndTemplates() throws {
        let read = try parse(map(#"""
        <objectgroup id="1" name="things"><object id="1" template="objects/coin.tx" x="8" y="30"><properties><property name="value" type="int" value="9"/></properties></object>
         <object id="2" gid="1073741825" x="0" y="20" width="32" height="16" rotation="90"/><object id="3" gid="1" x="0" y="0" width="16" height="16" visible="0"/>
         <object id="4" x="1" y="2" rotation="15"><polygon points="0,0 5.5,-3 2,9"/></object><object id="5" x="1" y="2"><polyline points="0,0 1,1"/></object>
         <object id="6" x="1" y="2"><point/></object><object id="7" x="0" y="0" width="9" height="9"><ellipse/></object></objectgroup>
        """#))
        XCTAssertEqual(read.objects.map(\.shape), [.tile, .tile, .tile, .polygon, .polyline, .point, .ellipse])
        XCTAssertEqual(read.objects[0].type, "item")
        XCTAssertEqual(read.objects[0].properties, ["value": "9", "kind": "gold"])
        XCTAssertEqual(read.objects[3].points, [SIMD2(0, 0), SIMD2(5.5, -3), SIMD2(2, 9)])
        XCTAssertEqual(read.objects[3].rotation, 15)
        XCTAssertEqual(read.steps, [.placed(0)])
        XCTAssertEqual(read.placed[0].tiles.map(\.gid), [LoomTilemap.flipVertical | 1, 3])
        XCTAssertEqual(read.placed[0].tiles.map(\.rotation), [90, 0])
        XCTAssertEqual(read.placed[0].tiles[1].y, 30)
    }

    func testObjectsWithoutASizeTakeTheSizeOfTheirTile() throws {
        let sets = #"<tileset firstgid="1" source="sets/set.tsx"/><tileset firstgid="7" name="c" tilewidth="40" tileheight="40" tilecount="1" columns="0"><tile id="0"><image source="a.png" width="20" height="30"/></tile></tileset>"#
        let read = try parse(map(#"<objectgroup><object gid="2" x="8" y="30"/><object gid="7" x="0" y="40" height="60" opacity="0.5"/><object gid="1" x="0" y="0" width="5" height="6" opacity="7"/></objectgroup>"#, sets: sets))
        XCTAssertEqual(read.placed[0].tiles.map { [$0.width, $0.height] }, [[5, 6], [16, 16], [20, 60]])
        XCTAssertEqual(read.placed[0].tiles.map(\.opacity), [1, 1, 0.5])
        XCTAssertEqual([read.objects[0].y, read.objects[0].width, read.objects[1].height], [14, 16, 60])
    }

    func testCapsulesBackgroundAndOldImageLayersAreRead() throws {
        let read = try parse(map(#"<objectgroup><object x="1" y="2" width="8" height="4"><capsule/></object></objectgroup><imagelayer x="5" y="-6"><image source="a.png"/></imagelayer><imagelayer x="5" y="6" offsetx="1"><image source="a.png"/></imagelayer>"#, attributes: ##"backgroundcolor="#80102030""##))
        XCTAssertEqual(read.objects.map(\.shape), [.capsule])
        XCTAssertEqual(read.background, 0x1020_3080)
        XCTAssertEqual(read.pictures.map(\.offset), [SIMD2(5, -6), SIMD2(1, 0)])
        XCTAssertNil(try parse(map("", attributes: #"backgroundcolor="green""#)).background)
        let solid = try LoomTiledParser.shapesOf(["capsule": NSNumber(value: true), "width": NSNumber(value: 16), "height": NSNumber(value: 8)], scale: SIMD2(1.0 / 16, 1.0 / 16), preserveConcavity: false)
        XCTAssertEqual(solid.map(\.points.count), [8])
        XCTAssertFalse(solid[0].points.contains { $0.x < 0.03 && $0.y < 0.03 })
    }

    func testPicturesWithTheSameNameKeepTheirFolders() throws {
        let sets = #"<tileset firstgid="1" source="sets/set.tsx"/><tileset firstgid="7" tilewidth="1" tileheight="1" columns="1"><image source="city/set.png" width="1" height="1"/></tileset>"#
        let read = try parse(map(#"<imagelayer><image source="./art/set.png"/></imagelayer><imagelayer><image source="C:\art\sky.png"/></imagelayer>"#, sets: sets))
        XCTAssertEqual(read.tilesets.map(\.image), ["art/set.png", "city/set.png"])
        XCTAssertEqual(read.pictures.map(\.image), ["art/set.png", "sky.png"])
    }

    func testTilesFromSinglePicturesMayLeaveNumbersOut() throws {
        let sets = #"<tileset firstgid="1" name="c" tilewidth="40" tileheight="40" tilecount="2" columns="0"><tile id="0"><image source="a.png" width="20" height="40"/></tile><tile id="62" x="4" y="5" width="6" height="7"><image source="b/c.png" width="40" height="10"/></tile></tileset>"#
        let read = try parse(map(layer(#"<data encoding="csv">1,63,0,0,0,0</data>"#), sets: sets)), set = read.tilesets[0]
        XCTAssertEqual(set.tileCount, 63)
        XCTAssertEqual(set.tiles[0]?.picture, LoomTilePicture(image: "a.png", width: 20, height: 40))
        XCTAssertEqual(set.tiles[62]?.picture, LoomTilePicture(image: "c.png", x: 4, y: 5, width: 6, height: 7))
        XCTAssertNotNil(read.tileset(for: 63))
        rejects("tile id 62 is outside the tileset (2 tiles)", map("", sets: #"<tileset firstgid="1" tilecount="2"><tile id="62"/></tileset>"#))
        rejects("uses a tile outside the tileset", map("", sets: #"<tileset firstgid="1" tilecount="2"><tile id="1"><animation><frame tileid="2" duration="1"/></animation></tile></tileset>"#))
    }

    func testDamagedFilesSayWhatIsWrong() {
        rejects("not valid XML: </b> has no start", "<map><a></b></map>")
        rejects("not valid XML: <layer> has no end", "<map><layer>")
        rejects("has no quotes", "<map width=3/>")
        rejects("has width twice", #"<map width="3" width="4"/>"#)
        rejects("a comment has no end", "<map><!-- </map>")
        rejects("text outside of the root", "<!-- x --> y <map/>")
        rejects("a document type with declarations is not supported", #"<!DOCTYPE map [<!ENTITY a "aaaa">]><map/>"#)
        rejects("starts with <tileset>, not <map>", Self.set)
        rejects("width must be a number", map("").replacingOccurrences(of: #"width="3""#, with: #"width="x""#))
        rejects("tile layer data has 5 cells, expected 6", map(layer(#"<data encoding="csv">1,2,3,4,5</data>"#)))
        for cells in ["1,,2,3,4,5", "1,2,3,4,5,4294967296", "1 2,3,4,5,6", "a,2,3,4,5,6", "-1,2,3,4,5,6"] { rejects("invalid gid", map(layer("<data encoding=\"csv\">\(cells)</data>"))) }
        rejects("neither columns nor the width of its picture", #"<map orientation="orthogonal" width="1" height="1" tilewidth="2" tileheight="2"><tileset firstgid="1"><image source="a.png"/></tileset></map>"#)
        rejects("infinite maps are not supported", map(layer(#"<data encoding="csv"><chunk x="0" y="0" width="16" height="16">1</chunk></data>"#)))
        rejects("orientation isometric is not supported", map("").replacingOccurrences(of: "orthogonal", with: "isometric"))
        for color in ["red", "8040c0", "#12345", "#1234567", "#gg0000", "#-12345"] { rejects("must be a color", map(layer(cells, "tintcolor=\"\(color)\""))) }
    }

    func testFilesOutsideTheReachOfTheMapAreRefused() {
        for path in ["/etc/set.tsx", "file:///set.tsx", "C:\\set.tsx", ":/set.tsx", "\\\\host\\set.tsx", "a\u{1}.tsx"] {
            rejects("is not a relative path", map("", sets: "<tileset firstgid=\"1\" source=\"\(path)\"/>"))
        }
        rejects("../up.tsx is unknown", map("", sets: #"<tileset firstgid="1" source="a/../../up.tsx"/>"#))
        rejects("sets/set.tsx is used twice", map("", sets: #"<tileset firstgid="1" source="sets/set.tsx"/><tileset firstgid="9" source="./sets/x/../set.tsx"/>"#))
        rejects("which the map doesn't", map(#"<objectgroup><object template="objects/coin.tx"/></objectgroup>"#, sets: ""))
        XCTAssertThrowsError(try LoomTiled.parse(map(""))) { XCTAssertTrue("\($0)".contains("external tileset set.tsx; embed it in the map"), "\($0)") }
    }

    func testLimitsStopAFileBeforeItGrows() {
        rejects("nests deeper than 32 elements", "<map>" + String(repeating: "<group>", count: 40))
        rejects("has more than 262144 elements", "<map>" + String(repeating: "<a/>", count: 262_145))
        rejects("more than 64 attributes", "<map " + (0...64).map { "a\($0)=\"\"" }.joined(separator: " ") + "/>")
        rejects("more than 32 image layers", map(String(repeating: #"<imagelayer><image source="a.png"/></imagelayer>"#, count: 33)))
        let pictures = (0...1024).map { "<tile id=\"\($0)\"><image source=\"\($0).png\" width=\"1\" height=\"1\"/></tile>" }.joined()
        rejects("more than 1024 single pictures", map("", sets: "<tileset firstgid=\"1\" tilewidth=\"1\" tileheight=\"1\">\(pictures)</tileset>"))
        let note = String(repeating: "n", count: 256), notes = (0..<64).map { "<property name=\"\($0)\" value=\"\(note)\"/>" }.joined()
        let things = "<objectgroup>" + String(repeating: #"<object template="a.tx"/>"#, count: 600) + "</objectgroup>"
        XCTAssertThrowsError(try LoomTiled.parse(map(things, sets: "")) { _ in "<template><object><properties>\(notes)</properties></object></template>" }) {
            XCTAssertTrue("\($0)".contains("properties of all objects exceed 8388608 bytes"), "\($0)")
        }
        XCTAssertEqual(try parse(map("<objectgroup><object><polyline points=\"\(String(repeating: "0,0 ", count: 256))\"/></object></objectgroup>")).objects[0].points.count, 256)
        let points = String(repeating: "0,0 ", count: 257)
        rejects("more than 256 points", map("<objectgroup><object><polyline points=\"\(points)\"/></object></objectgroup>"))
        let frames = String(repeating: #"<frame tileid="0" duration="9"/>"#, count: 257)
        rejects("more than 256 frames", map("", sets: "<tileset firstgid=\"1\" tilecount=\"1\"><tile id=\"0\"><animation>\(frames)</animation></tile></tileset>"))
        let large = "<tileset><!--" + String(repeating: " ", count: 900_000) + "--></tileset>"
        XCTAssertThrowsError(try LoomTiled.parse(map("", sets: (0..<12).map { "<tileset firstgid=\"\($0 + 1)\" source=\"\($0).tsx\"/>" }.joined())) { _ in large }) {
            XCTAssertTrue("\($0)".contains("exceed 8388608 bytes"), "\($0)")
        }
    }

    func testTextIsReadWithItsEntities() throws {
        let read = try parse("\u{FEFF}<?xml version='1.0'?>\n<!DOCTYPE map SYSTEM \"http://mapeditor.org/dtd/1.0/map.dtd\">\n" + map(#"""
        <objectgroup><object name="a &amp; b &lt;&#x1F986;&#65;&gt; &bogus; &" x="0" y="0"><properties><property name="note">two
        lines &quot;here&quot;</property><property name="on" type="bool" value="true"/></properties></object></objectgroup>
        """#))
        XCTAssertEqual(read.objects.first?.name, "a & b <🦆A> &bogus; &")
        XCTAssertEqual(read.objects.first?.properties, ["note": "two\nlines \"here\"", "on": "true"])
    }
}
