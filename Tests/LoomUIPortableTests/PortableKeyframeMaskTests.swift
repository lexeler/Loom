#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class PortableKeyframeMaskTests: XCTestCase {
    private var now = 0.0
    private let window = LoomViewWindow(size: CGSize(width: 200, height: 200))
    private let red = LoomColor(red: 1, green: 0, blue: 0, alpha: 1)

    override func setUp() {
        super.setUp()
        now = max(LoomHostClock.now, LoomHostMotion.latest)
        LoomHostMotion.now = { [unowned self] in self.now }
    }

    override func tearDown() {
        window.root.subviews.forEach { $0.removeFromSuperview() }
        now += 1000
        LoomHostMotion.advance(to: now)
        LoomHostMotion.now = { LoomHostClock.now }
        super.tearDown()
    }

    private func pass(_ seconds: Double) {
        now += seconds
        LoomHostMotion.advance(to: now)
    }

    private func page(_ frame: CGRect = CGRect(x: 20, y: 10, width: 100, height: 80)) -> LoomHostView {
        let view = LoomHostView(frame: frame)
        window.root.addSubview(view)
        return view
    }

    private func box() throws -> SimpleLayer {
        let layer = SimpleLayer(frame: CGRect(x: 0, y: 0, width: 100, height: 80))
        layer.backgroundColor = red
        try XCTUnwrap(page().layer).addSublayer(layer)
        return layer
    }

    private func frames(_ values: [String: [Double]], duration: Double = 1, repeats: Float = 0, autoreverse: Bool = false, delay: Double = 0) -> LoomKeyframes {
        LoomKeyframes(values: values, duration: duration, repeatCount: repeats, autoreverse: autoreverse, delay: delay, timing: .named("linear"))
    }

    private func options(duration: Double = 60, repeats: Float = .infinity, holds: Bool = false) -> LoomKeyframeMirrorOptions {
        LoomKeyframeMirrorOptions(maximumDuration: duration, maximumRepeats: repeats, holdsLastFrame: holds)
    }

    private func alpha(_ layer: SimpleLayer, _ x: Int, _ y: Int) throws -> Double {
        guard let flat = layer.flattened(scale: 1, visible: CGRect(x: -500, y: -500, width: 1000, height: 1000)) else { return 0 }
        let grid = try XCTUnwrap(LoomPixelGrid(flat.image)), column = x - Int(flat.frame.minX), row = y - Int(flat.frame.minY)
        guard 0 ..< grid.width ~= column, 0 ..< grid.height ~= row else { return 0 }
        return Double(grid.pixel(column, row).w)
    }

    private func assert(_ mask: LoomShownMask?, _ frame: CGRect, radius: CGFloat, inverted: Bool = false, line: UInt = #line) {
        guard let mask else { return XCTFail("no mask", line: line) }
        for (got, expected) in [(mask.frame.minX, frame.minX), (mask.frame.minY, frame.minY), (mask.frame.width, frame.width), (mask.frame.height, frame.height), (mask.radius, radius)] {
            XCTAssertEqual(got, expected, accuracy: 1e-6, line: line)
        }
        XCTAssertEqual(mask.isInverted, inverted, line: line)
    }

    private let reveal: [String: [Double]] = ["maskWidth": [20, 100], "maskHeight": [10, 80], "maskX": [-30, 0], "maskY": [20, 0], "maskRadius": [4, 12]]
    private let whole = CGRect(x: 0, y: 0, width: 100, height: 80)

    func testAMirroredRevealClipsAViewUntilItIsRemoved() throws {
        let source = "ZStack {}.id(\"reveal\").keyframes(maskWidth: [20, 100], maskHeight: [10, 80], maskX: [-30, 0], maskY: [20, 0], maskRadius: [4, 12], maskCurve: \"continuous\", duration: 1)"
        let motion = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: whole, trust: .app), view = page()
        var ends = 0
        XCTAssertNil(view.shownMask)
        XCTAssertTrue(motion.mirrorKeyframes(of: "reveal", onto: view) { ends += 1 })
        assert(view.shownMask, CGRect(x: 10, y: 55, width: 20, height: 10), radius: 4)
        XCTAssertEqual(view.layer?.mask?.cornerCurve, .continuous)
        pass(0.5)
        assert(view.shownMask, CGRect(x: 5, y: 27.5, width: 60, height: 45), radius: 8)
        XCTAssertEqual(ends, 0)
        pass(1)
        XCTAssertEqual(ends, 1)
        XCTAssertFalse(view.isAnimatingKeyframes)
        assert(view.shownMask, whole, radius: 12)
        motion.stopMirroringKeyframes(onto: view)
        XCTAssertNil(view.shownMask)
        XCTAssertNil(view.layer?.mask)
    }

    func testAnInvertedMaskKeepsWhatIsOutside() throws {
        let layer = try box()
        var hole = frames(["maskWidth": [0, 40], "maskHeight": [0, 40], "maskRadius": [0, 20], "maskX": [10, 10]])
        hole.maskInverted = true
        layer.applyKeyframes(hole, options(), completion: nil)
        XCTAssertEqual(try alpha(layer, 60, 40), 1)
        pass(0.5)
        assert(layer.shownMask, CGRect(x: 50, y: 30, width: 20, height: 20), radius: 10, inverted: true)
        XCTAssertEqual(try [alpha(layer, 60, 40), alpha(layer, 45, 40), alpha(layer, 1, 1), alpha(layer, 98, 78)], [0, 1, 1, 1])
        XCTAssertEqual(try alpha(layer, 51, 31), 1, "the corner of the circle")
        pass(1)
        XCTAssertEqual(try [alpha(layer, 45, 40), alpha(layer, 38, 40)], [0, 1])
    }

    func testALayerIsDrawnThroughTheMovingMask() throws {
        let layer = try box()
        layer.applyKeyframes(frames(reveal), options(), completion: nil)
        XCTAssertEqual(try [alpha(layer, 20, 60), alpha(layer, 50, 40)], [1, 0])
        pass(0.5)
        XCTAssertEqual(try [alpha(layer, 20, 60), alpha(layer, 50, 40), alpha(layer, 90, 40), alpha(layer, 5, 28)], [1, 1, 0, 0])
        pass(1)
        XCTAssertEqual(try [alpha(layer, 90, 40), alpha(layer, 0, 0)], [1, 0])
    }

    func testEachTrackFollowsItsCurve() throws {
        let view = page()
        var eased = frames(["maskWidth": [0, 100], "maskHeight": [0, 100], "maskX": [-40, 40]])
        eased.trackCurves = ["maskWidth": .named("easeIn"), "maskX": .named("easeOut")]
        view.applyKeyframes(eased, options(), completion: nil)
        pass(0.25)
        let mask = try XCTUnwrap(view.shownMask)
        func value(_ name: String) throws -> CGFloat { CGFloat(LoomKeyframeTrack(try XCTUnwrap(eased.values[name]), in: eased, named: name).value(at: 0.25)) }
        XCTAssertEqual(mask.frame.width, try value("maskWidth"), accuracy: 1e-3)
        XCTAssertLessThan(mask.frame.width, 20)
        XCTAssertEqual(mask.frame.height, 25, accuracy: 1e-3)
        XCTAssertEqual(mask.frame.midX - 50, try value("maskX"), accuracy: 1e-3)
        XCTAssertGreaterThan(mask.frame.midX - 50, -15)
    }

    func testADelayShowsTheFirstFrameAndAHeldReverseEndsOnIt() {
        let view = page()
        view.applyKeyframes(frames(["maskWidth": [20, 60]], autoreverse: true, delay: 1), options(holds: true), completion: nil)
        pass(0.9)
        XCTAssertEqual(view.shownMask?.frame.width ?? 0, 20, accuracy: 1e-6)
        pass(1.1)
        XCTAssertEqual(view.shownMask?.frame.width ?? 0, 60, accuracy: 1e-6)
        pass(5)
        XCTAssertEqual(view.shownMask?.frame.width ?? 0, 20, accuracy: 1e-6)
        XCTAssertTrue(view.isAnimatingKeyframes)
        view.applyKeyframes(frames(["maskWidth": [20, 60]], autoreverse: true), options(), completion: nil)
        pass(5)
        XCTAssertEqual(view.shownMask?.frame.width ?? 0, 60, accuracy: 1e-6)
    }

    func testALayerWithAMaskOfItsOwnKeepsIt() throws {
        let layer = try box(), own = SimpleLayer(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        own.backgroundColor = .black
        layer.mask = own
        layer.applyKeyframes(frames(reveal.merging(["opacity": [0, 1]]) { $1 }), options(), completion: nil)
        pass(0.5)
        XCTAssertTrue(layer.mask === own)
        XCTAssertNil(layer.shownMask)
        XCTAssertEqual(own.frame, CGRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertEqual(layer.shownOpacity, 0.5, accuracy: 1e-6)
        layer.removeKeyframes()
        XCTAssertTrue(layer.mask === own)
    }

    func testAMaskTheAppSetsWhileItPlaysStays() throws {
        let layer = try box(), own = SimpleLayer(frame: whole)
        layer.applyKeyframes(frames(reveal), options(), completion: nil)
        layer.mask = own
        pass(0.5)
        XCTAssertTrue(layer.mask === own)
        XCTAssertEqual(own.frame, whole)
        layer.removeKeyframes()
        XCTAssertTrue(layer.mask === own)
    }

    func testNewKeyframesReplaceTheMask() {
        let view = page()
        view.applyKeyframes(frames(reveal), options(), completion: nil)
        view.applyKeyframes(frames(["maskWidth": [30, 30]]), options(), completion: nil)
        assert(view.shownMask, CGRect(x: 35, y: 0, width: 30, height: 80), radius: 0)
        view.applyKeyframes(frames(["opacity": [0, 1]]), options(), completion: nil)
        XCTAssertNil(view.layer?.mask)
    }

    func testStoppingAllAnimationsLeavesTheMaskAtItsLastFrame() {
        let view = page()
        view.applyKeyframes(frames(reveal), options(), completion: nil)
        pass(0.5)
        view.layer?.removeAllAnimations()
        assert(view.shownMask, whole, radius: 12)
        view.removeKeyframes()
        XCTAssertNil(view.shownMask)
    }

    func testAResizeKeepsTheMaskMadeForTheFirstSize() {
        let view = page()
        view.applyKeyframes(frames(["maskWidth": [20, 100]]), options(), completion: nil)
        view.setFrameSize(CGSize(width: 200, height: 160))
        pass(0.5)
        assert(view.shownMask, CGRect(x: 20, y: 0, width: 60, height: 80), radius: 0)
    }

    func testTheMaskDoesNotChangeWhatAPressHits() {
        let view = page()
        view.applyKeyframes(frames(["maskWidth": [0, 10], "maskHeight": [0, 10]]), options(), completion: nil)
        XCTAssertTrue(window.root.hitTest(CGPoint(x: 25, y: 15)) === view)
    }

    func testAFlippedLayerMovesTheMaskDownToo() throws {
        let layer = try box()
        layer.isGeometryFlipped = true
        layer.applyKeyframes(frames(["maskWidth": [20, 20], "maskHeight": [20, 20], "maskY": [30, 30]]), options(), completion: nil)
        assert(layer.shownMask, CGRect(x: 40, y: 60, width: 20, height: 20), radius: 0)
        XCTAssertEqual(try [alpha(layer, 50, 70), alpha(layer, 50, 10)], [1, 0])
    }

    func testTheLimitsOfTheTrustHold() {
        let view = page()
        var ends = 0
        view.applyKeyframes(frames(["maskWidth": [0, 100]], duration: 600, repeats: .infinity, delay: 600), options(duration: 1, repeats: 2)) { ends += 1 }
        pass(1.5)
        XCTAssertEqual(view.shownMask?.frame.width ?? 0, 50, accuracy: 1e-6)
        XCTAssertEqual(ends, 0)
        pass(2)
        XCTAssertEqual(ends, 1)
        XCTAssertEqual(view.shownMask?.frame.width, 100)
    }

    func testDamagedNumbersAreSafe() throws {
        let odd = [Double.nan, .infinity, -.infinity, .greatestFiniteMagnitude, -.greatestFiniteMagnitude, -5, 0, 1e-300, 30]
        for first in odd {
            for second in odd {
                for inverted in [false, true] {
                    let layer = try box()
                    var damaged = frames(Dictionary(uniqueKeysWithValues: LoomKeyframes.maskTracks.map { ($0, [first, second]) }).merging(["cornerRadius": [first, second], "x": [first, 0]]) { $1 })
                    damaged.maskInverted = inverted
                    damaged.timing = .bezier(0.2, 1e300, 0.8, -1e300)
                    layer.applyKeyframes(damaged, options(), completion: nil)
                    for _ in 0 ..< 3 {
                        let mask = try XCTUnwrap(layer.shownMask)
                        XCTAssertTrue([mask.frame.minX, mask.frame.minY, mask.frame.width, mask.frame.height, mask.radius].allSatisfy(\.isFinite), "\(first) \(second)")
                        _ = layer.flattened(scale: 1, visible: whole)
                        pass(0.4)
                    }
                    layer.superlayer?.hostView?.removeFromSuperview()
                }
            }
        }
        let view = page()
        for value in odd {
            view.applyKeyframes(frames(["scale": [value, value], "x": [value, value], "cornerRadius": [value, value]]), options(), completion: nil)
            XCTAssertTrue([view.shownFrame.minX, view.shownFrame.midY, view.shownFrame.width, view.shownCornerRadius].allSatisfy(\.isFinite), "\(value)")
        }
        view.applyKeyframes(frames(["maskWidth": []]), options(), completion: nil)
        assert(view.shownMask, whole, radius: 0)
    }

    func testKeyframesWithoutMaskTracksMakeNoMask() {
        let view = page()
        view.applyKeyframes(frames(["opacity": [0, 1], "x": [0, 5]]), options(), completion: nil)
        pass(0.5)
        XCTAssertNil(view.layer?.mask)
        XCTAssertNil(view.shownMask)
    }

    func testAViewPlaysScaleAndCornerRadius() throws {
        let view = page()
        view.applyKeyframes(frames(["scale": [0.5, 1], "scaleX": [1, 1], "cornerRadius": [0, 20]]), options(), completion: nil)
        XCTAssertEqual(view.shownFrame, CGRect(x: 45, y: 30, width: 50, height: 40))
        pass(0.5)
        XCTAssertEqual(view.shownScale.width, 0.75, accuracy: 1e-6)
        XCTAssertEqual(view.shownCornerRadius, 10, accuracy: 1e-6)
        XCTAssertEqual(view.cornerRadius, 0)
        pass(1)
        XCTAssertEqual(view.shownFrame, view.frame)
        XCTAssertEqual(view.shownCornerRadius, 0)
    }
}
#endif
