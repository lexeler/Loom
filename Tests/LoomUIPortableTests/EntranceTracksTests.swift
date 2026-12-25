@testable import LoomCore
import XCTest
@testable import LoomUI

final class EntranceTracksTests: XCTestCase {
    private typealias Track = LoomEntranceTrack

    private func tracks(_ side: String, curve: LoomCurve? = nil, animation: Double = 0.25) -> [LoomEntranceTrack] {
        LoomEntranceTrack.tracks(LoomTransition(side).enter, duration: 0.4, curve: curve, animation: animation, outside: -90)
    }

    func testASoftViewGrowsOnTheSlowSpringAndFadesOnItsOwnTime() {
        XCTAssertEqual(tracks("softGrow@1.15"), [Track(property: .scale, from: 1.15, to: 1, motion: .spring(.soft, seconds: 0.4)),
                                                Track(property: .opacity, from: 0, to: 1, motion: .timed(0.2, .out))])
        XCTAssertEqual(tracks("nativeSoftGrow").first?.from, 0.1)
        XCTAssertEqual(["softGrow", "nativeSoftGrow", "softGrowHold"].map { tracks($0)[0].holds }, [false, false, true])
    }

    func testAGrowingViewFadesAsLongAsItGrows() {
        let fade = Track(property: .opacity, from: 0, motion: .timed(0.4, .side))
        XCTAssertEqual(tracks("grow"), [Track(property: .scale, from: 0.2, to: 1, motion: .timed(0.4, .side)), fade])
        XCTAssertEqual(tracks("springGrow@0.7"), [Track(property: .scale, from: 0.7, to: 1, motion: .spring(.stiff, seconds: 0.4)), fade])
    }

    func testAFadeTakesTheCurveOfTheSideThenOfTheViewThenOfTheUpdate() {
        let own = LoomCurve(kind: .timing("easeIn"), duration: 0.7, delay: 0.1)
        for name in ["fade", "opacity"] {
            XCTAssertEqual(tracks("\(name)/0.4/linear", curve: own).map(\.motion), [.timed(0.4, .side)])
            XCTAssertEqual(tracks("\(name)/0.4/spring", curve: own).map(\.motion), [.spring(.soft, seconds: 0.4)])
            XCTAssertEqual(tracks(name, curve: own).map(\.motion), [.curve(own)])
            XCTAssertEqual(tracks(name, animation: 0.3).map(\.motion), [.timed(0.3, .plain)])
            XCTAssertEqual(tracks(name, animation: 0).map(\.motion), [.timed(0.2, .plain)])
        }
        let instant = Track.tracks(LoomTransition("fade/0/spring").enter, duration: 0, curve: nil, animation: 0, outside: 0)
        XCTAssertEqual(instant.map(\.motion), [.spring(.soft, seconds: 0.001)])
    }

    func testAFadeWithItsOwnDurationLastsThatLongWhateverTheUpdate() {
        let own = LoomCurve(kind: .timing("easeIn"), duration: 0.7, delay: 0.1)
        for name in ["fade", "opacity"] {
            for animation in [0, 0.25, 1] {
                let side = LoomTransition("\(name)/0.5|\(name)/0.5").enter
                let fade = Track.tracks(side, duration: 0.5, curve: nil, animation: animation, outside: 0)
                XCTAssertEqual(fade, [Track(property: .opacity, from: 0, motion: .timed(0.5, .side))], "\(name) \(animation)")
            }
            XCTAssertEqual(tracks("\(name)/0.4", curve: own).map(\.motion), [.timed(0.4, .side)])
            XCTAssertEqual(tracks("\(name)/0.4").map(\.motion), tracks("\(name)/0.4/easeInOut").map(\.motion))
        }
    }

    func testAPopSettlesByItselfAndABounceInAFixedTime() {
        for name in ["pop", "scale"] { XCTAssertEqual(tracks("\(name)@0.9")[0], Track(property: .scale, from: 0.6, to: 1, motion: .spring(.loose, seconds: nil))) }
        XCTAssertEqual(tracks("bounce")[0], Track(property: .scale, from: 0.1, to: 1, motion: .spring(.stiff, seconds: 0.3)))
        XCTAssertEqual([tracks("pop")[1].motion, tracks("bounce")[1].motion], [.timed(0.2, .plain), .timed(0.2, .out)])
    }

