#if os(Linux) || os(Windows)
@testable import LoomDesktop
import Foundation
import XCTest

final class TiledMapTests: XCTestCase {
    private static let art = """
    import p2d
    pixels tiles(palette: ["r": "#ff0000", "g": "#00ff00", "b": "#0000ff"], size: [6, 2], data: "rrggbb rrggbb")
    pixels sky(palette: ["w": "#ffffff", "k": "#000000"], size: [2, 1], data: "wk")

    """

    private static let set = #"<tileset name="set" tilewidth="2" tileheight="2" tilecount="3" columns="3"><image source="art/tiles" width="6" height="2"/><tile id="2"><animation><frame tileid="2" duration="200"/><frame tileid="0" duration="200"/></animation></tile></tileset>"#

    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("maps/sets"), withIntermediateDirectories: true)
        try Data(Self.set.utf8).write(to: folder.appendingPathComponent("maps/sets/set.tsx"))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func world(_ layers: String, _ arguments: String = "", _ steps: [String] = [], _ attributes: String = "") throws -> Data {
        let map = #"<map version="1.10" orientation="orthogonal" width="4" height="3" tilewidth="2" tileheight="2" \#(attributes)><tileset firstgid="1" source="sets/set.tsx"/>\#(layers)</map>"#
        try Data(map.utf8).write(to: folder.appendingPathComponent("maps/level.tmx"))
        return try shot("Physics(gravity: [0, 0], bounds: false\(arguments)) { Tilemap(\"level\", scale: 5) }.frame(width: 80, height: 60)", steps, declaring: "tilemap level(tiled: \"maps/level.tmx\")\n")
    }

    private func shot(_ body: String, _ steps: [String] = [], declaring: String = "") throws -> Data {
        let page = folder.appendingPathComponent("page.loom"), picture = folder.appendingPathComponent("out.png")
        try Data((Self.art + declaring + "ZStack(align: .topLeading) { \(body) }.frame(width: 80, height: 60).background(\"#808080\")").utf8).write(to: page)
        let options = try Options([page.path, "--size", "80x60", "--scale", "1"] + steps + ["--shot", picture.path])
        XCTAssertTrue(try Desktop.run(Screen(options), options))
        return try Data(contentsOf: picture)
    }

    private func rect(_ color: String, _ x: Double, _ y: Double, _ width: Double, _ height: Double, _ rest: String = "") -> String {
        "Rect().fill(\"\(color)\").frame(width: \(width), height: \(height))\(rest).offset(x: \(x), y: \(y))\n"
    }

    private func layer(_ cells: String, _ attributes: String = "") -> String {
        #"<layer name="l" width="4" height="3" \#(attributes)><data encoding="csv">\#(cells)</data></layer>"#
    }

    func testAMapFromFilesShowsOffsetTintAndOpacity() throws {
        let corner = "1,2,0,0,0,0,0,0,0,0,0,1"
        XCTAssertEqual(try world(layer(corner)), try shot(rect("#ff0000", 0, 0, 10, 10) + rect("#00ff00", 10, 0, 10, 10) + rect("#ff0000", 30, 20, 10, 10)))
        XCTAssertEqual(try world(layer(corner, "offsetx='3' offsety='2'")), try shot(rect("#ff0000", 15, 10, 10, 10) + rect("#00ff00", 25, 10, 10, 10) + rect("#ff0000", 45, 30, 10, 10)))
        XCTAssertEqual(try world(layer(corner, "tintcolor='#800080'")), try shot(rect("#800000", 0, 0, 10, 10) + rect("#000000", 10, 0, 10, 10) + rect("#800000", 30, 20, 10, 10)))
    }

    func testAMissingOrForeignFileIsNamed() throws {
        func message(_ source: String) throws -> String {
            let map = #"<map orientation="orthogonal" width="1" height="1" tilewidth="2" tileheight="2"><tileset firstgid="1" source="\#(source)"/></map>"#
            let page = folder.appendingPathComponent("page.loom")
            try Data(map.utf8).write(to: folder.appendingPathComponent("maps/level.tmx"))
            try Data("import p2d\ntilemap level(tiled: \"maps/level.tmx\")\nPhysics { Tilemap(\"level\") }".utf8).write(to: page)
            do { _ = try Screen(Options([page.path])) } catch { return "\(error)" }
            return "opened"
        }
        XCTAssertTrue(try message("sets/set.tsx").contains("opened"))
        let missing = try message("sets/none.tsx")
        XCTAssertTrue(missing.contains("sets/none.tsx: ") && !missing.contains("Domain"), missing)
        XCTAssertTrue(try message("../../set.tsx").contains("leaves the source directory"))
        XCTAssertTrue(try message("page.loom").contains("page.loom is not a Tiled tileset"))
    }

    func testParallaxFollowsTheCamera() throws {
        let map = layer("1,0,0,0,0,0,0,0,0,0,0,0", "parallaxx='0.5'") + layer("0,0,0,0,2,0,0,0,0,0,0,0")
        XCTAssertEqual(try world(map), try shot(rect("#ff0000", 0, 0, 10, 10) + rect("#00ff00", 0, 10, 10, 10)))
        XCTAssertEqual(try world(map, ", camera: .fixed(at: [20, 10])"), try shot(rect("#ff0000", 30, 20, 10, 10) + rect("#00ff00", 20, 30, 10, 10)))
    }

    func testImageLayersRepeatBehindTheTiles() throws {
        let sky = "<imagelayer name='sky' offsetx='2' repeatx='1'><image source='sky' width='2' height='1'/></imagelayer>"
        let stripes = (0..<8).map { n -> String in
            let x = Double(n) * 10
            return rect("#ffffff", x, 0, 5, 5) + rect("#000000", x + 5, 0, 5, 5)
        }.joined()
        XCTAssertEqual(try world(sky + layer("0,1,0,0,0,0,0,0,0,0,0,0")), try shot(stripes + rect("#ff0000", 10, 0, 10, 10)))
        XCTAssertEqual(try world(layer("0,1,0,0,0,0,0,0,0,0,0,0") + sky.replacingOccurrences(of: "repeatx='1'", with: "")), try shot(rect("#ff0000", 10, 0, 10, 10) + rect("#ffffff", 10, 0, 5, 5) + rect("#000000", 15, 0, 5, 5)))
    }

    func testImageLayersAndTileObjectsTakeTintAndTransparentColor() throws {
        let sky = "<imagelayer name='sky' tintcolor='#800080'><image source='sky' trans='000000' width='2' height='1'/></imagelayer>"
        let things = "<objectgroup name='things' tintcolor='#800080'><object gid='1' x='4' y='8' width='4' height='2'/></objectgroup>"
        XCTAssertEqual(try world(sky + things), try shot(rect("#800080", 0, 0, 5, 5) + rect("#800000", 20, 30, 20, 10)))
    }

    func testAnimatedTilesFollowTheTimeOfTheGame() throws {
        let map = layer("3,2,0,0,0,0,0,0,0,0,0,0"), green = rect("#00ff00", 10, 0, 10, 10)
        let first = try shot(rect("#0000ff", 0, 0, 10, 10) + green), second = try shot(rect("#ff0000", 0, 0, 10, 10) + green)
        XCTAssertEqual(try world(map), first)
        XCTAssertEqual(try world(map, "", ["--wait", "0.21"]), second)
        XCTAssertEqual(try world(map, "", ["--wait", "0.21", "--wait", "0.2"]), first)
        XCTAssertEqual(try world(map, ", paused: true", ["--wait", "0.21"]), first)
        XCTAssertEqual(try world(map, ", timeScale: 0.5", ["--wait", "0.21"]), first)
    }

    func testATileOfASecondLastsASecond() throws {
        try Data(Self.set.replacingOccurrences(of: "duration=\"200\"", with: "duration=\"1000\"").utf8).write(to: folder.appendingPathComponent("maps/sets/set.tsx"))
        let map = layer("3,0,0,0,0,0,0,0,0,0,0,0"), first = try shot(rect("#0000ff", 0, 0, 10, 10)), second = try shot(rect("#ff0000", 0, 0, 10, 10))
        XCTAssertEqual(try world(map, "", ["--wait", "0.9"]), first)
        XCTAssertEqual(try world(map, "", ["--wait", "1.1"]), second)
        XCTAssertEqual(try world(map, "", ["--wait", "1.1", "--wait", "1.1"]), first)
        XCTAssertEqual(try world(map, ", timeScale: 0.5", ["--wait", "2.2"]), second)
    }

    func testTheBackgroundOfTheMapAndTheOpacityOfAnObjectShow() throws {
        let thing = "<objectgroup name='things'><object gid='1' x='4' y='4' opacity='0.5'/></objectgroup>"
        XCTAssertEqual(try world(thing, "", [], "backgroundcolor='#102030'"), try shot(rect("#102030", 0, 0, 40, 30) + rect("#ff0000", 20, 10, 10, 10, ".opacity(0.5)")))
    }

    func testASmallPictureRepeatsOverTheWholeView() throws {
        let sky = "<imagelayer name='sky' repeatx='1' repeaty='1'><image source='sky' width='2' height='1'/></imagelayer>"
        let white = (0..<80).filter { $0 % 2 == 0 }.map { rect("#ffffff", Double($0), 0, 1, 60) }.joined()
        let map = #"<map version="1.10" orientation="orthogonal" width="80" height="60" tilewidth="1" tileheight="1">\#(sky)</map>"#
        try Data(map.utf8).write(to: folder.appendingPathComponent("maps/level.tmx"))
        let shown = try shot("Physics(gravity: [0, 0], bounds: false) { Tilemap(\"level\") }.frame(width: 80, height: 60)", [], declaring: "tilemap level(tiled: \"maps/level.tmx\")\n")
        XCTAssertEqual(shown, try shot(rect("#000000", 0, 0, 80, 60) + white))
    }

    func testTileObjectsTurnAndStandInTheirLayer() throws {
        let things = "<objectgroup name='things' opacity='0.5'><object gid='1' x='4' y='8' width='4' height='2'/><object gid='2' x='10' y='4' width='2' height='4' rotation='90'/></objectgroup>"
        let expected = rect("#ff0000", 20, 30, 20, 10, ".opacity(0.5)") + rect("#00ff00", 50, 20, 20, 10, ".opacity(0.5)")
        XCTAssertEqual(try world(things), try shot(expected))
        XCTAssertEqual(try world("<objectgroup name='things'><object gid='1' x='10' y='2' width='400' height='4' rotation='90'/></objectgroup>"), try shot(rect("#ff0000", 50, 10, 20, 50)))
        XCTAssertEqual(try world(things + layer("0,0,0,0,0,0,0,0,0,0,0,2")), try shot(expected + rect("#00ff00", 30, 20, 10, 10)))
    }
}
#endif
