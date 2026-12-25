@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class GlassBakedTests: XCTestCase {
    private func glass(_ fields: [String: Value], corner: Double = 0, size: CGSize = CGSize(width: 100, height: 60)) throws -> BakedGlass {
        let backdrop = Value.record(["material": .string("glass"), "look": .string("baked")].merging(fields) { $1 })
        XCTAssertTrue(GlassLook.isBaked(backdrop))
        return BakedGlass(backdrop, try Palette(file: nil, name: "Day"), corner: corner, size: size, scale: 2)
    }

    private func shot(_ view: String) throws -> Data {
        let source = "ZStack { \(view) }.fillWidth().fillHeight().background(\"#3388ff\")"
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 100, height: 80), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["glass.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testTheFillFollowsTheTintAndTheAppearance() throws {
        func bytes(_ fields: [String: Value]) throws -> [Int] { try glass(fields).key.fill.map { Int(($0 * 255).rounded()) } }
        let dark = Value.string("dark"), red = Value.string("#ff0000")
        XCTAssertEqual(try bytes([:]), [255, 255, 255, 247])
        XCTAssertEqual(try bytes(["appearance": dark]), [0, 0, 0, 77])
        XCTAssertEqual(try bytes(["appearance": dark, "tintAlpha": .double(0.2)]), [0, 0, 0, 61])
        XCTAssertEqual(try bytes(["tint": red, "tintAlpha": .double(0.5)]), [255, 128, 128, 247])
        XCTAssertEqual(try bytes(["tint": red, "tintAlpha": .double(0.5), "customTint": .bool(true)]), [255, 0, 0, 247])
        XCTAssertEqual(try bytes(["tint": red, "appearance": dark]), [255, 0, 0, 240])
        XCTAssertEqual(try bytes(["appearance": dark, "tintAlpha": .double(.nan)]), [0, 0, 0, 77])
        XCTAssertEqual(try bytes(["tint": .list([.double(.nan), .double(1), .double(0)])]), [0, 255, 0, 247])
    }

    func testTheRadiusComesFromTheGlassThenTheViewAndFitsTheView() throws {
        XCTAssertEqual(try glass([:]).key.radius, 16)
        XCTAssertEqual(try glass([:], corner: 9).key.radius, 9)
        XCTAssertEqual(try glass(["radius": .int(12)], corner: 9).key.radius, 12)
        XCTAssertEqual(try glass(["radius": .int(999)]).key.radius, 30)
        XCTAssertEqual(try glass(["radius": .double(.nan)]).key.radius, 16)
    }

    func testTheRimFadesDownwardsAndKeepsItsMiddle() throws {
        let tall = try glass(["radius": .int(20)]).rim(height: 100)
        XCTAssertEqual(tall.stops.map(\.at), [0, 0.2, 0.8, 1])
        XCTAssertEqual(tall.stops[0].ink.a, 0.9, accuracy: 1e-9)
        XCTAssertEqual(tall.stops[3].ink.a, 0.35, accuracy: 1e-9)
        XCTAssertEqual(tall.stops[1].ink.a - tall.stops[2].ink.a, 0.55 / 41, accuracy: 1e-9)
        let capsule = try glass(["radius": .int(999), "appearance": .string("dark")]).rim(height: 60)
        XCTAssertEqual(capsule.stops.map(\.at), [0, 0.5, 0.5, 1])
        XCTAssertEqual([capsule.stops[0].ink.a, capsule.stops[3].ink.a], [0.22, 0.06])
    }

    func testDarkGlassShowsWhatIsBehindIt() throws {
        let frame = ".frame(width: 60, height: 40)", bare = "shadow: false, border: false"
        XCTAssertEqual(try shot("Spacer()\(frame).glass(radius: 12, appearance: \"dark\", look: \"baked\", \(bare))"),
                       try shot("Spacer()\(frame).background(\"#0000004d\").cornerRadius(12)"))
    }

    func testTheShadowAndTheBorderCanBeLeftOut() throws {
        func baked(_ options: String) throws -> Data { try shot("Spacer().frame(width: 60, height: 40).glass(radius: 12, look: \"baked\"\(options))") }
        let pictures = try ["", ", shadow: false", ", border: false", ", shadow: false, border: false"].map(baked)
        XCTAssertEqual(Set(pictures).count, 4)
        XCTAssertEqual(try baked(", shadow: true, border: true"), pictures[0])
        XCTAssertEqual(pictures[3], try shot("Spacer().frame(width: 60, height: 40).background(\"#fffffff7\").cornerRadius(12)"))
    }

    func testTheGlassLiesOnTheFillOfTheView() throws {
        let frame = ".frame(width: 60, height: 40)", glass = ".glass(radius: 12, appearance: \"dark\", look: \"baked\", shadow: false, border: false)"
        let below = try shot("ZStack { Rect()\(frame).fill(\"#00aa00\"); Spacer()\(frame)\(glass) }")
        XCTAssertEqual(try shot("Rect()\(frame).fill(\"#00aa00\")\(glass)"), below)
        XCTAssertEqual(try shot("Spacer()\(frame).background(\"#00aa00\")\(glass)"), below)
    }

    func testOnlyTheCornerRadiusOfTheViewReachesTheGlass() throws {
        let glass = "appearance: \"dark\", look: \"baked\", shadow: false"
        func circle(_ options: String) throws -> Data { try shot("Circle().frame(width: 60, height: 60).glass(\(options)\(glass))") }
        XCTAssertEqual(try circle(""), try circle("radius: 16, "))
        XCTAssertNotEqual(try circle(""), try circle("radius: 30, "))
    }

    func testAPathTakesTheSameFill() throws {
        func path(_ look: String, fill: String = "clear") throws -> Data {
            try shot("Path(\"M0 0L60 0L30 40Z\").fill(\"\(fill)\").frame(width: 60, height: 40)\(look)")
        }
        let baked = try path(".glass(appearance: \"dark\", look: \"baked\", shadow: false)")
        XCTAssertNotEqual(baked, try path(".glass(appearance: \"dark\", shadow: false)"))
        XCTAssertNotEqual(baked, try path(""))
        XCTAssertEqual(baked, try path("", fill: "#0000004d"))
        let clear: Double = 1 - 0.302
        let cover: Double = 1 - clear * clear * (1 - 0.32 * 0.302)
        XCTAssertEqual(try glass(["appearance": .string("dark")]).inside.a, cover, accuracy: 1e-3)
    }
}
