import LoomCore
import XCTest
@testable import LoomUI

final class SideMotionTests: XCTestCase {
    private let own = LoomCurve(kind: .timing("easeOut"), duration: 0.25, delay: 0)

    private func motion(_ side: String, animation: Double = 0.25, curve: LoomCurve?) -> LoomSideMotion {
        LoomSideMotion(LoomTransition(side).enter, animation: animation, curve: curve)
    }

    func testASideWithoutADurationMovesLikeItsView() {
        XCTAssertEqual(motion("fade", curve: own).duration, 0.25)
        XCTAssertEqual(motion("fade", curve: own).timing, .named("easeOut"))
        XCTAssertEqual(motion("fade", curve: LoomCurve(kind: .bezier(0.5, 0, 0.25, 1), duration: 1, delay: 0)).timing, .bezier(0.5, 0, 0.25, 1))
        XCTAssertEqual(motion("fade", curve: .spring(response: 0.3, bounce: 0.2)).timing, .named("easeInOut"))
        XCTAssertEqual(motion("fade", animation: 0, curve: nil).duration, 0.2)
        XCTAssertEqual(motion("fade", animation: 0, curve: nil).timing, .named("easeInOut"))
    }

    func testASideWithADurationLeavesTheCurveOfItsView() {
        let timed = motion("fade/0.4", curve: own)
        XCTAssertEqual(timed.duration, 0.4)
        XCTAssertEqual(timed.timing, .named("easeInOut"))
        XCTAssertEqual(motion("softGrow/0.4", curve: own).duration, 0.4)
    }

    func testTheCurveOfTheSideComesFirst() {
        for name in ["linear", "easeIn", "easeOut", "easeInOut"] {
            XCTAssertEqual(motion("fade/0.4/\(name)", curve: own).timing, .named(name))
            XCTAssertEqual(motion("fade//\(name)", curve: own).timing, .named(name))
        }
        XCTAssertEqual(motion("fade/0.4/easeOutCirc", curve: own).timing, .bezier(0, 0.55, 0.45, 1))
        XCTAssertEqual(motion("fade/0.4/spring", curve: own).timing, .named("easeInOut"))
        XCTAssertEqual(motion("fade//spring", curve: own).timing, .named("easeOut"))
    }

    func testSoftSidesTakeTheirOwnTime() {
        for name in ["softGrow", "softGrowHold", "softShrink", "nativeSoftGrow", "nativeSoftShrink"] {
            XCTAssertEqual(motion(name, curve: own).duration, 0.3, name)
            XCTAssertEqual(motion(name, curve: own).timing, .named("easeOut"), name)
        }
        for name in ["grow", "shrink", "springGrow", "fade", ""] { XCTAssertEqual(motion(name, curve: own).duration, 0.25, name) }
    }
}
