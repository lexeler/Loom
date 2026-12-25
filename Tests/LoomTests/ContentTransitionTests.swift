import LoomCompiler
import LoomCore
import LoomCoreAnimation
import XCTest

final class ContentTransitionTests: XCTestCase {
    private func text(_ name: String, _ old: String = "3", _ new: String = "12", reduced: Bool = false) -> LoomContentTransition? {
        LoomContentTransition.text(name, from: old, to: new, reducesMotion: reduced)
    }

    func testTextKindsUseTheRendererDirectionsAndDurations() throws {
        for name in ["fade", "textMorph", "fadeWithDefaultTiming", "numeric", "push", "pushDown", "pushUp"] {
            let swap = try XCTUnwrap(text(name))
            XCTAssertEqual(swap.move, name == "pushUp" ? .push(from: .top) : name.hasPrefix("push") ? .push(from: .bottom) : .fade, name)
            XCTAssertEqual(swap.duration, 0.22, name)
            XCTAssertTrue(swap.easesOut, name)
        }
        XCTAssertEqual(text("stream")?.move, .fade)
        XCTAssertEqual(text("stream")?.duration, 0.14)
        XCTAssertEqual(text("pushNumeric")?.move, .push(from: .bottom))
        XCTAssertEqual(text("pushNumeric")?.duration, 0.2)
        XCTAssertEqual(text("pushNumeric", "1,000", "999")?.move, .push(from: .top))
        XCTAssertEqual(text("pushNumeric", "-3", "\u{2212}4")?.move, .push(from: .top))
        XCTAssertNil(text("pushNumeric", "one", "two"))
        XCTAssertNil(text("pushNumeric", "05", "5"))
        XCTAssertNil(text(""))
        XCTAssertNil(text("push", "same", "same"))
    }

    func testPushNumericReadsTheSignBehindADirectionMark() {
        for mark in ["\u{200E}", "\u{200F}", "\u{061C}"] {
            XCTAssertEqual(text("pushNumeric", "\(mark)-6", "\(mark)-5")?.move, .push(from: .bottom), mark)
            XCTAssertEqual(text("pushNumeric", "\(mark)-5", "\(mark)-6")?.move, .push(from: .top), mark)
            XCTAssertEqual(text("pushNumeric", "\(mark)\u{2212}\u{6F5}", "\u{6F1}")?.move, .push(from: .bottom), mark)
            XCTAssertEqual(text("pushNumeric", "\(mark)-3", "3")?.move, .push(from: .bottom), mark)
            XCTAssertEqual(text("pushNumeric", "3", "\(mark)-3")?.move, .push(from: .top), mark)
            XCTAssertEqual(text("pushNumeric", "\(mark)5", "\(mark)6")?.move, .push(from: .bottom), mark)
        }
    }

    func testReducedMotionLeavesTheChoiceToTheDocument() {
        for name in ["push", "pushDown", "pushUp", "fade", "textMorph"] { XCTAssertEqual(text(name, reduced: true), text(name), name) }
        XCTAssertNil(text("pushNumeric", reduced: true))
        XCTAssertNil(text("stream", reduced: true))
    }

    func testImagesFadeByTheirSource() throws {
        func image(_ old: LoomContentTransition.Picture, _ new: LoomContentTransition.Picture, hosted: Bool = false, seconds: Double = 0.3) -> LoomContentTransition? {
            LoomContentTransition.image(seconds, from: old, to: new, hosted: hosted)
        }
        XCTAssertEqual(image(.plain, .plain)?.duration, 0.3)
        XCTAssertEqual(image(.plain, .plain)?.easesOut, false)
        XCTAssertEqual(image(.none, .plain)?.easesOut, true)
        XCTAssertNotNil(image(.plain, .none))
        XCTAssertNil(image(.hosted, .hosted))
        XCTAssertNotNil(image(.hosted, .hosted, hosted: true))
        XCTAssertNil(image(.none, .hosted, hosted: true))
        XCTAssertNil(image(.plain, .plain, seconds: 0))
    }

    func testASwapRunsAlongItsCurve() throws {
        let push = LoomContentSwap(from: "a", try XCTUnwrap(text("push")), at: 5), picture = LoomContentSwap(from: "a", try XCTUnwrap(LoomContentTransition.image(0.4, from: .plain, to: .plain, hosted: false)), at: 5)
        XCTAssertEqual([push.progress(at: 5), push.progress(at: 5.22), picture.progress(at: 5), picture.progress(at: 5.4)], [0, 1, 0, 1])
        XCTAssertEqual(push.progress(at: 5.11), LoomAnimationTiming(kind: .timing("easeOut"), duration: 0.22, delay: 0).progress(at: 0.11), accuracy: 1e-9)
        XCTAssertEqual(picture.progress(at: 5.1), 0.25, accuracy: 1e-9)
        XCTAssertTrue(push.isRunning(at: 5.21))
        XCTAssertFalse(push.isRunning(at: 5.23))
    }

    func testLeavingTextStaysInPlaceUnlessItsRowMoved() {
        let old = CGRect(x: 40, y: 10, width: 20, height: 16)
        XCTAssertEqual(LoomContentTransition.origin(leaving: old, for: CGRect(x: 30, y: 10, width: 40, height: 16)), old.origin)
        XCTAssertEqual(LoomContentTransition.origin(leaving: old, for: CGRect(x: 40, y: 70, width: 20, height: 16)), CGPoint(x: 40, y: 70))
    }

    func testOnlyNodesThatDeclareATransitionAreFollowed() throws {
        XCTAssertEqual(try LoomCompiler.compile("VStack { Text(\"a\") Image(\"b\") }").contentTransitionNodes, [])
        let document = try LoomCompiler.compile("""
        state on = false
        VStack { Text("a") Text("b").contentTransition(on ? "fade" : "") Text("c").counter() Image("d").crossfade(on ? 0.2 : 0) }
        """)
        let found = document.contentTransitionNodes
        XCTAssertEqual(found.count, document.nodes.count)
        XCTAssertEqual(found.filter { $0 }.count, 3)
        XCTAssertEqual(zip(document.nodes, found).filter { $0.1 }.map { $0.0.kind }, [.text, .text, .image])
    }
}
