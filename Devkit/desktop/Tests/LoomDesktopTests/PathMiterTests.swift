@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import XCTest

final class PathMiterTests: XCTestCase {
    private static let size = 200, tip = 80

    private func shot(_ body: String) throws -> TestPNG.Picture {
        let source = "ZStack { \(body) }.frame(width: \(Self.size), height: \(Self.size)).background(\"#ffffff\")"
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: Self.size, height: Self.size), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["miter.loom", "--scale", "1", "--shot", file.path])))
        return try XCTUnwrap(TestPNG.decode(Data(contentsOf: file)))
    }

    private func wedge(_ degrees: Double) -> String {
        let side = 100 * tan(degrees / 2 * .pi / 180)
        return "M\(100 - side) \(Self.tip + 100) L100 \(Self.tip) L\(100 + side) \(Self.tip + 100)"
    }

    private func path(_ degrees: Double, _ modifiers: String = "") -> String {
        "Path(\"\(wedge(degrees))\").contentMode(\"original\").border(\"#000000\", width: 8)\(modifiers).frame(width: \(Self.size), height: \(Self.size))"
    }

    private func height(_ picture: TestPNG.Picture) throws -> Int {
        let rows = (0..<picture.height).filter { y in (0..<picture.width).contains { picture.rgb($0, y).r < 200 } }
        return Self.tip - (try XCTUnwrap(rows.first))
    }

    func testAPathKeepsItsPointUpToTheLimitOfLoomUI() throws {
        for (degrees, reach) in [(11.0, 0...5), (12, 34...39), (19.75, 21...24), (28, 14...17), (60, 6...8)] as [(Double, ClosedRange<Int>)] {
            XCTAssertTrue(reach.contains(try height(shot(path(degrees)))), "\(degrees)")
            XCTAssertTrue(reach.contains(try height(shot(path(degrees, ".fill(\"#000000\").opacity(0.5)")))), "\(degrees) in a group")
            let masked = "Rect().fill(\"#000000\").frame(width: \(Self.size), height: \(Self.size)).mask(path: \"\(wedge(degrees))\", stroke: 8)"
            XCTAssertTrue(reach.contains(try height(shot(masked))), "\(degrees) as a mask")
        }
        for join in ["round", "bevel"] {
            XCTAssertLessThanOrEqual(try height(shot(path(19.75, ".lineJoin(\"\(join)\")"))), 5, join)
        }
    }

    func testAMaskThatIsScaledOnOneAxisIsStretchedWithItsCutPoint() throws {
        let line = "M97 180 L100 80 L103 180"
        let masked = "Rect().fill(\"#000000\").frame(width: \(Self.size), height: \(Self.size)).mask(path: \"\(line)\", stroke: 8)", scale = ".scale(x: 4, y: 1)"
        XCTAssertEqual(try height(shot(masked + scale)), try height(shot(masked)))
        XCTAssertTrue((60...68).contains(try height(shot(masked + ".blend(\"multiply\")" + scale))))
    }

    func testADrawingKeepsItsOwnMiterLimit() throws {
        func drawing(_ degrees: Double, _ attributes: String = "") throws -> Int {
            let line = "<path d='\(wedge(degrees))' fill='none' stroke='#000000' stroke-width='8' \(attributes)/>"
            return try height(shot("Svg(\"\"\"<svg viewBox=\"0 0 200 200\">\(line)</svg>\"\"\").frame(width: \(Self.size), height: \(Self.size))"))
        }
        XCTAssertLessThanOrEqual(try drawing(28), 5)
        XCTAssertGreaterThan(try drawing(30), 12)
        XCTAssertGreaterThan(try drawing(28, "stroke-miterlimit='10'"), 13)
        XCTAssertLessThanOrEqual(try drawing(60, "stroke-miterlimit='1'"), 5)
    }
}
