@testable import LoomDesktop
@testable import LoomRenderer
import LoomCore
import XCTest

final class TracedPathTests: XCTestCase {
    private static let source = """
    state shift = 0
    state wide = 40
    state thick = 2
    state tint = "#3366cc"
    let bars = join(map(range(20), i => "M\\(i * 5 + 3) 4v\\(6 + i % 7)"), "")
    ZStack(alignment: .topLeading) {
        Path(bars).contentMode("original").border(tint, thick).lineCap("round").frame(width: 120, height: 20).id("whole")
        ZStack(alignment: .topLeading) {
            Path(bars).contentMode("original").border("#cc3333", thick).lineCap("round").frame(width: 120, height: 20)
        }.frame(width: wide, height: 20).clip()
        Path(bars + "z").fill(tint).border("#22aa55", 1).frame(width: 100 + wide, height: 40).offset(x: shift, y: 30).opacity(0.8).id("filled")
        Path(bars).border("#884400", 2, dash: [3, 2]).frame(width: 90, height: 30).offset(x: 10, y: 90)
    }.frame(width: 200, height: 160)
    """

    private func stage(_ state: [String: Value] = [:]) throws -> PaintStage {
        let stage = try PaintStage(Self.source)
        state.forEach { stage.session.runtime.set($0.key, $0.value) }
        return stage
    }

    private func find(_ id: String, _ stage: PaintStage) throws -> Element {
        func search(_ e: Element) -> Element? { e.style.id == id ? e : e.children.lazy.compactMap(search).first }
        return try XCTUnwrap(stage.session.runtime.root.flatMap(search))
    }

    func testAPathThatStaysIsDrawnAgainWithoutItsSteps() throws {
        let still = try stage()
        XCTAssertEqual(try still.shot(0, 0.1, 0.2), try stage().shot(0))
        let whole = try XCTUnwrap(still.painter.look(find("whole", still)).traced)
        XCTAssertEqual(whole.fill, 0)
        XCTAssertNotEqual(whole.stroke, 0)
        let filled = try XCTUnwrap(still.painter.look(find("filled", still)).traced)
        XCTAssertNotEqual(filled.fill, 0)
        XCTAssertNotEqual(filled.stroke, 0)
        XCTAssertNotEqual(filled.fill, filled.stroke)
    }

    func testAPathFollowsItsPlaceSizeAndStyle() throws {
        let changes: [(String, Value)] = [("shift", .double(12.5)), ("wide", .int(71)), ("thick", .int(4)), ("tint", .string("#aa00aa"))]
        let changed = try stage()
        _ = try changed.shot(0, 0.1)
        var state: [String: Value] = [:]
        var earlier = try changed.shot(0.2)
        for (name, value) in changes {
            state[name] = value
            changed.session.runtime.set(name, value)
            let shot = try changed.shot(0.3, 0.4)
            XCTAssertEqual(shot, try stage(state).shot(0), name)
            XCTAssertNotEqual(shot, earlier, name)
            earlier = shot
        }
    }

    func testAKeptPathOfAnotherCaptureIsTracedAgain() throws {
        let first = try stage(), picture = try first.shot(0, 0.1)
        _ = try PaintStage("Rect().fill(\"#ff0000\").frame(width: 20, height: 20)").shot(0)
        XCTAssertEqual(try first.shot(0.2), picture)
    }
}
