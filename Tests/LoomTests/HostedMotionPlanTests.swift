@testable import LoomCompiler
@testable import LoomCore
import XCTest

final class HostedMotionPlanTests: XCTestCase {
    private let size = CGSize(width: 80, height: 30)

    private func root(_ modifiers: String) throws -> Element {
        let runtime = LoomRuntime(document: try LoomCompiler.compile("VStack { Media(\"clip\").id(\"clip\") }\(modifiers)"))
        return try XCTUnwrap(find("clip", runtime.root)?.parent)
    }

    private func find(_ id: String, _ e: Element) -> Element? { e.style.id == id ? e : e.children.lazy.compactMap { self.find(id, $0) }.first }

    private func enter(_ name: String, _ owner: Element, flipped: Bool = true) -> LoomHostedMotion? {
        LoomHostedMotion(entering: LoomTransition(name).enter, of: owner, size: size, flipped: flipped)
    }

    private func leave(_ name: String, _ owner: Element) throws -> LoomHostedMotion {
        LoomHostedMotion(leaving: try XCTUnwrap(LoomTransition("|" + name).exit), of: owner, size: size, flipped: true)
    }

    func testASlideCoversItsOwnSideOrTheGivenDistance() throws {
        XCTAssertEqual(LoomSlide("slideRight")?.offset(distance: nil, size: size, flipped: true), CGPoint(x: 80, y: 0))
        XCTAssertEqual(LoomSlide("slideBottom")?.offset(distance: nil, size: size, flipped: true), CGPoint(x: 0, y: 30))
        XCTAssertEqual(LoomSlide("slideBottom")?.offset(distance: 12, size: size, flipped: false), CGPoint(x: 0, y: -12))
        XCTAssertEqual(LoomSlide("slideLeftFade")?.offset(distance: -5, size: size, flipped: true).x, 0)
        XCTAssertEqual(LoomSlide("slideTopFade")?.fade, true)
        XCTAssertNil(LoomSlide("slideFade"))
        XCTAssertNil(LoomSlide("Fade"))
    }

    func testASlideFadesOnlyWhenItsNameSaysSo() throws {
        let owner = try root("")
        let plain = try XCTUnwrap(enter("slideRight/0.4/easeIn", owner))
        XCTAssertEqual(plain.slide, .init(offset: CGPoint(x: 80, y: 0), pace: .timing(.named("easeIn"))))
        XCTAssertEqual(plain.duration, 0.4)
        XCTAssertNil(plain.fade)
        XCTAssertNil(plain.scale)
        let springing = try XCTUnwrap(enter("slideRightFade/0.4/spring", owner))
        XCTAssertEqual(springing.slide?.pace, .gentleSpring)
        XCTAssertEqual(springing.fade, .init(duration: 0.4, timing: .named("easeOut")))
        XCTAssertNil(try leave("slideTop", owner).fade)
        XCTAssertEqual(try leave("slideTopFade/0.4/linear", owner).fade, .init(duration: 0.4, timing: .named("linear")))
    }

    func testAViewGrowsFromTheScaleOfItsTransition() throws {
        let owner = try root("")
        let grow = try XCTUnwrap(enter("grow@0.5/0.3/linear", owner))
        XCTAssertEqual(grow.scale, .init(factor: 0.5, pace: .timing(.named("linear")), aroundPivot: false))
        XCTAssertEqual(grow.fade, .init(duration: 0.3, timing: .named("linear")))
        XCTAssertEqual(enter("springGrow", owner)?.scale, .init(factor: 0.2, pace: .bouncySpring, aroundPivot: true))
        let soft = try XCTUnwrap(enter("nativeSoftGrow", owner))
        XCTAssertEqual(soft.scale, .init(factor: 0.1, pace: .gentleSpring, aroundPivot: false))
        XCTAssertEqual(soft.fade, .init(duration: 0.2, timing: .named("easeOut")))
        XCTAssertEqual(soft.duration, 0.3)
    }

    func testAPaceGivesTheCurveThatPlaysIt() {
        typealias Pace = LoomHostedMotion.Pace
        XCTAssertEqual(Pace.timing(.named("easeIn")).curve(over: 0.4), LoomCurve(kind: .timing("easeIn"), duration: 0.4, delay: 0))
        XCTAssertEqual(Pace.timing(.bezier(0.1, 0.2, 0.3, 0.4)).curve(over: 0.4), LoomCurve(kind: .bezier(0.1, 0.2, 0.3, 0.4), duration: 0.4, delay: 0))
        XCTAssertEqual(Pace.gentleSpring.curve(over: 0.4), LoomCurve(kind: .spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5), duration: 0.4, delay: 0))
        guard case let .spring(mass, stiffness, damping, length) = Pace.bouncySpring.curve(over: 0.4).kind else { return XCTFail("no spring") }
        XCTAssertEqual([mass, stiffness, damping], [5, 900, 88])
        XCTAssertGreaterThan(length, 0.5)
        XCTAssertEqual(Pace.bouncySpring.curve(over: 0.4).duration, 0.4)
    }

    func testAnUnknownNameStaysStillOnEntryAndFadesOnExit() throws {
        let owner = try root("")
        for name in ["", "none", "shrink", "softGrow"] { XCTAssertNil(enter(name, owner), name) }
        XCTAssertNil(enter("fade", owner)?.scale)
        for name in ["grow", "fade", "softShrink"] {
            let exit = try leave(name, owner)
            XCTAssertNotNil(exit.fade, name)
            XCTAssertNil(exit.scale, name)
            XCTAssertNil(exit.slide, name)
        }
        XCTAssertEqual(try leave("shrink@0.7", owner).scale?.factor, 0.7)
        XCTAssertEqual(try leave("springShrink", owner).scale, .init(factor: 0.2, pace: .bouncySpring, aroundPivot: false))
        XCTAssertEqual(try leave("nativeSoftShrink", owner).fade, LoomHostedMotion.softFade)
    }

    func testTheNearestViewWithBothSidesOwnsTheMotion() throws {
        let owner = try root(".transition(\"grow|shrink\").animation(duration: 0.6, curve: \"easeIn\")")
        let clip = try XCTUnwrap(find("clip", owner))
        XCTAssertTrue(LoomHostedMotion.owner(of: clip) === owner)
        XCTAssertNil(LoomHostedMotion.owner(of: try XCTUnwrap(find("clip", try root(".transition(\"grow\")")))))
        XCTAssertEqual(LoomHostedMotion.moveCurve(of: owner)?.duration, 0.6)
        XCTAssertNil(LoomHostedMotion.moveCurve(of: clip))
        XCTAssertEqual(enter("fade", owner)?.fade, .init(duration: 0.6, timing: .named("easeIn")))
    }

    func testTheCenterIsMeasuredFromTheAnchor() {
        XCTAssertEqual(LoomHostedMotion.center(of: size, anchor: CGPoint(x: 0.5, y: 0.5)), .zero)
        XCTAssertEqual(LoomHostedMotion.center(of: size, anchor: .zero), CGPoint(x: 40, y: 15))
        XCTAssertEqual(LoomHostedMotion.center(of: size, anchor: CGPoint(x: 0.5, y: 0), pivot: CGPoint(x: 80, y: 30)), CGPoint(x: 40, y: 30))
    }
}
