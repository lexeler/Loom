import LoomCore
import LoomGeometry
import XCTest

final class WindowPopsTests: XCTestCase {
    private final class Window {}

    private final class Host: WindowPopHost {
        var log: [String] = []
        var ends: [() -> Void] = []
        func makeKeyAndOrderFront(_ sender: Any?) { log.append("key") }
        func orderFrontRegardless() { log.append("front") }
        func orderOut(_ sender: Any?) { log.append("out") }
        func startPop(_ content: String?) { log.append("start \(content ?? "nothing")") }
        func whenOpen(_ play: @escaping () -> Void) { log.append("open"); play() }
        func scalePop(_ content: String, hiding: Bool, _ curve: LoomCurve) { log.append("\(content) \(hiding ? "away" : "back") \(curve.kind == .timing("easeInOut")) \(curve.duration) \(curve.delay)") }
        func fadePop(to opacity: CGFloat, _ timing: LoomTiming, duration: Double, completion: @escaping () -> Void) {
            log.append("fade \(opacity) \(timing == .named("default")) \(duration)")
            ends.append(completion)
        }
        func endPop(_ content: String?) { log.append("end \(content ?? "nothing")") }
    }

    func testAWindowIsHiddenBeforeItComesToTheFrontAndGoneBeforeItIsWholeAgain() {
        let window = Host(), motion = WindowPopMotion<Host>()
        var closed = 0
        motion.show(window, content: "content", fade: LoomWindowPopTiming.fade, scale: LoomWindowPopTiming.scale)
        XCTAssertEqual(window.log, ["start content", "key", "front", "open", "content back true 0.3 0.0", "fade 1.0 true 0.2"])
        window.ends[0]()
        window.log = []
        motion.hide(window, content: "content", duration: LoomWindowPopTiming.hide) { closed += 1 }
        XCTAssertEqual(window.log, ["content away true 0.3 0.0", "fade 0.0 true 0.3"])
        window.ends[1]()
        XCTAssertEqual(Array(window.log.dropFirst(2)), ["out", "end content"])
        XCTAssertEqual(closed, 1)
        window.log = []
        motion.show(window, content: nil, fade: 1, scale: 2)
        XCTAssertEqual(window.log, ["start nothing", "key", "front", "open", "fade 1.0 true 1.0"])
    }

    func testAClosingThatWasReplacedReportsButLeavesTheWindow() {
        let window = Host(), motion = WindowPopMotion<Host>()
        var closed: [Int] = []
        motion.hide(window, content: nil, duration: 1) { closed.append(1) }
        motion.hide(window, content: nil, duration: 1) { closed.append(2) }
        window.ends[0]()
        motion.show(window, content: nil, fade: 1, scale: 1)
        window.ends[1]()
        XCTAssertEqual(closed, [1, 2])
        XCTAssertFalse(window.log.contains("out") || window.log.contains("end nothing"))
        motion.hide(window, content: nil, duration: 1, completion: nil)
        window.ends[3]()
        XCTAssertEqual(Array(window.log.suffix(2)), ["out", "end nothing"])
    }

    func testOnlyTheLastHideOfAWindowClosesIt() {
        let window = Window(), other = Window()
        var pops = WindowPops<Window>()
        let first = pops.hide(window), second = pops.hide(window), third = pops.hide(other)
        XCTAssertFalse(pops.finish(first, of: window))
        XCTAssertFalse(pops.finish(third, of: window))
        XCTAssertTrue(pops.finish(second, of: window))
        XCTAssertFalse(pops.finish(second, of: window))
        XCTAssertTrue(pops.finish(third, of: other))
        XCTAssertEqual(pops.count, 0)
    }

    func testShowingAWindowAgainKeepsItOpen() {
        let window = Window(), other = Window()
        var pops = WindowPops<Window>()
        let hide = pops.hide(window), kept = pops.hide(other)
        pops.show(window)
        XCTAssertFalse(pops.finish(hide, of: window))
        XCTAssertTrue(pops.finish(kept, of: other))
        let again = pops.hide(window)
        XCTAssertNotEqual(again, hide)
        XCTAssertTrue(pops.finish(again, of: window))
    }

    func testAWindowThatIsGoneIsForgotten() {
        let window = Window()
        var pops = WindowPops<Window>()
        do {
            let gone = Window()
            _ = pops.hide(gone)
            XCTAssertEqual(pops.count, 1)
        }
        _ = pops.hide(window)
        XCTAssertEqual(pops.count, 1)
    }

    func testAWindowGrowsAwayAndComesBackToItsSize() throws {
        let size = CGSize(width: 101, height: 60), pivot = PixelPivot(size: size, scale: 1)
        let show = try XCTUnwrap(WindowPopScale(hiding: false, reducesMotion: false, size: size, scale: 1))
        let hide = try XCTUnwrap(WindowPopScale(hiding: true, reducesMotion: false, size: size, scale: 1))
        XCTAssertEqual(show.from, pivot.scaled(1.04))
        XCTAssertEqual(show.to, pivot.scaled(1))
        XCTAssertFalse(show.holds)
        XCTAssertEqual(hide.from, show.to)
        XCTAssertEqual(hide.to, show.from)
        XCTAssertTrue(hide.holds)
        XCTAssertEqual(WindowPopScale(hiding: true, reducesMotion: false, size: size, scale: nil), WindowPopScale(hiding: true, reducesMotion: false, size: size, scale: 2))
        XCTAssertNil(WindowPopScale(hiding: true, reducesMotion: true, size: size, scale: 1))
    }

    func testAScaleAboutTheMiddleOfALayerKeepsTheSamePixel() throws {
        let size = CGSize(width: 101, height: 60), anchor = CGPoint(x: 0.5, y: 0.5)
        let corner = try XCTUnwrap(WindowPopScale(hiding: false, reducesMotion: false, size: size, scale: 1)), middle = try XCTUnwrap(WindowPopScale(hiding: false, reducesMotion: false, size: size, anchor: anchor, scale: 1))
        XCTAssertEqual(corner.from.m41, -0.04 * 50, accuracy: 1e-9)
        XCTAssertEqual(corner.from.m42, -0.04 * 30, accuracy: 1e-9)
        XCTAssertEqual(middle.from.m41, 0.04 * 0.5, accuracy: 1e-9)
        XCTAssertEqual(middle.from.m42, 0, accuracy: 1e-9)
        XCTAssertEqual(middle.from.m11, 1.04, accuracy: 1e-9)
        XCTAssertEqual(middle.to, .identity)
    }
}
