import XCTest
@testable import LoomCore
@testable import LoomUI

final class GlassSegmentsLayoutTests: XCTestCase {
    func testIconsExtentAndItemSize() {
        XCTAssertEqual(LoomSegmentsGeometry.iconsExtent(0), 0)
        XCTAssertEqual(LoomSegmentsGeometry.iconsExtent(2), 39)
        XCTAssertEqual(LoomSegmentsGeometry.iconX(textWidth: 40, index: 1), 61)
        XCTAssertEqual(LoomSegmentsGeometry.itemSize(text: CGSize(width: 40, height: 14), iconCount: 0), CGSize(width: 40, height: 14))
        XCTAssertEqual(LoomSegmentsGeometry.itemSize(text: CGSize(width: 40, height: 14), iconCount: 1), CGSize(width: 60, height: 18))
    }

    func testOverlappingFramesAndNearestSlot() {
        let frames = LoomSegmentsGeometry.overlappingFrames(labelWidths: [20, 30], height: 32)
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(frames[0], CGRect(x: 0, y: 0, width: 44, height: 32))
        XCTAssertEqual(frames[1], CGRect(x: 36, y: 0, width: 54, height: 32))
        XCTAssertEqual(LoomSegmentsGeometry.nearestSlot(to: 10, frames: frames), 0)
        XCTAssertEqual(LoomSegmentsGeometry.nearestSlot(to: 60, frames: frames), 1)
    }

    func testContentSizeKeepsAMinimumUnlessTheControlFitsItsTitles() {
        func width(_ labels: [CGFloat], fits: Bool = false, in width: CGFloat = .infinity) -> CGFloat? {
            LoomSegmentsGeometry.contentSize(labelWidths: labels, fits: fits, compact: false, maxWidth: width)?.width
        }
        XCTAssertNil(width([20, 30]))
        XCTAssertEqual(width([20, 30], fits: true), 120)
        XCTAssertEqual(width([99.5, 60]), 230)
        XCTAssertEqual(width([99.5, 60], in: 200), 200)
        XCTAssertEqual(width([99.5, 60], in: 100), 142)
        XCTAssertEqual(width([99.5, 60], fits: true, in: 100), 100)
        XCTAssertEqual(LoomSegmentsGeometry.contentSize(labelWidths: [90, 90], fits: false, compact: true, maxWidth: .infinity)?.height, 30)
    }

    func testSlotWidthsSelectionAndPosition() {
        XCTAssertEqual(LoomSegmentsGeometry.slotWidths(itemWidths: [], availableWidth: 100, paddingAllowance: 10), [])
        XCTAssertNil(LoomSegmentsGeometry.slotWidths(itemWidths: [80, 80], availableWidth: 100, paddingAllowance: 10))
        let fitted = LoomSegmentsGeometry.slotWidths(itemWidths: [40, 20], availableWidth: 100, paddingAllowance: 10)
        XCTAssertEqual(fitted, [50, 50])

        let slots = [CGRect(x: 0, y: 0, width: 40, height: 30), CGRect(x: 40, y: 0, width: 60, height: 30)]
        XCTAssertEqual(LoomSegmentsGeometry.selectionFrame(at: 0.5, slots: slots), CGRect(x: 20, y: 0, width: 50, height: 30))
        XCTAssertEqual(LoomSegmentsGeometry.position(forCenterX: 45, slots: slots), 0.5, accuracy: 0.0001)
    }

    func testGlassBackdropAndTint() {
        XCTAssertFalse(LoomSegmentsGeometry.isTinted(.record([:])))
        XCTAssertFalse(LoomSegmentsGeometry.isTinted(.record(["tint": .null])))
        XCTAssertTrue(LoomSegmentsGeometry.isTinted(.record(["tint": .string("accent")])))
        let wrapped = LoomSegmentsGeometry.glass(.record(["tint": .string("accent")]))
        guard case let .record(fields) = wrapped else { return XCTFail() }
        XCTAssertEqual(fields["material"]?.asString, "glass")
        XCTAssertEqual(fields["radius"]?.asInt, 999)
    }

    func testCompactStyleSlotWidths() {
        let style = LoomCompactSegmentStyle(height: 30, fontSize: 13, minimumSlotWidth: 50, titleInset: 8, selectionInset: 2, springDuration: 0.25, track: .token("bg"), selection: .token("sel"), inactiveText: .token("fg"))
        XCTAssertEqual(style.slotWidths([CGSize(width: 10, height: 14), CGSize(width: 40.2, height: 14)]), [50, 57])
    }
}
