import Foundation
@testable import LoomUI
import XCTest

final class UnseenMotionTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 1000, width: 200, height: 400)

    private func cell(_ y: CGFloat) -> CGRect { CGRect(x: 0, y: y, width: 40, height: 40) }

    func testACellThatRestsOutsideStaysUnseen() {
        XCTAssertTrue(LoomUnseenMotion.staysOutside(screen, reaching: cell(1400), running: nil, now: { XCTFail("a resting cell is where its model is"); return nil }))
        XCTAssertFalse(LoomUnseenMotion.staysOutside(screen, reaching: cell(1399), running: nil, now: { nil }))
        XCTAssertFalse(LoomUnseenMotion.staysOutside(screen, reaching: cell(900).union(cell(1500)), running: nil, now: { nil }), "it crosses the screen on its way")
    }

    func testARunningMoveCountsFromWhereTheCellIsShown() {
        let keys = ["position", "appear", "appearOpacity"]
        XCTAssertTrue(LoomUnseenMotion.staysOutside(screen, reaching: cell(1500), running: keys, now: { self.cell(1450) }))
        XCTAssertFalse(LoomUnseenMotion.staysOutside(screen, reaching: cell(1500), running: keys, now: { self.cell(1380) }), "it is still on the screen")
        XCTAssertFalse(LoomUnseenMotion.staysOutside(screen, reaching: cell(1500), running: keys, now: { self.cell(900) }), "it still has to cross the screen")
        XCTAssertFalse(LoomUnseenMotion.staysOutside(screen, reaching: cell(1500), running: keys, now: { nil }))
    }

    func testAnUnknownAnimationIsLeftAlone() {
        XCTAssertFalse(LoomUnseenMotion.staysOutside(screen, reaching: cell(1500), running: ["position", "loom.residual.i1"], now: { self.cell(1500) }))
    }

    func testOverlappingCellSkipsReadingRunningAnimations() {
        var readKeys = false
        XCTAssertFalse(LoomUnseenMotion.staysOutside(screen, reaching: cell(1200), running: {
            readKeys = true
            return ["position"]
        }(), now: { nil }))
        XCTAssertFalse(readKeys)
        XCTAssertTrue(LoomUnseenMotion.staysOutside(screen, reaching: cell(1500), running: {
            readKeys = true
            return nil
        }(), now: { nil }))
        XCTAssertTrue(readKeys)
    }

    func testTheScreenCoversWhereTheScrollWasIsAndGlidesTo() {
        let size = CGSize(width: 200, height: 400)
        let before = CGRect(origin: CGPoint(x: 0, y: 1000), size: size)
        XCTAssertEqual(LoomUnseenMotion.shown(from: before, at: CGPoint(x: 0, y: 1000), size: size, ahead: nil), before)
        XCTAssertEqual(LoomUnseenMotion.shown(from: before, at: CGPoint(x: 0, y: 700), size: size, ahead: nil), CGRect(x: 0, y: 700, width: 200, height: 700))
        XCTAssertEqual(LoomUnseenMotion.shown(from: before, at: CGPoint(x: 0, y: 1000), size: size, ahead: 1000...1600), CGRect(x: 0, y: 1000, width: 200, height: 1000))
    }
}
