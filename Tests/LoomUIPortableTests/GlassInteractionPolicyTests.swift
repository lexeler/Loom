import LoomCore
@testable import LoomUI
import XCTest

final class GlassInteractionPolicyTests: XCTestCase {
    func testScanOrderAndLiftSprings() {
        typealias Scan = LoomGlassPlacementScanPolicy
        XCTAssertEqual(Scan.scanCandidate(isAdditive: false, installed: nil, mayMove: true, passStart: 2, joining: false, outerSpeed: 1, geometrySpeed: 1), .abort)
        XCTAssertEqual(Scan.scanCandidate(isAdditive: false, installed: 1, mayMove: true, passStart: 2, joining: false, outerSpeed: 2, geometrySpeed: 1), .skip)
        XCTAssertEqual(Scan.scanCandidate(isAdditive: false, installed: 2, mayMove: true, passStart: 2, joining: false, outerSpeed: 1, geometrySpeed: 1), .evaluate(justInstalled: true))
        XCTAssertTrue(Scan.shouldSampleFromRest(justInstalled: false, now: 2, motionStart: 2))
        XCTAssertFalse(Scan.isEligibleBasicAnimation(isAdditive: false, outerSpeed: 1, geometrySpeed: 1,
                                                   outerAutoreverses: false, geometryAutoreverses: false,
                                                   outerRepeatCount: 0, geometryRepeatCount: 0,
                                                   outerRepeatDuration: 0, geometryRepeatDuration: 1))
        let on = LoomGlassPressSpringParameters.liftOn
        XCTAssertEqual(on.mass, 1.36)
        XCTAssertEqual(on.stiffness, 568)
        XCTAssertEqual(on.damping, 39.7)
        let off = LoomGlassPressSpringParameters.liftOff
        XCTAssertEqual(off.mass, 2)
        XCTAssertEqual(off.stiffness, 460)
        XCTAssertEqual(off.damping, 21.8)
    }

    func testPressRoutingAndRelease() {
        let size = CGSize(width: 40, height: 40)
        func action(external: Bool = false, layer: Bool = true, tracking: Bool = true, metal: Bool = true) -> LoomGlassTouchAction {
            LoomGlassTouchPolicy.decide(start: .zero, point: .zero, tracking: tracking, animated: true, hasExternal: external,
                                        hasLayer: layer, metalUsable: metal, hasMetalGlass: true, isInteractive: true,
                                        elementSize: size, layerSize: CGSize(width: 80, height: 80))
        }
        XCTAssertEqual(action(external: true), .external(.init(scaleX: 1.1, scaleY: 1.1, tx: 0, ty: 0), .liftOn))
        XCTAssertEqual(action(layer: false, tracking: false), .missingLayer(release: true))
        XCTAssertEqual(action(), .metal)
        XCTAssertEqual(action(metal: false), .apply(.init(scaleX: 1.05, scaleY: 1.05, tx: 0, ty: 0), .liftOn))
        XCTAssertEqual(action(tracking: false, metal: false), .apply(nil, .liftOff))
        XCTAssertTrue(LoomGlassTouchPolicy.shouldSkipFollowPress(hasSpring: false, transformsEqual: true))
        XCTAssertFalse(LoomGlassTouchPolicy.shouldAnimatePress(hasSpring: true, transformsEqual: true))
    }
}
