import Foundation
import LoomCore
import XCTest

final class TextOutsetTests: XCTestCase {
    private func line(ascent: CGFloat, descent: CGFloat, baseline: CGFloat) -> (metrics: LoomLineMetrics, baseline: CGFloat) {
        (LoomLineMetrics(width: 40, trailingWhitespace: 0, ascent: ascent, descent: descent, leading: 0), baseline)
    }

    func testTextThatFitsKeepsTheStandardRoom() {
        XCTAssertEqual(LoomTextOutset.standard, CGSize(width: 2, height: 3))
        XCTAssertEqual(LoomTextOutset.fitting(height: 0, lines: []), LoomTextOutset.standard)
        XCTAssertEqual(LoomTextOutset.fitting(height: 32, lines: [line(ascent: 12, descent: 4, baseline: 12), line(ascent: 12, descent: 4, baseline: 28)]), LoomTextOutset.standard)
        XCTAssertEqual(LoomTextOutset.fitting(height: 16, lines: [line(ascent: 15, descent: 7, baseline: 12)]), LoomTextOutset.standard)
    }

    func testRoomFollowsTheTallerSideOfAnyLine() {
        XCTAssertEqual(LoomTextOutset.fitting(height: 16, lines: [line(ascent: 41.9, descent: 10.6, baseline: 13)]), CGSize(width: 2, height: 29))
        XCTAssertEqual(LoomTextOutset.fitting(height: 14, lines: [line(ascent: 12, descent: 15.2, baseline: 12)]), CGSize(width: 2, height: 14))
        let lines = [line(ascent: 12, descent: 4, baseline: 12), line(ascent: 42, descent: 4, baseline: 28), line(ascent: 12, descent: 11, baseline: 44)]
        XCTAssertEqual(LoomTextOutset.fitting(height: 48, lines: lines), CGSize(width: 2, height: 14))
    }

    func testBackgroundsOfLargeSpansFit() {
        let lines = [line(ascent: 12, descent: 4, baseline: 12)]
        let rect = CGRect(x: 0, y: -10.5, width: 20, height: 40)
        for figure in [LoomBackgroundFigure.rounded(rect, radius: 4), .pill(rect), .block([CGRect(x: 0, y: 0, width: 20, height: 16), rect])] {
            XCTAssertEqual(LoomTextOutset.fitting(height: 16, lines: lines, figures: [figure]), CGSize(width: 2, height: 14))
        }
        XCTAssertEqual(LoomTextOutset.fitting(height: 16, lines: lines, figures: [.rounded(CGRect(x: 0, y: -1, width: 20, height: 18), radius: 4)]), LoomTextOutset.standard)
    }
}