    func testAScaledOrMirroredViewGrowsToItsOwnScale() {
        for (own, name, from) in [(0.5, "grow@0.2", 0.1), (-1, "softGrow@0.1", -0.1), (-2, "pop", -1.2), (0.5, "bounce@0.4", 0.2)] as [(CGFloat, String, CGFloat)] {
            let grow = Track.tracks(LoomTransition(name).enter, duration: 0.4, curve: nil, animation: 0.25, scale: own, outside: 0)[0]
            XCTAssertEqual(grow.from, from, accuracy: 1e-9, name)
            XCTAssertEqual(grow.to, own, name)
        }
        XCTAssertEqual(Track.tracks(LoomTransition("slide").enter, duration: 0.4, curve: nil, animation: 0.25, scale: 0.5, outside: 0)[0].from, 12)
    }

    func testASlideStartsBesideItsPlace() {
        XCTAssertEqual(tracks("slideLeading")[0], Track(property: .x, from: -90, motion: .timed(0.2, .out)))
        XCTAssertEqual(tracks("slide")[0], Track(property: .y, from: 12, motion: .timed(0.25, .out)))
        let frame = CGRect(x: 30, y: 5, width: 60, height: 20)
        XCTAssertEqual(Track.outside(frame, containerWidth: 200, mirrored: false), -90)
        XCTAssertEqual(Track.outside(frame, containerWidth: 200, mirrored: true), 170)
        XCTAssertEqual(Track.outside(frame, containerWidth: nil, mirrored: true), 60)
    }

    private func leaving(_ side: String) -> [LoomEntranceTrack] {
        LoomEntranceTrack.leaving(LoomTransition(side).enter, duration: 0.4, opacity: 0.5, scale: 0.8, own: 2)
    }

    func testAViewShrinksFromTheScaleItHasToItsOwnAndFades() {
        let plain = Track(property: .opacity, from: 0.5, to: 0, motion: .timed(0.4, .side)), soft = Track(property: .opacity, from: 0.5, to: 0, motion: .timed(0.2, .out))
        func scale(to: CGFloat, _ motion: Track.Motion) -> Track { Track(property: .scale, from: 0.8, to: to, motion: motion, holds: true) }
        XCTAssertEqual(leaving("shrink"), [plain, scale(to: 0.4, .timed(0.4, .side))])
        XCTAssertEqual(leaving("springShrink@0.5"), [plain, scale(to: 1, .spring(.stiff, seconds: 0.4))])
        for name in ["softShrink", "nativeSoftShrink"] { XCTAssertEqual(leaving(name), [soft, scale(to: 0.2, .spring(.soft, seconds: 0.4))], name) }
        for name in ["softGrow", "softGrowHold", "nativeSoftGrow"] { XCTAssertEqual(leaving(name), [soft], name) }
        for name in ["fade", "grow", "bounce", ""] { XCTAssertEqual(leaving(name), [plain], name) }
        XCTAssertEqual(leaving("fade/0.4/spring").map(\.motion), [.spring(.soft, seconds: 0.4)])
        XCTAssertEqual(leaving("shrink/0.4/spring").map(\.motion), [.spring(.soft, seconds: 0.4), .timed(0.4, .side)])
    }

    func testAnEdgeSlideFadesOnlyWhenItsNameSaysSo() {
        for side in ["slideLeft", "slideTop/0.4/spring"] {
            XCTAssertEqual(tracks(side), [], side)
            XCTAssertEqual(leaving(side), [], side)
        }
        XCTAssertEqual(tracks("slideLeftFade").map(\.motion), [.timed(0.4, .side)])
        XCTAssertEqual(leaving("slideLeftFade/0.4/spring").map(\.motion), [.timed(0.4, .out)])
    }

