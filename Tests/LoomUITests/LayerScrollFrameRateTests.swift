import AppKit
import LoomCoreAnimation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class LayerScrollFrameRateTests: XCTestCase {
    private var windows: [NSWindow] = []

    override class func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
    }

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(visible: Bool) throws -> (LoomView, Element) {
        let source = #"""
        ScrollView {
            VStack(spacing: 0) {
                for r in [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20] key r {
                    Rect().frame(height: 100).fillWidth()
                }
            }
        }
        """#
        let doc = try LoomCompiler.compile(source)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        let clock = LoomFrameClock(view: view)
        clock.visibilityOverride = visible
        view.frameClock = clock
        var scroll: Element?
        view.runtime.root.forEachDescendant { if $0.kind == .scroll, scroll == nil { scroll = $0 } }
        if view.runtime.root.kind == .scroll { scroll = view.runtime.root }
        return (view, try XCTUnwrap(scroll))
    }

    private func wheel(phase: Int64, y: Int32 = 0, momentum: Int64 = 0) throws -> NSEvent {
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: y, wheel2: 0, wheel3: 0))
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        return try XCTUnwrap(NSEvent(cgEvent: cg))
    }

    func testFastRangeOnlyOnHighRefreshScreensOutsideLowPower() {
        guard #available(macOS 12.0, *) else { return }
        XCTAssertEqual(LoomFrameRatePreference.fast(screenRate: 120, lowPower: false), LoomFrameRatePreference(minimum: 80, maximum: 120, preferred: 120))
        XCTAssertEqual(LoomFrameRatePreference.fast(screenRate: 144, lowPower: false), LoomFrameRatePreference(minimum: 80, maximum: 120, preferred: 120))
        XCTAssertNil(LoomFrameRatePreference.fast(screenRate: 60, lowPower: false))
        XCTAssertNil(LoomFrameRatePreference.fast(screenRate: 120, lowPower: true))
    }

    func testAGlideTakesItsRateFromTheRateItIsGiven() throws {
        guard #available(macOS 12.0, *) else { return }
        let (_, e) = try makeView(visible: true)
        let layer = try XCTUnwrap(e.renderObject as? ScrollLayer)
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let track = LoomGlideTrack(times: [0, 0.5], offsets: [0, 100], position: layer.content.position.y)
        layer.issueGlide(track, screenRate: 120)
        XCTAssertEqual(layer.content.animation(forKey: LoomLayerScrolling.glideKey)?.preferredFrameRateRange, LoomFrameRatePreference.fast(screenRate: 120, lowPower: lowPower)?.range ?? .default)
        layer.issueGlide(track, screenRate: 60)
        XCTAssertEqual(layer.content.animation(forKey: LoomLayerScrolling.glideKey)?.preferredFrameRateRange, .default)
    }

    func testScrollSubscriberRequestsFastRangeAndStopsWhenIdle() throws {
        guard #available(macOS 14.0, *) else { return }
        let (view, e) = try makeView(visible: true)
        let motion = view.layerScrollMotion
        XCTAssertTrue(motion.wheel(try wheel(phase: 1), at: .zero, scrolling: e))
        XCTAssertTrue(motion.isMoving)
        XCTAssertEqual(view.frameClock?.subscriberCount, 1)
        let screenRate = Float(view.window?.screen?.maximumFramesPerSecond ?? 60)
        let expected = LoomFrameRatePreference.fast(screenRate: screenRate, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        XCTAssertEqual(view.frameClock?.ratePreference, expected)
        XCTAssertTrue(motion.wheel(try wheel(phase: 4), at: .zero, scrolling: e))
        let deadline = Date().addingTimeInterval(1)
        while motion.isMoving, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            motion.tick(1.0 / 120)
        }
        XCTAssertFalse(motion.isMoving)
        XCTAssertEqual(view.frameClock?.subscriberCount, 0)
    }

    func testTouchDownHoldsTheFastRateUntilTheFingersLift() throws {
        guard #available(macOS 14.0, *) else { return }
        let (view, e) = try makeView(visible: true)
        let motion = view.layerScrollMotion
        let layer = try XCTUnwrap(e.renderObject as? ScrollLayer)
        let fast = LoomFrameRatePreference.fast(screenRate: Float(view.window?.screen?.maximumFramesPerSecond ?? 60), lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        XCTAssertTrue(motion.wheel(try wheel(phase: 128), at: .zero, scrolling: e))
        XCTAssertTrue(motion.isMoving, "touch-down starts the scroll frames before the fingers move")
        XCTAssertEqual(view.frameClock?.ratePreference, fast)
        let hold = layer.animation(forKey: LoomLayerScrollMotion.rateHoldKey)
        XCTAssertEqual(hold?.preferredFrameRateRange, fast?.range)
        XCTAssertEqual((hold as? CABasicAnimation)?.isAdditive, fast.map { _ in true })
        motion.tick(1.0 / 120)
        XCTAssertTrue(motion.wheel(try wheel(phase: 1, y: -10), at: .zero, scrolling: e))
        XCTAssertTrue(motion.wheel(try wheel(phase: 2, y: -10), at: .zero, scrolling: e))
        motion.tick(1.0 / 120)
        XCTAssertEqual(layer.animation(forKey: LoomLayerScrollMotion.rateHoldKey) != nil, fast != nil, "the hold lasts while the fingers move")
        XCTAssertTrue(motion.wheel(try wheel(phase: 4), at: .zero, scrolling: e))
        XCTAssertNil(layer.animation(forKey: LoomLayerScrollMotion.rateHoldKey), "a lift hands the rate to the fling or lets it fall")
        XCTAssertFalse(motion.holdsRate)
    }

    func testATouchWithoutMovementReleasesTheRateAndTheFrames() throws {
        guard #available(macOS 14.0, *) else { return }
        let (view, e) = try makeView(visible: true)
        let motion = view.layerScrollMotion
        let layer = try XCTUnwrap(e.renderObject as? ScrollLayer)
        XCTAssertTrue(motion.wheel(try wheel(phase: 128), at: .zero, scrolling: e))
        XCTAssertTrue(motion.wheel(try wheel(phase: 8), at: .zero, scrolling: e))
        XCTAssertNil(layer.animation(forKey: LoomLayerScrollMotion.rateHoldKey))
        XCTAssertTrue(motion.wheel(try wheel(phase: 128), at: .zero, scrolling: e))
        let deadline = Date().addingTimeInterval(1.5)
        while motion.isMoving, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            motion.tick(1.0 / 120)
        }
        XCTAssertFalse(motion.isMoving, "resting fingers keep the frames for the gesture hold only")
        XCTAssertNil(layer.animation(forKey: LoomLayerScrollMotion.rateHoldKey))
        XCTAssertEqual(view.frameClock?.subscriberCount, 0)
    }

    func testTheFirstMovementAfterTouchDownLandsInTheNextFrame() throws {
        guard #available(macOS 14.0, *) else { return }
        let (view, e) = try makeView(visible: true)
        let motion = view.layerScrollMotion
        var observed = 0
        view.addScrollObserver { _ in observed += 1 }
        XCTAssertTrue(motion.wheel(try wheel(phase: 128), at: .zero, scrolling: e))
        motion.tick(1.0 / 120)
        XCTAssertTrue(motion.wheel(try wheel(phase: 1, y: -10), at: .zero, scrolling: e))
        XCTAssertTrue(motion.wheel(try wheel(phase: 2, y: -10), at: .zero, scrolling: e))
        XCTAssertEqual(e.scrollOffset.y, 0, "with frames ticking, the gesture's start waits for the display frame")
        XCTAssertEqual(observed, 0)
        motion.tick(1.0 / 120)
        XCTAssertGreaterThan(e.scrollOffset.y, 0)
        XCTAssertEqual(observed, 1)
    }

    func testTouchDownKeepsTheOldPathWhenTheHoldIsOff() throws {
        guard #available(macOS 14.0, *) else { return }
        LoomLayerScrollMotion.holdsGestureRate = false
        defer { LoomLayerScrollMotion.holdsGestureRate = true }
        let (view, e) = try makeView(visible: true)
        let motion = view.layerScrollMotion
        let layer = try XCTUnwrap(e.renderObject as? ScrollLayer)
        XCTAssertTrue(motion.wheel(try wheel(phase: 128), at: .zero, scrolling: e))
        XCTAssertFalse(motion.isMoving)
        XCTAssertNil(layer.animation(forKey: LoomLayerScrollMotion.rateHoldKey))
    }

    func testSteadyWheelDeltasApplyOncePerFrame() throws {
        guard #available(macOS 14.0, *) else { return }
        let (view, e) = try makeView(visible: true)
        let motion = view.layerScrollMotion
        XCTAssertTrue(motion.wheel(try wheel(phase: 1), at: .zero, scrolling: e))
        var observed = 0
        view.addScrollObserver { _ in observed += 1 }
        for _ in 0..<4 { XCTAssertTrue(motion.wheel(try wheel(phase: 2, y: -10), at: .zero, scrolling: e)) }
        XCTAssertEqual(e.scrollOffset.y, 0)
        motion.tick(1.0 / 120)
        XCTAssertEqual(e.scrollOffset.y, 40)
        XCTAssertEqual(observed, 1)
        XCTAssertTrue(motion.wheel(try wheel(phase: 2, y: -5), at: .zero, scrolling: e))
        XCTAssertTrue(motion.wheel(try wheel(phase: 4), at: .zero, scrolling: e))
        XCTAssertEqual(e.scrollOffset.y, 45)
    }

    func testQueuedDeltasAfterASlowGestureStartWaitForTheDisplayFrame() throws {
        guard #available(macOS 14.0, *) else { return }
        let (view, e) = try makeView(visible: true)
        let motion = view.layerScrollMotion
        var offsets: [CGFloat] = []
        view.addScrollObserver { offsets.append($0.scrollOffset.y) }
        view.addLiveScrollObserver { _, started in
            if started { Thread.sleep(forTimeInterval: 0.015) }
        }
        let start = try wheel(phase: 1, y: -10)
        let first = try wheel(phase: 2, y: -10)
        let second = try wheel(phase: 2, y: -10)
        XCTAssertTrue(motion.wheel(start, at: .zero, scrolling: e))
        XCTAssertTrue(motion.wheel(first, at: .zero, scrolling: e))
        XCTAssertTrue(motion.wheel(second, at: .zero, scrolling: e))
        XCTAssertEqual(offsets, [10])
        XCTAssertEqual(e.scrollOffset.y, 10)
        motion.tick(1.0 / 120)
        XCTAssertEqual(offsets, [10, 30])
        XCTAssertEqual(e.scrollOffset.y, 30)
    }

    func testAGestureStepDoesNotWaitForTheFirstTickOfANewFrameSubscription() throws {
        guard #available(macOS 14.0, *) else { return }
        let (view, e) = try makeView(visible: true)
        let motion = view.layerScrollMotion
        XCTAssertTrue(motion.wheel(try wheel(phase: 1), at: .zero, scrolling: e))
        Thread.sleep(forTimeInterval: 0.012)
        XCTAssertTrue(motion.wheel(try wheel(phase: 2, y: -10), at: .zero, scrolling: e))
        XCTAssertEqual(e.scrollOffset.y, 10, "a step a frame after the gesture began is applied before the first tick arrives")
        XCTAssertTrue(motion.wheel(try wheel(phase: 2, y: -10), at: .zero, scrolling: e))
        XCTAssertEqual(e.scrollOffset.y, 10, "steps within the same frame still coalesce")
        motion.tick(1.0 / 120)
        XCTAssertEqual(e.scrollOffset.y, 20)
        Thread.sleep(forTimeInterval: 0.012)
        XCTAssertTrue(motion.wheel(try wheel(phase: 2, y: -10), at: .zero, scrolling: e))
        XCTAssertEqual(e.scrollOffset.y, 20, "once frames tick, steps wait for the next frame")
    }

    func testWheelCanReverseAwayFromAnEdgeInTheSameFrame() throws {
        guard #available(macOS 14.0, *) else { return }
        let (view, e) = try makeView(visible: true)
        let motion = view.layerScrollMotion
        var observed = 0
        view.addScrollObserver { _ in observed += 1 }

        XCTAssertTrue(motion.wheel(try wheel(phase: 0, y: 60), at: .zero, scrolling: e))
        XCTAssertTrue(motion.wheel(try wheel(phase: 0, y: -40), at: .zero, scrolling: e))
        XCTAssertEqual(e.scrollOffset.y, 0)
        motion.tick(1.0 / 120)
        XCTAssertEqual(e.scrollOffset.y, 40)
        XCTAssertEqual(observed, 1)

        let maximum = e.maxScrollOffset
        view.scroll(e, toOffset: maximum, animated: false)
        observed = 0
        XCTAssertTrue(motion.wheel(try wheel(phase: 0, y: -60), at: .zero, scrolling: e))
        XCTAssertTrue(motion.wheel(try wheel(phase: 0, y: 40), at: .zero, scrolling: e))
        XCTAssertEqual(e.scrollOffset.y, maximum)
        motion.tick(1.0 / 120)
        XCTAssertEqual(e.scrollOffset.y, maximum - 40)
        XCTAssertEqual(observed, 1)
    }

    func testWheelAppliesImmediatelyWhenFramesCannotRun() throws {
        let (view, e) = try makeView(visible: false)
        let motion = view.layerScrollMotion
        XCTAssertTrue(motion.wheel(try wheel(phase: 1), at: .zero, scrolling: e))
        XCTAssertTrue(motion.wheel(try wheel(phase: 2, y: -10), at: .zero, scrolling: e))
        XCTAssertEqual(e.scrollOffset.y, 10)
        XCTAssertFalse(motion.isMoving)
    }

    func testOverscrollSpringRunsOnScrollLink() throws {
        guard #available(macOS 14.0, *) else { return }
        let (view, e) = try makeView(visible: true)
        let motion = view.layerScrollMotion
        var clock = 1000.0
        motion.glide.now = { clock }
        XCTAssertTrue(motion.wheel(try wheel(phase: 1), at: .zero, scrolling: e))
        XCTAssertTrue(motion.wheel(try wheel(phase: 2, y: 60), at: .zero, scrolling: e))
        motion.tick(1.0 / 120)
        XCTAssertLessThan(e.overscrollY, 0)
        XCTAssertTrue(motion.wheel(try wheel(phase: 4), at: .zero, scrolling: e))
        for _ in 0..<240 where e.overscrollY != 0 {
            clock += 1.0 / 120
            motion.tick(1.0 / 120)
        }
        XCTAssertEqual(e.overscrollY, 0)
    }

    private func pinnedScroll(_ count: Int) -> (ScrollLayer, [CALayer]) {
        let layer = ScrollLayer()
        layer.frame = CGRect(x: 0, y: 0, width: 200, height: 400)
        let pins = (0..<count).map { _ -> CALayer in
            let pin = CALayer()
            pin.zPosition = 1
            layer.content.addSublayer(pin)
            return pin
        }
        return (layer, pins)
    }

    func testPinnedLayersComeToRestWhenAGlideIsDropped() {
        for held in [false, true] {
            let (layer, pins) = pinnedScroll(2)
            layer.issueGlide(LoomGlideTrack(times: [0, 0.5], offsets: [0, 100], position: layer.content.position.y), screenRate: 60)
            if held { layer.holdGlidePins(model: 40) }
            for pin in pins { XCTAssertEqual(pin.animationKeys()?.count, held ? 2 : 1) }
            layer.dropResiduals()
            for pin in pins { XCTAssertEqual(pin.animationKeys() ?? [], []) }
        }
    }

    func testAPinnedLayerComesToRestAfterAnotherListLetGoOfItsHeader() {
        let (layer, pins) = pinnedScroll(2)
        layer.issueGlide(LoomGlideTrack(times: [0, 0.5], offsets: [0, 100], position: layer.content.position.y), screenRate: 60)
        layer.syncPinned([], unpinned: [pins[0]])
        XCTAssertEqual(pins[0].animationKeys() ?? [], [])
        XCTAssertEqual(pins[1].animationKeys()?.count, 1)
        layer.dropResiduals()
        XCTAssertEqual(pins[1].animationKeys() ?? [], [])
    }
}
