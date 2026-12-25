@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class TextGravityShotTests: XCTestCase {
    private struct Look {
        let box: ClosedRange<Int>, letters: ClosedRange<Int>
        let top: Int, bottom: Int, high: Int, low: Int

        var left: Int { letters.lowerBound - box.lowerBound }
        var right: Int { box.upperBound - letters.upperBound }
        var above: Int { high - top }
        var below: Int { bottom - low }
    }

    private func look(_ body: String, on: Bool, at times: [Double]) throws -> Look {
        let stage = try PaintStage("state on = \(!on)\non turn() { withAnimation(1) { on = !on } }\nZStack(alignment: .topLeading) { \(body) }.font(size: 14).color(\"#000000\").padding(20).fillWidth().fillHeight().background(\"#ffffff\")", CGSize(width: 300, height: 120))
        stage.session.flushed = { [transitions = stage.painter.transitions] in transitions.flushed($0, animation: $1) }
        stage.painter.follow(stage.session)
        stage.before = { [unowned stage] time in if time == 1 { _ = stage.session.runtime.handle("turn", []) } }
        let picture = try XCTUnwrap(TestPNG.decode(stage.shot([0] + times)))
        var box: [Int] = [], rows: [Int] = [], letters: [Int] = [], lines: [Int] = []
        for y in 0..<picture.height {
            for x in 0..<picture.width {
                let (r, g, b) = picture.rgb(x, y)
                if g > 200, r < 60, b < 60 { box.append(x); rows.append(y) }
                if g < 100 { letters.append(x); lines.append(y) }
            }
        }
        return Look(box: try XCTUnwrap(box.min())...XCTUnwrap(box.max()), letters: try XCTUnwrap(letters.min())...XCTUnwrap(letters.max()),
                    top: try XCTUnwrap(rows.min()), bottom: try XCTUnwrap(rows.max()), high: try XCTUnwrap(lines.min()), low: try XCTUnwrap(lines.max()))
    }

    private static let moments = [[1.0], [1, 1.2], [1, 1.5], [1, 1.8], [1, 2.5]]

    func testATextKeepsItsPlaceInABoxThatChangesItsWidth() throws {
        for on in [true, false] {
            for (align, name) in [(".center", "center"), (".leading", "leading"), (".trailing", "trailing")] {
                let body = "Text(\"HHHH\").textAlign(\(align)).frame(width: on ? 220 : 60, height: 30).background(\"#00ff00\")"
                let looks = try Self.moments.map { try look(body, on: on, at: $0) }, rest = looks[looks.count - 1]
                XCTAssertNotEqual(looks[2].box, rest.box)
                for look in looks {
                    switch name {
                    case "center": XCTAssertLessThanOrEqual(abs(look.left - look.right), 2, "\(name) \(on)")
                    case "leading": XCTAssertLessThanOrEqual(abs(look.left - rest.left), 1, "\(name) \(on)")
                    default: XCTAssertLessThanOrEqual(abs(look.right - rest.right), 1, "\(name) \(on)")
                    }
                }
            }
        }
    }

    func testATextStaysInTheMiddleOfABoxThatChangesItsHeight() throws {
        for on in [true, false] {
            let looks = try Self.moments.map { try look("Text(\"HHHH\").frame(width: 100, height: on ? 80 : 24).background(\"#00ff00\")", on: on, at: $0) }
            for look in looks { XCTAssertLessThanOrEqual(abs((look.above - look.below) - (looks[looks.count - 1].above - looks[looks.count - 1].below)), 2, "\(on)") }
        }
    }

    func testANewTextGrowsFromTheMiddleOfItsBox() throws {
        for on in [true, false] {
            for align in [".leading", ".center", ".trailing"] {
                for transition in ["", ".contentTransition(\"fade\")"] {
                    let body = "HStack { Text(on ? \"HHHHHHHHHHHH\" : \"HHHH\").textAlign(\(align))\(transition).background(\"#00ff00\") }.frame(width: 260)"
                    for times in [[1, 1.5], [1, 1.8]] {
                        let look = try look(body, on: on, at: times)
                        XCTAssertLessThanOrEqual(abs((look.letters.lowerBound + look.letters.upperBound) - (look.box.lowerBound + look.box.upperBound)), 3, "\(align) \(transition) \(on) \(times)")
                    }
                }
            }
        }
    }

    func testATextThatLeavesStaysWhereItWas() throws {
        let body = "HStack { Text(on ? \"HHHHHHHHHHHH\" : \"HHHH\").contentTransition(\"fade\").background(\"#00ff00\") }.frame(width: 260)"
        let first = try look(body, on: true, at: [1]), old = try look(body, on: true, at: [0.5])
        XCTAssertLessThanOrEqual(abs(first.letters.lowerBound - old.letters.lowerBound), 1)
        XCTAssertLessThanOrEqual(abs(first.letters.upperBound - old.letters.upperBound), 1)
    }

    func testACounterKeepsToTheEdgeAsInLoomUI() throws {
        let body = "Text(\"1111\").counter().textAlign(.leading).frame(width: on ? 220 : 60, height: 30).background(\"#00ff00\")"
        let looks = try Self.moments.map { try look(body, on: true, at: $0) }
        for look in looks { XCTAssertLessThanOrEqual(abs(look.left - looks[0].left), 1) }
    }
}
