import XCTest
import LoomCore
@testable import LoomUI

final class PointerTransformsPlanTests: XCTestCase {
    func testColorListCountLimits() {
        XCTAssertFalse(LoomPointerTransformsPlan.validColorListCount(0))
        XCTAssertTrue(LoomPointerTransformsPlan.validColorListCount(1))
        XCTAssertTrue(LoomPointerTransformsPlan.validColorListCount(4096))
        XCTAssertFalse(LoomPointerTransformsPlan.validColorListCount(4097))
    }

    func testOpacityAndBindingRules() {
        XCTAssertNil(LoomPointerTransformsPlan.targetOpacity(hidesWithoutShift: false, shiftVisible: false, styleOpacity: 0.8, currentOpacity: 1.0))
        XCTAssertEqual(LoomPointerTransformsPlan.targetOpacity(hidesWithoutShift: true, shiftVisible: false, styleOpacity: 0.8, currentOpacity: 0.8), 0)
        XCTAssertNil(LoomPointerTransformsPlan.targetOpacity(hidesWithoutShift: true, shiftVisible: false, styleOpacity: 0.8, currentOpacity: 0))
        XCTAssertEqual(LoomPointerTransformsPlan.targetOpacity(hidesWithoutShift: true, shiftVisible: true, styleOpacity: 0.8, currentOpacity: 0), 0.8)
        XCTAssertTrue(LoomPointerTransformsPlan.shouldReuseBinding(sameSpecification: true, sameReference: true))
        XCTAssertFalse(LoomPointerTransformsPlan.shouldReuseBinding(sameSpecification: true, sameReference: false))
        XCTAssertTrue(LoomPointerTransformsPlan.shouldRestoreBackground(hadColors: true))
        XCTAssertFalse(LoomPointerTransformsPlan.shouldRestoreBackground(hadColors: false))
        XCTAssertTrue(LoomPointerTransformsPlan.shouldReplaceBackgroundColor(hasColor: true, hasShader: false, colorsEqual: false))
        var colorCompared = false
        func compareColor() -> Bool {
            colorCompared = true
            return false
        }
        XCTAssertFalse(LoomPointerTransformsPlan.shouldReplaceBackgroundColor(hasColor: true, hasShader: true, colorsEqual: compareColor()))
        XCTAssertFalse(colorCompared)
        XCTAssertFalse(LoomPointerTransformsPlan.shouldReplaceBackgroundColor(hasColor: true, hasShader: false, colorsEqual: true))
    }
}
