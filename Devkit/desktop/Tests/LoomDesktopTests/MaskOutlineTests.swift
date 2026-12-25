@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import XCTest

final class MaskOutlineTests: XCTestCase {
    private func shot(_ mask: String, _ modifiers: String = "", scale: Int = 1, depth: Int = 0) throws -> Data {
        var view = "ZStack { Rect().fill(\"red\") Rect().fill(\"blue\").frame(width: 30, height: 80) }.frame(width: 80, height: 80).mask(path: \(mask))\(modifiers)"
        for _ in 0..<depth { view = "ZStack { \(view) }.frame(width: 80, height: 80).mask(path: \"M0 0 H80 V80 H0 Z\")" }
        let screen = try Screen(document: LoomCompiler.compile("ZStack { \(view) }.frame(width: 100, height: 100)"), title: "", size: CGSize(width: 100, height: 100), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["mask.loom", "--scale", String(scale), "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    private func bands(_ rows: ClosedRange<Int>...) -> String {
        "\"" + rows.map { "M10 \($0.lowerBound) H70 V\($0.upperBound) H10 Z" }.joined(separator: " ") + "\""
    }

    private func line(_ widths: String, _ rule: String = ", fillRule: \"evenOdd\"", path: String = "M10 40 H70") -> String { "\"\(path)\", outline: \(widths)\(rule)" }

    func testEvenOddLeavesTheRingBetweenTwoWidths() throws {
        let ring = bands(30...36, 44...50)
        for modifiers in ["", ".rotation(90)", ".rotation(180)", ".scale(x: -1, y: 1)", ".opacity(0.5)", ".cornerRadius(8).clip()"] {
            let expected = try shot(ring, modifiers)
            for widths in ["[20, 8]", "[8, 20]"] { XCTAssertEqual(try shot(line(widths), modifiers), expected, "\(widths)\(modifiers)") }
            XCTAssertNotEqual(try shot(line("[20]"), modifiers), expected, modifiers)
        }
        XCTAssertEqual(try shot(line("[20, 8]"), scale: 2), try shot(ring, scale: 2))
    }

    func testEveryFurtherWidthFillsOrOpensTheRingAgain() throws {
        XCTAssertEqual(try shot(line("[8, 32, 20]")), try shot(bands(24...30, 36...44, 50...56)))
        XCTAssertEqual(try shot(line("[40, 32, 20, 8]")), try shot(bands(20...24, 30...36, 44...50, 56...60)))
    }

    func testARingInsideManyMasksKeepsItsHole() throws {
        XCTAssertEqual(try shot(line("[20, 8]"), depth: 15), try shot(bands(30...36, 44...50), depth: 15))
        XCTAssertEqual(try shot(line("[20, 8]"), depth: 15), try shot(line("[20, 8]")))
    }

    func testEqualWidthsCancelEachOther() throws {
        for path in ["M10 40 H70", "M12 58 Q40 4 68 58"] {
            let nothing = try shot(line("[20.6]", path: path), ".opacity(0)")
            for widths in ["[2.8, 2.8]", "[20.6, 8.4, 8.4, 20.6]"] { XCTAssertEqual(try shot(line(widths, path: path)), nothing, "\(widths) \(path)") }
            XCTAssertEqual(try shot(line("[20.6, 20.6, 8.4]", path: path)), try shot(line("[8.4]", path: path)), path)
            for widths in ["[20.6, 8.4, 8.4]", "[20.6, 20.6, 20.6]"] { XCTAssertEqual(try shot(line(widths, path: path)), try shot(line("[20.6]", path: path)), "\(widths) \(path)") }
            XCTAssertNotEqual(try shot(line("[8.4]", path: path)), nothing, path)
        }
    }

    func testOtherOutlinesAreFilledAsOneShape() throws {
        let solid = try shot(bands(30...50))
        XCTAssertEqual(try shot(line("[20, 8]", "")), solid)
        XCTAssertEqual(try shot(line("[8, 20]", ", fillRule: \"nonZero\"")), solid)
        XCTAssertEqual(try shot(line("[20]")), solid)
        XCTAssertEqual(try shot("\"M10 40 H70\", stroke: 20, fillRule: \"evenOdd\""), solid)
    }
}
