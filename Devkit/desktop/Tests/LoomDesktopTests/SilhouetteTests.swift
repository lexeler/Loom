@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import XCTest

final class SilhouetteTests: XCTestCase {
    private func square(_ side: Int, _ color: String = "#FF0000") -> String { "Rect().fill(\"\(color)\").frame(width: \(side), height: \(side))" }

    private func framed(_ side: Int, _ look: String, _ color: String = "#FF0000") -> String {
        "ZStack { \(square(side, color)) }.frame(width: 60, height: 60)\(look)"
    }

    private func shot(_ body: String) throws -> Data {
        let document = try LoomCompiler.compile("ZStack { \(body) }.fillWidth().fillHeight()")
        let screen = try Screen(document: document, title: "", size: CGSize(width: 100, height: 100), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["silhouette.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testAShapeTakesOneColor() throws {
        let blue = try shot(framed(20, "", "#0000FF"))
        XCTAssertEqual(try shot(framed(20, ".alphaMorphology(color: \"#0000FF\")")), blue)
        XCTAssertNotEqual(try shot(framed(20, "")), blue)
        let two = "HStack(spacing: 0) { \(square(20)) \(square(20, "#00FF00")) }.frame(width: 60, height: 60)", one = "HStack(spacing: 0) { \(square(20, "#0000FF")) \(square(20, "#0000FF")) }.frame(width: 60, height: 60)"
        XCTAssertEqual(try shot(two + ".alphaMorphology(color: \"#0000FF\")"), try shot(one))
    }

    func testAFullViewErodesToASmallerOne() throws {
        XCTAssertEqual(try shot(square(60) + ".alphaMorphology(radius: -10, color: \"#0000FF\")"), try shot(framed(40, "", "#0000FF")))
        XCTAssertEqual(try shot(framed(20, ".alphaMorphology(radius: -10, color: \"#0000FF\")")), try shot(framed(20, ".opacity(0)")))
    }

    func testARadiusGrowsInsideTheFrameOfTheView() throws {
        let grown = try shot(framed(20, ".alphaMorphology(radius: 6, color: \"#0000FF\")"))
        XCTAssertNotEqual(grown, try shot(framed(20, "", "#0000FF")))
        XCTAssertNotEqual(grown, try shot(framed(20, ".alphaMorphology(radius: 7, color: \"#0000FF\")")))
        XCTAssertEqual(try shot(square(60) + ".alphaMorphology(radius: 6, color: \"#0000FF\")"), try shot(square(60, "#0000FF")))
    }

    func testAnInvertedShapeLeavesAHole() throws {
        let hole = "ZStack { \(square(60, "#0000FF")) \(square(60)).alphaMorphology(invert: true, color: \"#0000FF\") }"
        XCTAssertEqual(try shot(hole), try shot(square(60, "#0000FF")))
        XCTAssertEqual(try shot("Rect().fill(\"clear\").frame(width: 60, height: 60).alphaMorphology(invert: true, color: \"#0000FF\")"), try shot("Rect().fill(\"clear\").frame(width: 60, height: 60)"))
        XCTAssertNotEqual(try shot(framed(20, ".alphaMorphology(invert: true, color: \"#0000FF\")")), try shot(framed(20, "", "#0000FF")))
    }

    func testAnEffectIsInsideTheSilhouette() throws {
        let look = ".alphaMorphology(radius: 2, color: \"#0000FF\")"
        XCTAssertEqual(try shot(framed(20, ".colorEffect(\"tint\", \"#00FF00\")" + look)), try shot(framed(20, look)))
        XCTAssertNotEqual(try shot(framed(20, look + ".blur(3)")), try shot(framed(20, look)))
    }
}
