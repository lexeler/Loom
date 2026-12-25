#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomCoreAnimation
import LoomGeometry
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class WindowPopTests: XCTestCase {
    private final class Presenter: LoomWindowPresenter {
        var log: [String] = []
        func present(_ window: LoomPresentedWindow) { log.append("present") }
        func withdraw(_ window: LoomPresentedWindow) { log.append("withdraw") }
        func place(_ window: LoomPresentedWindow, _ frame: CGRect) {}
        func setFullScreen(_ window: LoomPresentedWindow, _ full: Bool) {}
        func setTitle(_ window: LoomPresentedWindow, _ title: String) {}
    }

    private final class System: LoomWindowSystem {
        var isOpen = false
        func isOpen(_: LoomViewWindow) -> Bool { isOpen }
        func isOccluded(_: LoomViewWindow) -> Bool? { nil }
        func visibleScreenFrame(of _: LoomViewWindow) -> CGRect? { nil }
        func setCaptureExclusion(_: CGRect?, of _: LoomViewWindow) -> Bool { false }
        func isFullScreen(_: LoomViewWindow) -> Bool? { nil }
        func titleChanged(of _: LoomViewWindow) {}
        func hasSheetOrMenu(_: LoomViewWindow) -> Bool { false }
    }

    private let presenter = Presenter()
    private let window = LoomPresentedWindow(size: CGSize(width: 201, height: 100))
    private let content = LoomHostView(frame: .zero)
    private let later = LoomHostMotion.later, reducesMotion = LoomWindowPop.reducesMotion
    private var clock = 0.0
    private var alarms: [(at: Double, ring: () -> Void)] = []
    private var ends = 0

    override func setUp() {
        super.setUp()
        clock = max(LoomHostClock.now, LoomHostMotion.latest)
        LoomHostMotion.now = { [unowned self] in clock }
        LoomHostMotion.later = { [unowned self] delay, ring in alarms.append((clock + delay, ring)) }
        LoomPresentedWindow.presenter = presenter
        LoomWindowPop.reducesMotion = { false }
        window.isVisible = false
        window.fill(with: content)
    }

    override func tearDown() {
        clock += 100
        LoomHostMotion.advance(to: clock)
        turn()
        (LoomHostMotion.now, LoomHostMotion.later) = ({ LoomHostClock.now }, later)
        LoomPresentedWindow.presenter = nil
        LoomWindowPop.reducesMotion = reducesMotion
        super.tearDown()
    }

    private func frame(after seconds: Double) {
        clock += seconds
        LoomHostMotion.advance(to: clock)
    }

    private func turn() {
        while let next = alarms.indices.filter({ alarms[$0].at <= clock }).min(by: { alarms[$0].at < alarms[$1].at }) { alarms.remove(at: next).ring() }
    }

    private func assertShown(opacity: Double, scale: CGFloat, line: UInt = #line) {
        XCTAssertEqual(window.root.shownOpacity, opacity, accuracy: 1e-4, line: line)
        XCTAssertEqual(content.shownScale.width, scale, accuracy: 1e-5, line: line)
        XCTAssertEqual(content.shownScale.height, scale, accuracy: 1e-5, line: line)
        XCTAssertEqual(content.shownFrame.minX, 100 - 100 * scale, accuracy: 1e-3, line: line)
        XCTAssertEqual(content.shownFrame.minY, 50 - 50 * scale, accuracy: 1e-3, line: line)
    }

    private func assertAtRest(line: UInt = #line) {
        assertShown(opacity: 1, scale: 1, line: line)
        XCTAssertNil(window.root.layer?.animationKeys(), line: line)
        XCTAssertNil(content.layer?.animationKeys(), line: line)
        XCTAssertFalse(LoomHostMotion.isRunning, line: line)
    }

    private func open() {
        LoomWindowPop.show(window, content: content)
        frame(after: 1)
        turn()
        presenter.log = []
    }

    private func hide() { LoomWindowPop.hide(window, content: content) { [unowned self] in ends += 1 } }

    func testAWindowSettlesIntoPlaceWhileItFadesIn() {
        LoomWindowPop.show(window, content: content)
        XCTAssertEqual(presenter.log, ["present", "present"])
        XCTAssertTrue(window.isVisible && window.isKeyWindow)
        assertShown(opacity: 0, scale: 1.04)
        for (seconds, opacity, scale) in [(0.1, 0.8024, 1 + 0.04 * 0.76823), (0.05, 0.96046, 1.02), (0.05, 1, 1 + 0.04 * 0.23177)] as [(Double, Double, CGFloat)] {
            frame(after: seconds)
            assertShown(opacity: opacity, scale: scale)
        }
        frame(after: 0.101)
        assertAtRest()
        XCTAssertEqual(content.shownFrame, content.frame)
        turn()
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(presenter.log, ["present", "present"])
    }

    func testAWindowLiftsAwayWhileItFadesOutAndIsThenGone() {
        open()
        hide()
        assertShown(opacity: 1, scale: 1)
        frame(after: 0.15)
        assertShown(opacity: 1 - 0.8024, scale: 1.02)
        frame(after: 0.14)
        turn()
        XCTAssertTrue(window.isVisible)
        frame(after: 0.011)
        assertShown(opacity: 0, scale: 1.04)
        XCTAssertTrue(window.isVisible, "the frame that shows the end is still a frame of the window")
        XCTAssertEqual(ends, 0)
        turn()
        XCTAssertEqual(presenter.log, ["withdraw"])
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(ends, 1)
        assertAtRest()
    }

    func testAWindowLeavesOnTimeWithoutFrames() {
        open()
        hide()
        clock += 0.29
        turn()
        XCTAssertTrue(window.isVisible)
        clock += 0.011
        turn()
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(ends, 1)
        assertAtRest()
    }

    func testAWindowThatIsOpenedAgainWhileItLeavesComesBackFromWhereItIs() {
        open()
        hide()
        frame(after: 0.15)
        LoomWindowPop.show(window, content: content)
        assertShown(opacity: 1 - 0.8024, scale: 1.02)
        frame(after: 0.1)
        assertShown(opacity: 1 - 0.8024 + 0.8024 * 0.8024, scale: 1 + 0.02 * 0.76823)
        frame(after: 0.201)
        turn()
        XCTAssertEqual(ends, 1)
        XCTAssertTrue(window.isVisible)
        XCTAssertFalse(presenter.log.contains("withdraw"))
        assertAtRest()
    }

    func testAWindowThatIsOpenedAgainWhileItSettlesDoesNotFlash() {
        LoomWindowPop.show(window, content: content)
        frame(after: 0.25)
        let scale = content.shownScale.width
        XCTAssertEqual(window.root.shownOpacity, 1)
        XCTAssertGreaterThan(scale, 1)
        LoomWindowPop.show(window, content: content)
        assertShown(opacity: 1, scale: scale)
        frame(after: 0.15)
        assertShown(opacity: 1, scale: 1 + (scale - 1) / 2)
        frame(after: 0.151)
        assertAtRest()
    }

    func testAWindowThatIsClosedWhileItOpensLeavesFromWhereItIs() {
        LoomWindowPop.show(window, content: content)
        frame(after: 0.15)
        hide()
        assertShown(opacity: 0.96046, scale: 1.02)
        frame(after: 0.15)
        assertShown(opacity: 0.96046 * (1 - 0.8024), scale: 1.03)
        frame(after: 0.151)
        turn()
        XCTAssertFalse(window.isVisible)
        assertAtRest()
    }

    func testOnlyTheLastOfTwoClosingsTakesTheWindowAway() {
        open()
        hide()
        frame(after: 0.15)
        hide()
        turn()
        XCTAssertEqual(ends, 1)
        XCTAssertTrue(window.isVisible)
        assertShown(opacity: 1 - 0.8024, scale: 1.02)
        frame(after: 0.301)
        turn()
        XCTAssertEqual(ends, 2)
        XCTAssertEqual(presenter.log, ["withdraw"])
        assertAtRest()
    }

    func testAWindowThatWasClosedOpensFromTheStart() {
        open()
        hide()
        frame(after: 0.31)
        turn()
        LoomWindowPop.show(window, content: content)
        assertShown(opacity: 0, scale: 1.04)
    }

    func testAWindowStartsToSettleWithItsFirstFrame() {
        let system = System()
        window.system = system
        LoomWindowPop.show(window, content: content)
        XCTAssertEqual(window.root.shownOpacity, 0)
        XCTAssertFalse(LoomHostMotion.isRunning, "a window that isn't open yet asks for no frames")
        frame(after: 0.5)
        turn()
        XCTAssertEqual(window.root.shownOpacity, 0)
        system.isOpen = true
        frame(after: 0.1)
        assertShown(opacity: 0, scale: 1.04)
        XCTAssertTrue(LoomHostMotion.isRunning)
        frame(after: 0.1)
        assertShown(opacity: 0.8024, scale: 1 + 0.04 * 0.76823)
        frame(after: 0.201)
        assertAtRest()
    }

    func testAWindowThatIsClosedBeforeItsFirstFrameIsNeverSeen() {
        let system = System()
        window.system = system
        LoomWindowPop.show(window, content: content)
        frame(after: 0.1)
        hide()
        system.isOpen = true
        for _ in 0 ..< 2 {
            frame(after: 0.1)
            XCTAssertEqual(window.root.shownOpacity, 0)
        }
        frame(after: 0.101)
        XCTAssertEqual(window.root.shownOpacity, 0)
        turn()
        XCTAssertEqual(ends, 1)
        XCTAssertFalse(window.isVisible)
        assertAtRest()
    }

    func testClosingBeforeTheFirstFrameCancelsTheWait() {
        let system = System()
        window.system = system
        LoomWindowPop.show(window, content: content)
        window.close()
        assertAtRest()
        window.orderFront(nil)
        system.isOpen = true
        frame(after: 1)
        assertAtRest()
    }

    func testOrderingOutDuringOpeningStopsBothAnimations() {
        LoomWindowPop.show(window, content: content)
        frame(after: 0.1)
        window.orderOut(nil)
        assertAtRest()
    }

    func testOrderingOutDuringClosingDoesNotWithdrawTheNextPresentation() {
        open()
        hide()
        frame(after: 0.1)
        window.orderOut(nil)
        window.orderFront(nil)
        frame(after: 0.4)
        turn()
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(ends, 1)
        assertAtRest()
    }

    func testReopeningWithReducedMotionReleasesTheClosingScale() {
        open()
        hide()
        frame(after: 0.1)
        LoomWindowPop.reducesMotion = { true }
        LoomWindowPop.show(window, content: content)
        XCTAssertEqual(content.shownScale.width, 1)
        frame(after: 0.4)
        turn()
        assertAtRest()
    }

    func testReopeningWithoutContentReleasesTheOldScale() {
        open()
        hide()
        frame(after: 0.1)
        LoomWindowPop.show(window, content: nil)
        frame(after: 0.4)
        turn()
        assertAtRest()
    }

    func testReducedMotionOnlyFades() {
        LoomWindowPop.reducesMotion = { true }
        LoomWindowPop.show(window, content: content)
        assertShown(opacity: 0, scale: 1)
        frame(after: 0.1)
        assertShown(opacity: 0.8024, scale: 1)
        frame(after: 0.101)
        assertAtRest()
        hide()
        frame(after: 0.15)
        assertShown(opacity: 1 - 0.8024, scale: 1)
        frame(after: 0.151)
        turn()
        XCTAssertFalse(window.isVisible)
        assertAtRest()
    }

    func testAWindowFollowsTheReducedMotionOfTheSystem() {
        let input = LoomPortableInput.shared, own = input.reducesMotion
        defer { input.reducesMotion = own }
        for reduces in [true, false] {
            input.reducesMotion = reduces
            XCTAssertEqual(reducesMotion(), reduces)
        }
    }

    func testTheWholeRootPopsOrOnlyFades() {
        LoomWindowPop.show(window, content: window.contentView)
        XCTAssertEqual(window.root.shownScale.width, 1.04, accuracy: 1e-9)
        XCTAssertEqual(window.root.shownOpacity, 0)
        frame(after: 0.301)
        assertAtRest()
        XCTAssertEqual(window.root.shownFrame, window.root.frame)
        LoomWindowPop.hide(window, content: nil, duration: 0.1)
        frame(after: 0.05)
        assertShown(opacity: 1 - 0.8024, scale: 1)
        frame(after: 0.051)
        turn()
        XCTAssertFalse(window.isVisible)
        assertAtRest()
    }

    func testTheContentKeepsItsOwnOpacityAndPlace() {
        (content.alphaValue, content.cornerRadius) = (0.5, 20)
        LoomWindowPop.show(window, content: content)
        frame(after: 0.1)
        XCTAssertEqual(content.shownOpacity, 0.5)
        hide()
        frame(after: 0.301)
        turn()
        XCTAssertEqual([content.alphaValue, content.cornerRadius, window.root.alphaValue], [0.5, 20, 1])
        XCTAssertEqual(content.frame, window.root.bounds)
    }
}
#endif