    func testASideShiftsByItsSlideAndItsOffset() {
        let size = CGSize(width: 80, height: 30), own = LoomCurve(kind: .timing("easeIn"), duration: 0.7, delay: 0.1)
        func entering(_ side: String) -> [LoomSideShift] { LoomSideShift.entering(LoomTransition(side).enter, size: size, duration: 0.4, curve: own) }
        func leaving(_ side: String) -> LoomSideShift? { LoomSideShift.leaving(LoomTransition(side).enter, size: size, duration: 0.4) }
        let right = LoomSideShift(offset: CGPoint(x: 80, y: 0), motion: .timed(0.4, .side)), up = CGPoint(x: 0, y: -5)
        XCTAssertEqual(entering("slideRight+y-5"), [right, LoomSideShift(offset: up, motion: .curve(own))])
        XCTAssertEqual(entering("fade/0.4+y-5"), [LoomSideShift(offset: up, motion: .timed(0.4, .side))])
        XCTAssertEqual(entering("fade/0.4/spring+y-5"), [LoomSideShift(offset: up, motion: .spring(.soft, seconds: 0.4))])
        XCTAssertEqual(entering("fade+x0"), [])
        XCTAssertEqual(leaving("slideRight+y-5"), right)
        XCTAssertEqual(leaving("slideBottom@12/0.4/spring"), LoomSideShift(offset: CGPoint(x: 0, y: 12), motion: .spring(.soft, seconds: 0.4)))
        XCTAssertEqual(leaving("fade/0.4/spring+y-5"), LoomSideShift(offset: up, motion: .timed(0.4, .side)))
        XCTAssertNil(leaving("fade"))
        XCTAssertEqual(leaving("slideLeft@inf")?.offset, CGPoint(x: -100_000, y: 0))
    }

    private func blurs(_ side: String, limit: CGFloat = 200) throws -> [LoomEntranceTrack?] {
        let both = LoomTransition("\(side)|\(side)")
        return [Track.enteringBlur(both.enter, duration: 0.4, limit: limit, own: 3), Track.leavingBlur(try XCTUnwrap(both.exit), duration: 0.4, limit: limit, shown: 5)]
    }

    func testABlurRunsFromItsSideToTheViewAndFromTheViewToItsSide() throws {
        XCTAssertEqual(try blurs("fade+blur8"), [Track(property: .blur, from: 8, to: 3, motion: .timed(0.4, .side)), Track(property: .blur, from: 5, to: 8, motion: .timed(0.4, .side), holds: true)])
        XCTAssertEqual(try blurs("grow/2/spring+blur8/0.1").map(\.?.motion), [.timed(0.1, .out), .timed(0.1, .out)])
        XCTAssertEqual(try blurs("slideLeft+blur8").map(\.?.from), [8, nil])
        for side in ["fade", "fade+below", "fade+blur0", "fade+blur-4", "fade+blurnan", "fade+blur"] { XCTAssertEqual(try blurs(side), [nil, nil], side) }
    }

    func testABlurStopsAtTheLimitOfItsDocument() throws {
        XCTAssertEqual(LoomTrust.allCases.map(\.blurLimit), [30, 200, 200])
        XCTAssertEqual(LoomTrust.allCases.map { LoomLimits.of($0).blur }, [30, 200, 200])
        for side in ["fade+blur31", "fade+blur1e300", "fade+blurinf"] {
            let both = try blurs(side, limit: 30)
            XCTAssertEqual([both[0]?.from, both[1]?.to], [30, 30], side)
        }
    }

    func testAMotionBecomesOneCurveForEveryRenderer() {
        func progress(_ motion: Track.Motion, _ part: Double) -> Double {
            let curve = motion.curve(side: .named("linear"))
            return curve.progress(at: curve.duration * part)
        }
        XCTAssertEqual(Track.Motion.spring(.loose, seconds: nil).curve(side: .named("linear")).duration, 1.084422, accuracy: 1e-6)
        XCTAssertEqual(Track.Motion.spring(.stiff, seconds: 0.3).curve(side: .named("linear")).duration, 0.3)
        XCTAssertEqual(progress(.spring(.stiff, seconds: 0.3), 0.5), 1.027215, accuracy: 1e-6)
        XCTAssertEqual(progress(.spring(.soft, seconds: 0.3), 0.5), 0.942038, accuracy: 1e-6)
        XCTAssertEqual([progress(.timed(2, .plain), 0.5), progress(.timed(2, .side), 0.25)], [0.5, 0.25])
        XCTAssertEqual(progress(.timed(2, .out), 0.5), 0.684643, accuracy: 1e-6)
        let own = LoomCurve(kind: .timing("easeIn"), duration: 0.7, delay: 0.1)
        XCTAssertEqual(Track.Motion.curve(own).curve(side: .named("linear")), own)
    }

    func testAViewWithoutATransitionFadesOnlyInAnAnimatedUpdate() {
        for name in ["", "unknown"] {
            XCTAssertEqual(tracks(name), [Track(property: .opacity, from: 0, motion: .timed(0.25, .out))])
            XCTAssertEqual(tracks(name, animation: 0), [])
        }
    }
}
