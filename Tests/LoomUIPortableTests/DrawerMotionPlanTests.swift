@testable import LoomCore
import XCTest
@testable import LoomUI

final class DrawerMotionPlanTests: XCTestCase {
    func testNamedCurvesAndDefaults() {
        let fallback = LoomDrawerMotionPlan.named(nil)
        XCTAssertEqual(fallback.duration, 0.23, accuracy: 1e-9)
        XCTAssertEqual(fallback.enter, .easeOut)
        XCTAssertEqual(fallback.exit, .easeIn)
        XCTAssertEqual(fallback.scrimEnter, .easeOut)
        XCTAssertEqual(fallback.scrimExit, .easeIn)

        let circ = LoomDrawerMotionPlan.named("easeOutCirc", milliseconds: 300)
        XCTAssertEqual(circ.duration, 0.3, accuracy: 1e-9)
        XCTAssertEqual(circ.enter, .easeOutCirc)
        XCTAssertEqual(circ.scrimExit, .linear)

        let desktop = LoomDrawerMotionPlan.named("desktop", milliseconds: -50)
        XCTAssertEqual(desktop.duration, 0)
        XCTAssertEqual(desktop.enter, .cubic(0.16, 0.72, 0.24, 1))
        XCTAssertEqual(desktop.exit, .cubic(0.4, 0, 0.8, 0.4))

        let easeInOut = LoomDrawerMotionPlan.named("easeInOut", milliseconds: .infinity)
        XCTAssertEqual(easeInOut.duration, 0)
        XCTAssertEqual(easeInOut.enter, .easeInOut)
        XCTAssertEqual(easeInOut.exit, .easeInOut)
    }

    func testEveryCurveHasTheTimingOfItsName() {
        func points(_ curve: LoomDrawerCurvePlan) -> [Double] {
            let made = LoomTimingCurve(curve.timing)
            return [made.x1, made.y1, made.x2, made.y2].map { ($0 * 100).rounded() / 100 }
        }
        XCTAssertEqual(points(.linear), [0, 0, 1, 1])
        XCTAssertEqual(points(.easeIn), [0.42, 0, 1, 1])
        XCTAssertEqual(points(.easeOut), [0, 0, 0.58, 1])
        XCTAssertEqual(points(.easeInOut), [0.42, 0, 0.58, 1])
        XCTAssertEqual(points(.easeOutCirc), [0, 0.55, 0.45, 1])
        XCTAssertEqual(points(.easeInCirc), [0.55, 0, 1, 0.45])
    }

    func testReduceMotionAndKeyDisposition() {
        let motion = LoomDrawerMotionPlan.named("easeOut", milliseconds: 200)
        XCTAssertEqual(motion.effectiveDuration(reducesMotion: false), 0.2, accuracy: 1e-9)
        XCTAssertEqual(motion.effectiveDuration(reducesMotion: true), 0)

        XCTAssertEqual(LoomDrawerMotionPlan.keyDisposition(isClosing: true, sameWindow: true, keyCode: 53, hasCommand: false), .passThrough)
        XCTAssertEqual(LoomDrawerMotionPlan.keyDisposition(isClosing: false, sameWindow: false, keyCode: 53, hasCommand: false), .passThrough)
        XCTAssertEqual(LoomDrawerMotionPlan.keyDisposition(isClosing: false, sameWindow: true, keyCode: 53, hasCommand: false), .dismiss)
        XCTAssertEqual(LoomDrawerMotionPlan.keyDisposition(isClosing: false, sameWindow: true, keyCode: 12, hasCommand: true), .passThrough)
        XCTAssertEqual(LoomDrawerMotionPlan.keyDisposition(isClosing: false, sameWindow: true, keyCode: 12, hasCommand: false), .swallow)
    }

    func testEachDirectionHasItsOwnCurves() {
        let motion = LoomDrawerMotionPlan(duration: 0.2, enter: .easeOut, exit: .easeIn, scrimEnter: .easeInOut, scrimExit: .linear)
        let enter = motion.curves(entering: true), exit = motion.curves(entering: false)
        XCTAssertEqual([enter.slide, enter.scrim], [.easeOut, .easeInOut])
        XCTAssertEqual([exit.slide, exit.scrim], [.easeIn, .linear])
    }
}
