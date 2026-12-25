#if LOOM_PORTABLE
import LoomCompiler
import LoomCore
@testable import LoomNavigation
@_spi(LoomDesktop) @testable import LoomUI
import XCTest

final class PortableViewScaleTests: XCTestCase {
    func testAViewPlaysMirroredScaleTracksAroundItsMiddle() {
        let window = LoomViewWindow(size: CGSize(width: 200, height: 200)), view = LoomHostView(frame: CGRect(x: 20, y: 10, width: 100, height: 80))
        window.root.addSubview(view)
        view.applyKeyframes(LoomKeyframes(values: ["scale": [0.5, 0.5], "scaleY": [0.5, 0.5]], duration: 1, repeatCount: 0, autoreverse: false, delay: 0, timing: .named("linear")),
                            LoomKeyframeMirrorOptions(maximumDuration: 60, maximumRepeats: 1), completion: nil)
        XCTAssertEqual(view.shownFrame, CGRect(x: 45, y: 40, width: 50, height: 20))
        view.removeKeyframes()
        XCTAssertEqual(view.shownFrame, view.frame)
    }

    func testAPressedHostScalesWithTheSpringOfTheMacAndComesBack() throws {
        var time = LoomHostMotion.latest + 1
        LoomHostMotion.now = { time }
        defer { LoomHostMotion.now = { LoomHostClock.now } }
        func pass(_ seconds: Double) {
            time += seconds
            LoomHostMotion.advance(to: time)
        }
        let window = LoomViewWindow(size: CGSize(width: 200, height: 200)), rest = CGRect(x: 20, y: 10, width: 31, height: 28)
        let view = LoomView(document: try LoomCompiler.compile("Rect()"), context: LoomUIContext(theme: .light, localize: { $0 }), frame: rest, trust: .app)
        window.root.addSubview(view)
        XCTAssertEqual(view.pressScale, 1)
        view.press(try XCTUnwrap(LoomPressScale(0.5, pressed: true, isDown: false)))
        XCTAssertEqual(view.shownFrame, rest)
        pass(0.05)
        XCTAssertEqual(Double(view.pressScale), 0.5 + 0.5 * LoomPressFeedback.springCurve.remaining(at: 0.05), accuracy: 1e-6)
        pass(1)
        XCTAssertEqual(view.shownScale, CGSize(width: 0.5, height: 0.5))
        XCTAssertEqual(view.shownFrame, CGRect(x: 27.5, y: 17, width: 15.5, height: 14), "around a whole pixel")
        XCTAssertEqual(view.placeBeforePress(CGPoint(x: 0, y: 0)), CGPoint(x: 7.5, y: 7))
        XCTAssertEqual(view.frame, rest)

        view.applyKeyframes(LoomKeyframes(values: ["scale": [2, 2]], duration: 60, repeatCount: 0, autoreverse: false, delay: 0, timing: .named("linear")),
                            LoomKeyframeMirrorOptions(maximumDuration: 60, maximumRepeats: 1), completion: nil)
        XCTAssertEqual(view.shownScale, CGSize(width: 1, height: 1), "beside keyframes of its own")
        view.removeKeyframes()
        XCTAssertEqual(view.pressScale, 0.5)

        view.press(try XCTUnwrap(LoomPressScale(0.5, pressed: false, isDown: true)))
        XCTAssertEqual(view.pressScale, 0.5)
        pass(0.1)
        XCTAssertGreaterThan(view.pressScale, 0.5)
        pass(0.3)
        XCTAssertEqual(view.shownFrame, rest)
        XCTAssertNil(view.pose?())
    }
}
#endif
