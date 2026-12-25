import XCTest
import LoomCore
import LoomGeometry
@testable import LoomUI

final class GlassWaveRuntimePlanTests: XCTestCase {
    func testMaskAndAnimationDecisions() {
        XCTAssertEqual(LoomGlassWaveRuntimePlan.sourceName, "loom.glassWave.displacement")
        XCTAssertEqual(LoomGlassWaveRuntimePlan.colorDuration, 0.3)
        XCTAssertEqual(LoomGlassWaveRuntimePlan.barAlphas, [0.35, 0.55, 1])
        XCTAssertEqual(LoomGlassWaveRuntimePlan.discAlphas, [0.15, 0.3, 1])
        XCTAssertEqual(LoomGlassWaveRuntimePlan.colorProgress(elapsed: -0.1), 0)
        XCTAssertEqual(LoomGlassWaveRuntimePlan.colorProgress(elapsed: 0.15), 0.5, accuracy: 1e-12)
        XCTAssertEqual(LoomGlassWaveRuntimePlan.colorProgress(elapsed: 1.0), 1)
        XCTAssertEqual([0.01, 1, 0, -1].map(LoomGlassWaveRuntimePlan.step), [0.01, 0.05, 1.0 / 60, 1.0 / 60])
        XCTAssertTrue(LoomGlassWaveRuntimePlan.shouldFadePalette(hadPalette: true, visible: true, reducesMotion: false, hasDriver: true, hadShown: true))
        XCTAssertFalse(LoomGlassWaveRuntimePlan.shouldFadePalette(hadPalette: true, visible: true, reducesMotion: true, hasDriver: true, hadShown: true))
        XCTAssertFalse(LoomGlassWaveRuntimePlan.shouldAnimateWave(isFlat: true, reducesMotion: false, discSettled: false, specAnimated: true, appActive: true))
        XCTAssertTrue(LoomGlassWaveRuntimePlan.shouldAnimateWave(isFlat: false, reducesMotion: false, discSettled: false, specAnimated: false, appActive: false))
        XCTAssertFalse(LoomGlassWaveRuntimePlan.shouldAnimateWave(isFlat: false, reducesMotion: false, discSettled: true, specAnimated: true, appActive: true))
        XCTAssertTrue(LoomGlassWaveRuntimePlan.shouldAnimateWave(isFlat: false, reducesMotion: false, discSettled: nil, specAnimated: true, appActive: true))
        XCTAssertFalse(LoomGlassWaveRuntimePlan.shouldAnimateWave(isFlat: false, reducesMotion: false, discSettled: nil, specAnimated: true, appActive: false))
    }
}
