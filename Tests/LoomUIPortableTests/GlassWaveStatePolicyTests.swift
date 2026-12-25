import XCTest
@testable import LoomUI

final class GlassWaveStatePolicyTests: XCTestCase {
    func testModeAndGlassGates() {
        XCTAssertEqual(GlassWaveStatePolicy.mode(flat: true, hasBackdrop: true), .flat)
        XCTAssertEqual(GlassWaveStatePolicy.mode(flat: false, hasBackdrop: true), .glass)
        XCTAssertEqual(GlassWaveStatePolicy.mode(flat: false, hasBackdrop: false), .plain)
        XCTAssertTrue(GlassWaveStatePolicy.wantsGlass(available: true, enabled: true, flat: false))
        XCTAssertFalse(GlassWaveStatePolicy.wantsGlass(available: true, enabled: true, flat: true))
        var enabledEvaluations = 0
        XCTAssertFalse(GlassWaveStatePolicy.wantsGlass(available: false, enabled: { enabledEvaluations += 1; return true }(), flat: false))
        XCTAssertEqual(enabledEvaluations, 0)
    }

    func testMaskAndRedraw() {
        XCTAssertTrue(GlassWaveStatePolicy.usesMask(hasDisc: false))
        XCTAssertFalse(GlassWaveStatePolicy.usesMask(hasDisc: true))
        XCTAssertTrue(GlassWaveStatePolicy.shouldRedraw(changed: false, recolored: true))
    }

    func testComponents() {
        XCTAssertEqual(GlassWaveStatePolicy.components([1, 2, 3, 4, 5]), [1, 2, 3, 4])
        XCTAssertEqual(GlassWaveStatePolicy.components([1, 2]), [1, 1, 1, 2])
        XCTAssertEqual(GlassWaveStatePolicy.components([]), [0, 0, 0, 0])
        XCTAssertEqual(GlassWaveStatePolicy.components([1, 2, 3]), [0, 0, 0, 0])
    }
}
