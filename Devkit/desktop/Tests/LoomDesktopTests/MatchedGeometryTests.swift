@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class MatchedGeometryTests: XCTestCase {
    private func stage(_ body: String, state: String = "state on = false", settings: String = "") throws -> PaintStage {
        let stage = try PaintStage("\(settings)\n\(state)\non turn() { withAnimation(1) { on = !on } }\nZStack(alignment: .topLeading) { \(body) }.fillWidth().fillHeight()")
        stage.session.flushed = { [transitions = stage.painter.transitions] in transitions.flushed($0, animation: $1) }
        stage.painter.follow(stage.session)
        return stage
    }

    private func find(_ id: String, _ stage: PaintStage) throws -> Element {
        func find(_ e: Element) -> Element? { e.style.id == id ? e : e.children.lazy.compactMap(find).first }
        return try XCTUnwrap(find(stage.session.runtime.root), id)
    }

    private func look(_ stage: PaintStage, _ id: String = "new") throws -> Shown { stage.painter.shown(try find(id, stage)).look }

    private func change(_ stage: PaintStage, _ on: Bool = true, at time: Double) -> Double? {
        stage.session.runtime.set("on", .bool(on))
        return stage.frame(time)
    }

    private func check(_ frame: CGRect, _ x: Double, _ y: Double, _ width: Double, _ height: Double, line: UInt = #line) {
        for (value, wanted) in [(frame.minX, x), (frame.minY, y), (frame.width, width), (frame.height, height)] {
            XCTAssertEqual(Double(value), wanted, accuracy: 0.01, line: line)
        }
    }

    private static let swap = """
    if on { ZStack(alignment: .topLeading) { Rect().fill("#0000ff").frame(width: 80, height: 60).cornerRadius(20).matchedGeometry("m").animation("linear", duration: 1).id("new") }.margin(leading: 100, top: 40) }
    else { Rect().fill("#0000ff").frame(width: 40, height: 20).cornerRadius(4).margin(leading: 10, top: 20).matchedGeometry("m").animation("linear", duration: 1).id("old") }
    """

    func testAViewMovesGrowsAndRoundsOutOfTheOneThatWent() throws {
        let stage = try stage(Self.swap)
        XCTAssertNil(stage.frame(0))
        XCTAssertNotNil(change(stage, at: 1))
        check(try look(stage).frame, -90, -20, 40, 20)
        XCTAssertEqual(try look(stage).radii.tl, 4, accuracy: 0.01)
        XCTAssertNotNil(stage.frame(1.5))
        check(try look(stage).frame, -45, -10, 60, 40)
        XCTAssertEqual(try look(stage).radii.tl, 12, accuracy: 0.01)
        XCTAssertNil(stage.frame(2))
        check(try look(stage).frame, 0, 0, 80, 60)
        XCTAssertNil(stage.frame(3))
    }

    func testAMoveThatTurnsBackStartsFromWhatIsOnTheScreen() throws {
        let stage = try stage(Self.swap)
        _ = stage.frame(0)
        _ = change(stage, at: 1)
        _ = stage.frame(1.5)
        XCTAssertNotNil(change(stage, false, at: 1.5))
        check(try look(stage, "old").frame, 55, 30, 60, 40)
        XCTAssertEqual(try look(stage, "old").radii.tl, 12, accuracy: 0.01)
        _ = stage.frame(2.5)
        check(try look(stage, "old").frame, 10, 20, 40, 20)
    }

    func testAnAnimatedUpdateMovesViewsWithoutAnAnimationOfTheirOwn() throws {
        let plain = Self.swap.replacingOccurrences(of: #".animation("linear", duration: 1)"#, with: "")
        let stage = try stage(plain)
        _ = stage.frame(0)
        XCTAssertTrue(stage.session.runtime.handle("turn", []))
        XCTAssertNotNil(stage.frame(1))
        check(try look(stage).frame, -90, -20, 40, 20)
        XCTAssertNotNil(stage.frame(1.5))
        XCTAssertTrue((41..<79).contains(Double(try look(stage).frame.width)))
        XCTAssertNil(stage.frame(2))
        check(try look(stage).frame, 0, 0, 80, 60)
        let still = try self.stage(plain)
        _ = still.frame(0)
        XCTAssertNil(change(still, at: 1))
        check(try look(still).frame, 0, 0, 80, 60)
    }

    func testAStructuralUpdateMovesThemToo() throws {
        let body = "if on { Rect().frame(width: 80, height: 60).matchedGeometry(\"m\").id(\"new\") } else { Rect().frame(width: 40, height: 20).matchedGeometry(\"m\") }"
        let stage = try stage(body, settings: "meta structuralAnimation = 1")
        _ = stage.frame(0)
        XCTAssertNotNil(change(stage, at: 1))
        check(try look(stage).frame, 0, 0, 40, 20)
        XCTAssertNil(stage.frame(2))
        check(try look(stage).frame, 0, 0, 80, 60)
    }

    func testNothingMovesWhileTheOldViewStaysOrWithAnotherName() throws {
        for (old, new) in [("Rect().frame(width: 40, height: 20).matchedGeometry(\"m\")", "m"), ("if !on { Rect().frame(width: 40, height: 20).matchedGeometry(\"m\") }", "n"), ("if !on { Rect().frame(width: 40, height: 20).matchedGeometry(\"\") }", "")] {
            let stage = try stage("\(old)\nif on { Rect().frame(width: 80, height: 60).matchedGeometry(\"\(new)\").animation(\"linear\", duration: 1).id(\"new\") }")
            _ = stage.frame(0)
            XCTAssertNil(change(stage, at: 1), new)
            check(try look(stage).frame, 0, 0, 80, 60)
        }
    }

    func testOnlyOneNewViewTakesTheMove() throws {
        let body = "if on { Rect().frame(width: 80, height: 60).matchedGeometry(\"m\").animation(\"linear\", duration: 1).id(\"new\")\nRect().frame(width: 90, height: 70).matchedGeometry(\"m\").animation(\"linear\", duration: 1).id(\"other\") } else { Rect().frame(width: 40, height: 20).matchedGeometry(\"m\") }"
        let stage = try stage(body)
        _ = stage.frame(0)
        _ = change(stage, at: 1)
        check(try look(stage).frame, 0, 0, 40, 20)
        check(try look(stage, "other").frame, 0, 0, 90, 70)
    }

    func testScaledAndShiftedViewsStartWhereTheOldOneWasSeen() throws {
        let body = "if on { ZStack(alignment: .topLeading) { Rect().frame(width: 20, height: 20).offset(x: 5).matchedGeometry(\"m\").animation(\"linear\", duration: 1).id(\"new\") }.frame(width: 50, height: 50).scale(2).margin(leading: 50, top: 50) } else { Rect().frame(width: 40, height: 20).scale(0.5).matchedGeometry(\"m\") }"
        let stage = try stage(body)
        _ = stage.frame(0)
        _ = change(stage, at: 1)
        check(try look(stage).frame, -12.5, -10, 10, 5)
    }

    func testTheSelectionOfAScrolledStripGlidesFromTabToTab() throws {
        let strip = """
        ScrollView(.horizontal) { HStack(spacing: 0) { for i in range(8) key i { ZStack(alignment: .topLeading) {
            Rect().frame(width: 60, height: 30).id("tab\\(i)")
            if i == picked { Rect().fill("#ff0000").frame(width: 60, height: 4).matchedGeometry("sel").animation("linear", duration: 1).id("sel") }
        } } } }.fillWidth().height(30).id("strip")
        """
        let stage = try stage(strip, state: "state on = false\nstate picked = 1")
        _ = stage.frame(0)
        try find("strip", stage).scrollOffset.x = 50
        _ = stage.frame(1)
        stage.session.runtime.set("picked", .int(3))
        XCTAssertNotNil(stage.frame(2))
        check(try look(stage, "sel").frame, -120, 0, 60, 4)
        _ = stage.frame(2.5)
        check(try look(stage, "sel").frame, -60, 0, 60, 4)
        XCTAssertNil(stage.frame(3))
    }

    func testReducedMotionShowsTheNewPlaceAtOnce() throws {
        let stage = try stage(Self.swap)
        stage.painter.reducesMotion = true
        _ = stage.frame(0)
        _ = change(stage, at: 1)
        check(try look(stage).frame, 0, 0, 80, 60)
    }

    func testTheMoveIsDrawnFromTheOldPlaceToTheNewOne() throws {
        let stage = try stage(Self.swap)
        let old = try stage.shot(0)
        stage.session.runtime.set("on", .bool(true))
        XCTAssertEqual(try stage.shot(1), old)
        let middle = try stage.shot(1.5), end = try stage.shot(2)
        XCTAssertNotEqual(middle, old)
        XCTAssertNotEqual(middle, end)
        XCTAssertEqual(try stage.shot(3), end)
    }

    private static let square = "Rect().fill(\"#ff0000\").frame(width: 40, height: 40)"

    func testAViewInsideABlockThatFadesInMovesFromTheFirstFrame() throws {
        let square = Self.square
        let stage = try stage("""
        if on { ZStack(alignment: .topLeading) { \(square).matchedGeometry("m").animation("linear", duration: 1).id("new") }.margin(leading: 100).transition("fade/1/linear") }
        else { \(square).matchedGeometry("m") }
        """)
        _ = stage.frame(0)
        XCTAssertNotNil(change(stage, at: 1))
        check(try look(stage).frame, -100, 0, 40, 40)
        _ = stage.frame(1.5)
        check(try look(stage).frame, -50, 0, 40, 40)
    }

    func testTheOldViewIsNotDrawnTwiceInsideABlockThatFadesOut() throws {
        let square = Self.square
        let stage = try stage("""
        if on { \(square).margin(leading: 100).matchedGeometry("m").animation("linear", duration: 1) }
        else { ZStack(alignment: .topLeading) { \(square).matchedGeometry("m") }.frame(width: 60, height: 60).transition("|fade/1/linear") }
        """)
        _ = stage.frame(0)
        _ = change(stage, at: 1)
        XCTAssertEqual(try stage.shot(1.5), try self.stage("\(square).margin(leading: 50)").shot(0))
    }

    func testAViewMovesOutOfAListRowThatWasRepeatedFromTheLastFrame() throws {
        let stage = try stage("""
        List(spacing: 0) { for i in range(3) key i { ZStack(alignment: .topLeading) {
            Rect().fill("#00ff00").frame(width: 100, height: 40)
            if on ? i == 2 : i == 0 { \(Self.square).matchedGeometry("m").animation("linear", duration: 1).id("new") }
        } } }.fillWidth()
        """)
        for time in 0..<6 { _ = try stage.shot(Double(time) * 0.1) }
        _ = change(stage, at: 1)
        check(try look(stage).frame, 0, -80, 40, 40)
    }

    func testAViewThatMovesPlaysNoTransitionAndTheOldOneLeavesNoCopy() throws {
        let square = Self.square, fades = ".transition(\"fade/1/linear|fade/1/linear\")"
        let stage = try stage("""
        if on { \(square).margin(leading: 100).matchedGeometry("m").animation("linear", duration: 1)\(fades) }
        else { \(square).matchedGeometry("m")\(fades) }
        """)
        _ = stage.frame(0)
        _ = change(stage, at: 1)
        XCTAssertEqual(try stage.shot(1.5), try self.stage("\(square).margin(leading: 50)").shot(0))
        XCTAssertEqual(try stage.shot(2), try self.stage("\(square).margin(leading: 100)").shot(0))
    }

    func testTransitionsPlayWhenThereIsNothingToMoveOutOfOrNoAnimation() throws {
        let square = Self.square, fades = ".matchedGeometry(\"m\").transition(\"fade/1/linear|fade/1/linear\")", faded = "\(square).opacity(0.5)"
        let alone = try stage("if on { \(square)\(fades).animation(\"linear\", duration: 1) }")
        _ = alone.frame(0)
        _ = change(alone, at: 1)
        XCTAssertEqual(try alone.shot(1.5), try stage(faded).shot(0))
        _ = alone.frame(2)
        _ = change(alone, false, at: 3)
        XCTAssertEqual(try alone.shot(3.5), try stage(faded).shot(0))
        let crossing = try stage("if on { \(square).margin(leading: 100)\(fades) } else { \(square)\(fades) }")
        _ = crossing.frame(0)
        _ = change(crossing, at: 1)
        XCTAssertEqual(try crossing.shot(1.5), try stage("\(faded)\n\(square).margin(leading: 100).opacity(0.5)").shot(0))
    }
}
