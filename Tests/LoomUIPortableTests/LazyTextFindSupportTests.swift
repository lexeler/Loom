import XCTest
import LoomCore
@testable import LoomUI

final class LazyTextFindSupportTests: XCTestCase {
    func testSupportsKindHandlesScrollMediaAndUnsupportedKinds() {
        XCTAssertTrue(LoomLazyTextFindSupport.supportsKind(.list, isPager: false, width: nil, height: nil))
        XCTAssertTrue(LoomLazyTextFindSupport.supportsKind(.hlist, isPager: true, width: nil, height: nil))
        XCTAssertTrue(LoomLazyTextFindSupport.supportsKind(.hscroll, isPager: false, width: nil, height: nil))
        XCTAssertFalse(LoomLazyTextFindSupport.supportsKind(.hscroll, isPager: true, width: nil, height: nil))
        XCTAssertTrue(LoomLazyTextFindSupport.supportsKind(.image, isPager: false, width: 120, height: 80))
        XCTAssertFalse(LoomLazyTextFindSupport.supportsKind(.image, isPager: false, width: nil, height: 80))
        XCTAssertFalse(LoomLazyTextFindSupport.supportsKind(.media, isPager: false, width: .infinity, height: 80))
        XCTAssertFalse(LoomLazyTextFindSupport.supportsKind(.media, isPager: false, width: 40, height: .nan))
        XCTAssertFalse(LoomLazyTextFindSupport.supportsKind(.scroll, isPager: false, width: nil, height: nil))
        XCTAssertFalse(LoomLazyTextFindSupport.supportsKind(.toggle, isPager: false, width: nil, height: nil))
    }

    func testSupportsStyleRequiresAllFlagsClean() {
        for (secretTextEmpty, hasEffects, hasKeyframes) in [(true, false, false), (false, false, false), (true, true, false), (true, false, true)] {
            XCTAssertEqual(LoomLazyTextFindSupport.supportsStyle(secretTextEmpty: secretTextEmpty, counterEmpty: true, rollIsNull: true, hasNonShapeEffects: hasEffects,
                                                                 hasKeyframes: hasKeyframes, aboveNatives: false, belowNatives: false), secretTextEmpty && !hasEffects && !hasKeyframes)
        }
    }
}
