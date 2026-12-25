#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomCoreAnimation
import LoomGeometry
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class PortableLayerAnimationsTests: XCTestCase {
    private static var clock = 0.0
    private static var step = 0.0
    private let window = LoomViewWindow(size: CGSize(width: 200, height: 200))
    private let host = LoomLayerView(SimpleLayer(frame: CGRect(x: 0, y: 0, width: 200, height: 200)))
    private let layer = SimpleLayer(frame: CGRect(x: 20, y: 20, width: 40, height: 40))
    private let spring = LoomCurve.spring(response: 0.4, bounce: 0.2)
    private var ends: [String] = []
    private var asked = 0
    private let later = LoomHostMotion.later
    private var alarms: [(at: Double, ring: () -> Void)] = []

    override func setUp() {
        super.setUp()
        Self.clock = max(LoomHostClock.now, LoomHostMotion.latest)
        Self.step = 0
        LoomHostMotion.now = {
            Self.clock += Self.step
            return Self.clock
        }
        window.root.addSubview(host)
        layer.backgroundColor = .black
        host.hosted.addSublayer(layer)
        LoomHostMotion.onNeedsFrame = { [unowned self] in asked += 1 }
        LoomHostMotion.later = { [unowned self] delay, ring in alarms.append((Self.clock + delay, ring)) }
    }

    override func tearDown() {
        Self.step = 0
        LoomHostMotion.onNeedsFrame = nil
        wait(20)
        LoomHostMotion.now = { LoomHostClock.now }
        LoomHostMotion.later = later
        alarms = []
        super.tearDown()
    }

    private func wait(_ seconds: Double) {
        Self.clock += seconds
        LoomHostMotion.advance(to: Self.clock)
    }

    private func sleep(_ seconds: Double) {
        let end = Self.clock + seconds
        while let next = alarms.indices.filter({ alarms[$0].at <= end }).min(by: { alarms[$0].at < alarms[$1].at }) {
            let alarm = alarms.remove(at: next)
            Self.clock = max(Self.clock, alarm.at)
            alarm.ring()
        }
        Self.clock = end
    }

    private func end(_ name: String) -> (Bool) -> Void { { [unowned self] in ends.append("\(name) \($0)") } }

    private func frames(_ count: Int) -> [CGFloat] {
        (0 ..< count).map { _ in
            wait(1.0 / 60)
            return layer.shownFrame.midX
        }
    }

    func testAnInterruptedSpringGoesOnFromTheScreen() throws {
        layer.apply(spring, keyPath: "position", from: CGPoint(x: 40, y: 40), to: CGPoint(x: 140, y: 40), removeOnCompletion: false, completion: end("there"))
        let there = frames(8), shown = try XCTUnwrap(layer.presentation()).position
        XCTAssertEqual(shown.x, try XCTUnwrap(there.last), accuracy: 1e-9)
        XCTAssertTrue((60 ... 135).contains(shown.x))
        layer.apply(spring, keyPath: "position", from: shown, to: CGPoint(x: 40, y: 40), completion: end("back"))
        XCTAssertEqual(layer.shownFrame.midX, shown.x, accuracy: 1e-9)
        let back = frames(60), steps = zip([shown.x] + back, back).map { abs($1 - $0) }
        XCTAssertLessThan(steps.max() ?? 100, 14, "no jump")
        XCTAssertEqual(ends, ["there false", "back true"])
        XCTAssertEqual(layer.shownFrame, layer.frame)
    }

    func testASpringLeftWithoutAStartGoesOnFromTheScreen() {
        let play: (CGFloat) -> Void = { [layer, spring] in layer.apply(spring, keyPath: "transform.scale", to: $0, key: "grow", removeOnCompletion: false) }
        play(2)
        wait(0.1)
        let shown = layer.shownScale.width
        XCTAssertTrue((1.1 ... 1.9).contains(shown))
        layer.apply(spring, keyPath: "transform.scale", to: 1, key: "shrink")
        XCTAssertEqual(layer.shownScale.width, shown, accuracy: 1e-9)
        wait(1.0 / 240)
        XCTAssertEqual(layer.shownScale.width, shown, accuracy: 0.05)
    }

    func testAnInterruptedAdditiveSpringGoesOnFromTheScreen() {
        layer.apply(spring, keyPath: "position", from: CGPoint(x: -20, y: 0), to: CGPoint.zero, key: "first", additive: true, completion: end("first"))
        wait(0.05)
        let shown = layer.shownFrame.midX
        layer.position.x = 100
        layer.removeAnimation(forKey: "first")
        layer.apply(spring, keyPath: "position", from: CGPoint(x: shown - 100, y: 0), to: CGPoint.zero, key: "second", additive: true, completion: end("second"))
        XCTAssertEqual(layer.shownFrame.midX, shown, accuracy: 1e-9)
        let path = [shown] + frames(90)
        XCTAssertLessThan(zip(path, path.dropFirst()).map { abs($1 - $0) }.max() ?? 100, 12)
        XCTAssertEqual(path.last, 100)
        XCTAssertEqual(ends, ["first false", "second true"])
    }

    func testTwoAdditiveAnimationsAndTheModelUnderThemAddUp() {
        let linear = LoomCurve.named("linear", 1)
        layer.apply(linear, keyPath: "position", from: CGPoint(x: 100, y: 0), to: CGPoint.zero, key: "across", additive: true)
        layer.apply(linear, keyPath: "position", from: CGPoint(x: 0, y: 40), to: CGPoint.zero, key: "down", additive: true)
        wait(0.5)
        XCTAssertEqual(layer.shownFrame, CGRect(x: 70, y: 40, width: 40, height: 40))
        layer.position = CGPoint(x: 10, y: 10)
        XCTAssertEqual(layer.shownFrame, CGRect(x: 40, y: 10, width: 40, height: 40))
        layer.removeAnimation(forKey: "across")
        XCTAssertEqual(layer.shownFrame, CGRect(x: -10, y: 10, width: 40, height: 40))
        XCTAssertEqual(layer.animationKeys(), ["down"])
    }

    func testCompletionsOfRemovedLayersAndAnimationsSayTheyDidNotFinish() {
        let fade = LoomCurve.named("easeOut", 0.5)
        layer.apply(fade, keyPath: "opacity", from: 0, to: 1, completion: end("opacity"))
        layer.apply(fade, keyPath: "cornerRadius", from: 0, to: 9, key: "round", completion: end("round"))
        layer.removeAnimation(forKey: "round")
        XCTAssertEqual(ends, ["round false"])
        wait(0.1)
        layer.removeFromSuperlayer()
        wait(0.1)
        XCTAssertEqual(ends, ["round false", "opacity false"])
        wait(1)
        XCTAssertEqual(ends.count, 2)
        var short: SimpleLayer? = SimpleLayer()
        short?.apply(fade, keyPath: "opacity", from: 0, to: 1, completion: end("gone"))
        short = nil
        XCTAssertEqual(ends.last, "gone false")
    }

    func testACompletionMayStartTheNextAnimation() {
        let step = LoomCurve.named("linear", 0.1)
        layer.apply(step, keyPath: "opacity", from: 0, to: 1, key: "fade") { [unowned self] in
            ends.append("first \($0)")
            layer.apply(step, keyPath: "opacity", from: 1, to: 0, key: "fade", completion: end("second"))
        }
        wait(0.1)
        XCTAssertEqual([ends, layer.animationKeys() ?? []], [["first true"], ["fade"]])
        wait(0.1)
        XCTAssertEqual(ends, ["first true", "second true"])
        XCTAssertFalse(LoomHostMotion.isRunning)
    }

    func testAStillLayerAsksForNoFrames() {
        layer.apply(.named("linear", 0.1), keyPath: "opacity", from: 0, to: 0.5, removeOnCompletion: false)
        wait(0.2)
        XCTAssertEqual(layer.shownOpacity, 0.5)
        XCTAssertFalse(LoomHostMotion.isRunning)
        asked = 0
        for _ in 0 ..< 10 { wait(0.1) }
        XCTAssertEqual(asked, 0)
    }

    func testADelayedAnimationAsksForNoFramesUntilItStarts() {
        var curve = LoomCurve.named("linear", 1)
        curve.delay = 5
        layer.apply(curve, keyPath: "opacity", from: 0, to: 1)
        XCTAssertEqual(layer.shownOpacity, 0)
        XCTAssertFalse(LoomHostMotion.isRunning)
        wait(1)
        XCTAssertEqual(alarms.count, 1)
        asked = 0
        sleep(3.9)
        XCTAssertEqual([asked, alarms.count], [0, 1])
        sleep(0.1)
        XCTAssertEqual([asked, alarms.count], [1, 0])
        XCTAssertTrue(LoomHostMotion.isRunning)
        wait(0.5)
        XCTAssertEqual(layer.shownOpacity, 0.5, accuracy: 1e-6)
        wait(0.5)
        XCTAssertFalse(LoomHostMotion.isRunning)
        XCTAssertEqual(alarms.count, 0)
    }

    func testCompletionsComeOnTimeInAWindowWithoutFrames() {
        let fade = LoomCurve.named("easeOut", 0.5)
        var late = fade
        late.delay = 1
        layer.apply(fade, keyPath: "opacity", from: 0, to: 1, removeOnCompletion: false, completion: end("fade"))
        layer.apply(late, keyPath: "position", from: CGPoint(x: 9, y: 9), to: CGPoint.zero, completion: end("late"))
        sleep(0.4)
        XCTAssertEqual(ends, [])
        sleep(0.11)
        XCTAssertEqual(ends, ["fade true"])
        sleep(0.9)
        XCTAssertEqual(ends, ["fade true"])
        sleep(0.1)
        XCTAssertEqual(ends, ["fade true", "late true"])
        XCTAssertEqual(alarms.count, 0)
        XCTAssertFalse(LoomHostMotion.isRunning)
    }

    func testAnInterruptedAnimationLeavesOneAlarmAndOneCompletionEach() {
        for step in 0 ..< 20 {
            layer.apply(spring, keyPath: "position", to: CGPoint(x: CGFloat(step), y: 0), completion: end("\(step)"))
            sleep(0.01)
        }
        XCTAssertEqual(alarms.count, 1)
        sleep(20)
        XCTAssertEqual(ends, (0 ..< 19).map { "\($0) false" } + ["19 true"])
        XCTAssertEqual(alarms.count, 0)
    }

    func testAnAnimationThatEndsWhileAFrameIsPaintedGetsItsLastFrame() {
        layer.apply(.named("linear", 0.1), keyPath: "opacity", from: 0, to: 1)
        wait(0.095)
        Self.clock += 0.006
        XCTAssertTrue(LoomHostMotion.isRunning)
        wait(0.01)
        XCTAssertNil(layer.animationKeys())
        XCTAssertFalse(LoomHostMotion.isRunning)
    }

    func testAnAnimationThatEndsInsideAFrameDoesNotFreeze() {
        for part in stride(from: 0.0, through: 8, by: 0.5) {
            layer.animateAlpha(from: 0, to: 0.2, duration: 0.1)
            Self.clock += 0.1 - part * 1e-6
            Self.step = 1e-6
            LoomHostMotion.advance(to: Self.clock)
            Self.step = 0
            while LoomHostMotion.isRunning { wait(1.0 / 60) }
            XCTAssertNil(layer.animationKeys(), "\(part)")
            XCTAssertEqual(layer.shownOpacity, 1)
        }
    }

    func testASlowCompletionDoesNotFreezeTheOtherAnimations() {
        layer.apply(.named("linear", 0.1), keyPath: "cornerRadius", from: 0, to: 9) { _ in Self.clock += 0.02 }
        layer.animatePosition(from: CGPoint(x: 140, y: 40), to: CGPoint(x: 40, y: 40), duration: 0.11, timingFunction: .linear)
        wait(0.05)
        sleep(0.05)
        while LoomHostMotion.isRunning { wait(1.0 / 60) }
        XCTAssertNil(layer.animationKeys())
        XCTAssertEqual(layer.shownFrame, layer.frame)
    }

    func testRemovingOneAnimationDoesNotFreezeAnotherThatHasEnded() {
        layer.apply(.named("linear", 1), keyPath: "cornerRadius", from: 0, to: 9, key: "round")
        layer.apply(.named("linear", 0.1), keyPath: "opacity", from: 0, to: 1)
        wait(0.09)
        Self.clock += 0.02
        layer.removeAnimation(forKey: "round")
        XCTAssertNil(layer.animationKeys())
        XCTAssertEqual(layer.shownOpacity, 1)
    }

    func testKeyframesAndFadesOnOneLayerFollowTheLaterOne() {
        func hold(_ opacity: Double) {
            let frames = LoomKeyframes(values: ["opacity": [opacity, opacity], "cornerRadius": [opacity, opacity]], duration: 1, repeatCount: 1, autoreverse: false, delay: 0, timing: .named("linear"))
            layer.applyKeyframes(frames, LoomKeyframeMirrorOptions(maximumDuration: 1, maximumRepeats: 1), completion: nil)
        }
        layer.animateAlpha(from: 1, to: 0, duration: 0.1, removeOnCompletion: false)
        layer.apply(.named("linear", 0.1), keyPath: "cornerRadius", from: 0, to: 7, removeOnCompletion: false)
        wait(0.2)
        XCTAssertEqual([layer.shownOpacity, Double(layer.shownCornerRadius)], [0, 7])
        hold(0.8)
        wait(0.1)
        XCTAssertEqual([layer.shownOpacity, Double(layer.shownCornerRadius)], [0.8, 0.8])
        layer.animateAlpha(from: 0.3, to: 0.3, duration: 0.1)
        XCTAssertEqual([layer.shownOpacity, Double(layer.shownCornerRadius)], [0.3, 0.8].map { Double(CGFloat($0)) })
        wait(2)
        XCTAssertEqual([layer.shownOpacity, Double(layer.shownCornerRadius)], [1, 7])
    }

    func testAViewLayerRemovesAndReplacesItsMotionsByKey() throws {
        let view = LoomHostView(frame: CGRect(x: 100, y: 60, width: 80, height: 40))
        window.root.addSubview(view)
        let own = try XCTUnwrap(view.layer), linear = LoomCurve.named("linear", 1), home = view.frame
        for path in ["opacity", "position"] {
            let from: Any = path == "opacity" ? CGFloat(0) : CGPoint(x: 9, y: 9), to: Any = path == "opacity" ? CGFloat(0.2) : CGPoint(x: 5, y: 5)
            own.apply(linear, keyPath: path, from: from, to: to, removeOnCompletion: false, completion: end(path))
            own.removeAnimation(forKey: path)
            XCTAssertEqual(ends, ["\(path) false"])
            XCTAssertNil(own.animationKeys())
            XCTAssertEqual([view.shownFrame, CGRect(x: view.shownOpacity, y: 0, width: 1, height: 1)], [home, CGRect(x: 1, y: 0, width: 1, height: 1)])
            ends = []
        }
        own.apply(linear, keyPath: "opacity", from: 0, to: 0, completion: end("applied"))
        own.animateAlpha(from: 0.5, to: 0.9, duration: 1, completion: end("faded"))
        XCTAssertEqual([ends, own.animationKeys() ?? []], [["applied false"], []])
        XCTAssertEqual(view.shownOpacity, 0.5)
        own.apply(linear, keyPath: "opacity", to: 1)
        XCTAssertFalse(view.isFading)
        XCTAssertEqual(view.shownOpacity, 0.5, "it goes on from the screen")
        XCTAssertEqual(ends, ["applied false", "faded false"])
    }

    func testRemoveAllStopsTheFadeAndTheSlideOfAView() throws {
        let view = LoomHostView(frame: CGRect(x: 100, y: 60, width: 80, height: 40))
        window.root.addSubview(view)
        let own = try XCTUnwrap(view.layer)
        own.animateAlpha(from: 0, to: 1, duration: 1)
        own.animatePosition(from: .zero, to: CGPoint(x: 50, y: 0), duration: 1)
        own.apply(spring, keyPath: "transform.scale", from: 0, to: 1)
        wait(0.1)
        own.removeAllAnimations()
        XCTAssertFalse(view.isFading || view.isSliding)
        XCTAssertNil(own.animationKeys())
        XCTAssertEqual([view.shownFrame, CGRect(x: view.shownOpacity, y: 0, width: 1, height: 1)], [view.frame, CGRect(x: 1, y: 0, width: 1, height: 1)])
    }

    func testADelayWithoutDurationShowsTheStart() {
        var curve = LoomCurve.named("linear", 0)
        curve.delay = 1
        layer.apply(curve, keyPath: "opacity", from: 0, to: 1, completion: end("late"))
        XCTAssertEqual(layer.shownOpacity, 0)
        sleep(1)
        XCTAssertEqual(layer.shownOpacity, 1)
        XCTAssertEqual(ends, ["late true"])
    }

    func testEveryDrawnPropertyPlaysFromTheScreen() throws {
        let shape = LoomShapeLayer(), gradient = LoomGradientLayer(), linear = LoomCurve.named("linear", 1)
        let (black, white, gray) = (LoomColor.loomSRGB(red: 0, green: 0, blue: 0, alpha: 1), LoomColor.loomSRGB(red: 1, green: 1, blue: 1, alpha: 1), LoomColor.loomSRGB(red: 0.5, green: 0.5, blue: 0.5, alpha: 1))
        let square = LoomShapePath(polygon: [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 10)])
        (shape.path, shape.fillColor, shape.strokeColor, shape.lineWidth, shape.miterLimit, shape.strokeStart, shape.strokeEnd) = (square, black, black, 2, 10, 0, 1)
        (gradient.colors, gradient.locations, gradient.startPoint, gradient.endPoint) = ([black, white], [0, 1], .zero, CGPoint(x: 1, y: 0))
        (layer.borderWidth, layer.borderColor, layer.backgroundColor) = (2, black, black)
        for other in [shape, gradient] { host.hosted.addSublayer(other) }
        for (path, to) in [("path", square.scaled(by: 3)), ("fillColor", white), ("strokeColor", white), ("lineWidth", CGFloat(4)), ("miterLimit", CGFloat(20)), ("strokeStart", CGFloat(0.5)), ("strokeEnd", CGFloat(0.5))] as [(String, Any)] {
            shape.apply(linear, keyPath: path, to: to)
        }
        for (path, to) in [("colors", [white, white]), ("locations", [0.5, 1.0]), ("startPoint", CGPoint(x: 1, y: 1)), ("endPoint", CGPoint(x: 1, y: 1))] as [(String, Any)] { gradient.apply(linear, keyPath: path, to: to) }
        for (path, to) in [("borderWidth", CGFloat(4)), ("borderColor", white), ("backgroundColor", white), ("cornerRadius", CGFloat(8)), ("bounds.size", CGSize(width: 80, height: 40))] as [(String, Any)] { layer.apply(linear, keyPath: path, to: to) }
        wait(0.5)
        let look = try XCTUnwrap(shape.look), ramp = gradient.look
        XCTAssertEqual(look.path, square.scaled(by: 2))
        XCTAssertEqual([look.fill, look.stroke], [gray, gray])
        XCTAssertEqual([look.lineWidth, look.miterLimit, look.strokeStart, look.strokeEnd], [3, 15, 0.25, 0.75])
        XCTAssertEqual([ramp.colors, [layer.shownBackground, layer.shownBorderColor].compactMap { $0 }], [[gray, white], [gray, gray]])
        XCTAssertEqual(ramp.locations, [0.25, 1])
        XCTAssertEqual([ramp.start, ramp.end], [CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1, y: 0.5)])
        XCTAssertEqual([layer.shownBorderWidth, layer.shownCornerRadius, layer.shownFrame.width], [3, 4, 60])
        layer.apply(linear, keyPath: "zPosition", to: CGFloat(3), completion: end("unseen"))
        wait(1)
        XCTAssertEqual(ends, ["unseen true"])
    }

    func testTheAlarmRingsInTheWindowOfItsLayer() {
        let system = Windows()
        window.system = system
        layer.apply(.named("linear", 1), keyPath: "opacity", from: 0, to: 1, completion: end("fade"))
        sleep(1)
        XCTAssertEqual(ends, ["fade true"])
        XCTAssertEqual(system.performed, [ObjectIdentifier(window)])
    }

    private final class Windows: LoomWindowSystem {
        var performed: [ObjectIdentifier] = []
        func isOccluded(_: LoomViewWindow) -> Bool? { true }
        func visibleScreenFrame(of _: LoomViewWindow) -> CGRect? { nil }
        func setCaptureExclusion(_: CGRect?, of _: LoomViewWindow) -> Bool { false }
        func isFullScreen(_: LoomViewWindow) -> Bool? { nil }
        func titleChanged(of _: LoomViewWindow) {}
        func hasSheetOrMenu(_: LoomViewWindow) -> Bool { false }
        func perform(in window: LoomViewWindow, _ work: () -> Void) {
            performed.append(ObjectIdentifier(window))
            work()
        }
    }

    func testAMovingLayerRedrawsOnlyItself() {
        let masked = SimpleLayer(frame: CGRect(x: 100, y: 100, width: 40, height: 40)), mask = SimpleLayer(frame: CGRect(x: 0, y: 0, width: 20, height: 40))
        (masked.backgroundColor, mask.backgroundColor, mask.cornerRadius, masked.mask) = (.black, .black, 4, mask)
        host.hosted.addSublayer(masked)
        let picture = masked.flattened(scale: 1, visible: host.bounds)?.image
        XCTAssertNotNil(picture)
        layer.apply(spring, keyPath: "position", from: CGPoint.zero, to: CGPoint(x: 90, y: 90))
        for _ in 0 ..< 5 {
            wait(1.0 / 60)
            XCTAssertNotNil(masked.flat)
            XCTAssertTrue(masked.flattened(scale: 1, visible: host.bounds)?.image === picture)
        }
    }

    func testAPlayedStrokeIsNotCutUnderAMask() throws {
        for (color, width, played, target) in [(LoomColor.black, 2.0, "lineWidth", 10.0 as Any), (nil, 10, "strokeColor", LoomColor.black)] {
            let masked = SimpleLayer(frame: host.bounds), mask = SimpleLayer(frame: host.bounds), line = LoomShapeLayer()
            (mask.backgroundColor, masked.mask, line.frame) = (.black, mask, host.bounds)
            line.path = LoomShapePath(polygon: [CGPoint(x: 50, y: 50), CGPoint(x: 150, y: 50), CGPoint(x: 150, y: 150), CGPoint(x: 50, y: 150)])
            (line.fillColor, line.strokeColor, line.lineWidth, line.lineJoin) = (nil, color, CGFloat(width), .round)
            masked.addSublayer(line)
            host.hosted.addSublayer(masked)
            line.apply(.named("linear", 0.1), keyPath: played, to: target, removeOnCompletion: false)
            wait(0.2)
            let (image, frame) = try XCTUnwrap(masked.flattened(scale: 1, visible: host.bounds))
            XCTAssertTrue(frame.contains(CGRect(x: 45, y: 45, width: 110, height: 110)), "\(played) \(frame)")
            let grid = try XCTUnwrap(image.bgraPixels(space: LoomRasterSpace.sRGB)), row = 46 - Int(frame.minY), column = 100 - Int(frame.minX)
            XCTAssertEqual(row < 0 ? 0 : grid.pixels[row * grid.bytesPerRow + column * 4 + 3], 255, played)
        }
    }

    func testKeyframesStartedByACompletionGiveWayToTheLaterOnes() {
        func play(_ opacity: Double, for duration: Double) {
            let frames = LoomKeyframes(values: ["opacity": [opacity, opacity]], duration: duration, repeatCount: 1, autoreverse: false, delay: 0, timing: .named("linear"))
            layer.applyKeyframes(frames, LoomKeyframeMirrorOptions(maximumDuration: 2, maximumRepeats: 1), completion: nil)
        }
        layer.animateAlpha(from: 0, to: 0, duration: 0.1) { _ in play(0.2, for: 0.5) }
        Self.clock += 0.2
        play(0.8, for: 2)
        wait(0.1)
        XCTAssertEqual(layer.shownOpacity, 0.8)
        wait(1)
        XCTAssertEqual(layer.shownOpacity, 0.8)
        wait(1)
        XCTAssertEqual(layer.shownOpacity, 1)
    }

    func testTheLayerOfAViewMovesItsView() throws {
        let view = LoomHostView(frame: CGRect(x: 100, y: 60, width: 80, height: 40))
        window.root.addSubview(view)
        let own = try XCTUnwrap(view.layer), linear = LoomCurve.named("linear", 1)
        own.apply(linear, keyPath: "opacity", from: 0, to: 1)
        own.apply(linear, keyPath: "position", from: CGPoint(x: -20, y: 0), to: CGPoint.zero, additive: true)
        own.apply(linear, keyPath: "transform.scale", from: 0, to: 1)
        wait(0.5)
        XCTAssertEqual([view.shownOpacity, Double(view.shownScale.width)], [0.5, 0.5])
        XCTAssertEqual(view.shownFrame, CGRect(x: 110, y: 70, width: 40, height: 20), "it grows around the anchor of its layer")
        XCTAssertEqual(own.shownFrame, view.shownFrame)
        wait(0.5)
        XCTAssertEqual([view.shownFrame, CGRect(x: 0, y: 0, width: view.shownOpacity, height: 1)], [view.frame, CGRect(x: 0, y: 0, width: 1, height: 1)])
    }

    private func cut(_ target: SimpleLayer, to part: CGRect, across: LoomCurve = .named("linear", 1), down: LoomCurve = .named("linear", 1)) {
        let start = LoomLayerPart(showing: part, of: target.bounds, anchor: target.anchorPoint)
        for (key, curve, way) in [("across", across, start.across), ("down", down, start.down)] {
            target.apply(curve, keyPath: "bounds", from: way.bounds, to: CGRect.zero, key: key, additive: true)
            target.apply(curve, keyPath: "position", from: way.position, to: CGPoint.zero, key: key + "Place", additive: true)
        }
    }

    private func alpha(_ masked: SimpleLayer, _ points: [(Int, Int)], line: UInt = #line) throws -> [UInt8] {
        let (image, frame) = try XCTUnwrap(masked.flattened(scale: 1, visible: host.bounds), line: line), grid = try XCTUnwrap(image.bgraPixels(space: LoomRasterSpace.sRGB), line: line)
        return points.map { x, y in
            let column = x - Int(frame.minX), row = y - Int(frame.minY)
            return column < 0 || row < 0 || column >= image.width || row >= image.height ? 0 : grid.pixels[row * grid.bytesPerRow + column * 4 + 3]
        }
    }

    func testPlayedBoundsCutALayerAcrossAndDownInTheirOwnTime() throws {
        let child = SimpleLayer(frame: CGRect(x: 22, y: 26, width: 10, height: 10))
        child.backgroundColor = .black
        layer.addSublayer(child)
        XCTAssertNil(layer.shownContent)
        cut(layer, to: CGRect(x: 20, y: 20, width: 20, height: 20), across: .named("linear", 0.5))
        for (seconds, frame) in [(0.0, CGRect(x: 40, y: 40, width: 20, height: 20)), (0.25, CGRect(x: 30, y: 35, width: 30, height: 25)), (0.5, CGRect(x: 20, y: 25, width: 40, height: 35)), (0.25, layer.frame)] {
            wait(seconds)
            XCTAssertEqual(layer.shownFrame, frame)
            XCTAssertEqual(child.shownFrame.offsetBy(dx: frame.minX, dy: frame.minY), CGRect(x: 42, y: 46, width: 10, height: 10), "what lies in the layer stays in place")
        }
        XCTAssertNil(layer.shownContent)
        XCTAssertEqual(layer.bounds, CGRect(x: 0, y: 0, width: 40, height: 40))
    }

    func testAnOriginThatALayerHasAtRestChangesNothing() {
        let child = SimpleLayer(frame: CGRect(x: 10, y: 10, width: 10, height: 10))
        layer.addSublayer(child)
        layer.bounds.origin = CGPoint(x: 5, y: 7)
        XCTAssertEqual(child.shownFrame, child.frame)
        layer.apply(.named("linear", 1), keyPath: "bounds.origin", from: CGPoint(x: -20, y: 0), to: CGPoint.zero, additive: true)
        wait(0.5)
        XCTAssertEqual(child.shownFrame, child.frame.offsetBy(dx: 10, dy: 0))
        XCTAssertEqual(layer.shownFrame, layer.frame)
        wait(0.5)
        XCTAssertEqual(child.shownFrame, child.frame)
    }

    func testPlayedBoundsCutThePictureOfALayer() throws {
        for isFlipped in [false, true] {
            let masked = SimpleLayer(frame: host.bounds), mask = SimpleLayer(frame: host.bounds), card = SimpleLayer(frame: CGRect(x: 20, y: 20, width: 100, height: 100)), child = SimpleLayer(frame: CGRect(x: 40, y: 0, width: 20, height: 40))
            (mask.backgroundColor, masked.mask, child.backgroundColor, card.masksToBounds, card.isGeometryFlipped) = (.black, mask, .black, true, isFlipped)
            host.hosted.addSublayer(masked)
            masked.addSublayer(card)
            card.addSublayer(child)
            let points = [(70, 30), (70, 70), (70, 110), (30, 70), (110, 70)]
            cut(card, to: CGRect(x: 0, y: 0, width: 100, height: 40))
            wait(0)
            XCTAssertEqual(try alpha(masked, points).map { $0 > 0 }, [true, false, false, false, false], "\(isFlipped)")
            wait(2)
            XCTAssertEqual(try alpha(masked, points), isFlipped ? [0, 0, 255, 0, 0] : [255, 0, 0, 0, 0])
            masked.removeFromSuperlayer()
        }
    }

    func testAPathAndAMaskMoveWithPlayedBounds() throws {
        let card = SimpleLayer(frame: host.bounds), mask = SimpleLayer(frame: CGRect(x: 100, y: 0, width: 50, height: 200)), line = LoomShapeLayer()
        (card.mask, mask.backgroundColor) = (mask, .black)
        line.frame = card.bounds
        line.path = LoomShapePath(polygon: [CGPoint(x: 90, y: 0), CGPoint(x: 120, y: 0), CGPoint(x: 120, y: 200), CGPoint(x: 90, y: 200)])
        host.hosted.addSublayer(card)
        card.addSublayer(line)
        XCTAssertEqual(try alpha(card, [(95, 100), (110, 100), (130, 100)]), [0, 255, 0])
        card.apply(.named("linear", 1), keyPath: "bounds.origin.x", from: 60, to: 60)
        wait(0.5)
        XCTAssertEqual(try alpha(card, [(35, 100), (50, 100), (70, 100), (110, 100)]), [0, 255, 0, 0])
        wait(1)
        card.mask = nil
        line.apply(.named("linear", 1), keyPath: "bounds.origin.x", from: 60, to: 60)
        wait(0.5)
        XCTAssertEqual(line.drawnContent?.frame.minX ?? 0, 30, accuracy: 1)
    }

    func testAFlattenedLayerIsDrawnAgainWhenTheLayerAroundItIsScrolled() throws {
        let masked = SimpleLayer(frame: CGRect(x: -2000, y: 0, width: 5000, height: 200)), mask = SimpleLayer(frame: masked.bounds), stripe = SimpleLayer(frame: CGRect(x: 2050, y: 0, width: 10, height: 200))
        (mask.backgroundColor, stripe.backgroundColor, masked.mask) = (.black, .black, mask)
        host.hosted.addSublayer(masked)
        masked.addSublayer(stripe)
        XCTAssertEqual(try alpha(masked, [(55, 100), (25, 100)]), [255, 0])
        host.hosted.apply(.named("linear", 1), keyPath: "bounds.origin.x", from: 30, to: 30)
        wait(0.5)
        XCTAssertEqual(try alpha(masked, [(55, 100), (25, 100)]), [0, 255])
        wait(1)
        XCTAssertEqual(try alpha(masked, [(55, 100), (25, 100)]), [255, 0])
    }

    func testPlayedBoundsCutAViewAndItsPicture() throws {
        let page = LoomHostView(frame: CGRect(x: 0, y: 0, width: 200, height: 200)), card = LoomHostView(frame: CGRect(x: 20, y: 40, width: 100, height: 100)), child = LoomHostView(frame: CGRect(x: 40, y: 0, width: 20, height: 100))
        (card.backgroundColor, child.backgroundColor) = (.white, .black)
        window.root.addSubview(page)
        page.addSubview(card)
        card.addSubview(child)
        let own = try XCTUnwrap(card.layer)
        XCTAssertNil(card.shownContent)
        cut(own, to: CGRect(x: 50, y: 60, width: 50, height: 40))
        wait(0)
        XCTAssertEqual(card.shownFrame, CGRect(x: 70, y: 100, width: 50, height: 40))
        XCTAssertEqual(card.shownContent, CGRect(x: -50, y: -60, width: 100, height: 100))
        XCTAssertEqual([card.frame, card.bounds], [CGRect(x: 20, y: 40, width: 100, height: 100), CGRect(x: 0, y: 0, width: 100, height: 100)])
        XCTAssertEqual(child.convert(CGPoint.zero, to: nil), CGPoint(x: 60, y: 40))
        XCTAssertEqual(own.presentation()?.bounds, CGRect(x: 50, y: 60, width: 50, height: 40))
        let scale = window.backingScaleFactor
        var grid = try XCTUnwrap(try XCTUnwrap(page.picture(in: page.bounds)).bgraPixels(space: LoomRasterSpace.sRGB))
        func pixel(_ x: CGFloat, _ y: CGFloat) -> [UInt8] {
            let at = Int(y * scale) * grid.bytesPerRow + Int(x * scale) * 4
            return [grid.pixels[at], grid.pixels[at + 3]]
        }
        XCTAssertEqual([pixel(75, 120), pixel(100, 120), pixel(65, 120), pixel(75, 90)], [[0, 255], [255, 255], [0, 0], [0, 0]])
        let mark = SimpleLayer(frame: CGRect(x: 80, y: 80, width: 10, height: 10))
        mark.backgroundColor = .black
        own.addSublayer(mark)
        grid = try XCTUnwrap(try XCTUnwrap(card.picture(in: card.bounds)).bgraPixels(space: LoomRasterSpace.sRGB))
        XCTAssertEqual([pixel(50, 20), pixel(85, 85), pixel(35, 25), pixel(75, 85)], [[0, 255], [0, 255], [255, 255], [255, 255]], "a picture of the view itself shows it at rest")
        own.apply(.named("linear", 1), keyPath: "transform.scale", from: 0.5, to: 0.5)
        wait(0)
        XCTAssertEqual(card.shownFrame, CGRect(x: 82.5, y: 110, width: 25, height: 20))
        wait(2)
        XCTAssertEqual(card.shownFrame, card.frame)
        XCTAssertNil(card.shownContent)
    }
}
#endif
