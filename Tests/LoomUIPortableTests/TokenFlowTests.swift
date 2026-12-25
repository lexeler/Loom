import LoomCore
@testable import LoomUI
import XCTest

final class TokenFlowTests: XCTestCase {
    func testAnEmptyFieldKeepsOneRowForTheEditorAndItsPlaceholder() {
        let laid = LoomTokenFlow.layout(widths: [CGFloat](), width: 340)
        XCTAssertTrue(laid.origins.isEmpty)
        XCTAssertEqual(laid.end, CGPoint(x: 5, y: 4))
        XCTAssertEqual(laid.contentHeight, 30)
        let input = LoomTokenFlow.input(at: laid.end, width: 340)
        XCTAssertEqual(input.editor, CGRect(x: 5, y: 7, width: 330, height: 16))
        XCTAssertEqual(input.placeholder, CGPoint(x: 11, y: 7))
    }

    func testTokensWrapWhenTheNextTokenOrTheEditorDoesNotFit() {
        let laid = LoomTokenFlow.layout(widths: [60, 90, 120, 200], width: 340)
        XCTAssertEqual(laid.origins, [CGPoint(x: 5, y: 4), CGPoint(x: 70, y: 4), CGPoint(x: 165, y: 4), CGPoint(x: 5, y: 30)])
        XCTAssertEqual(laid.end, CGPoint(x: 210, y: 30))
        XCTAssertEqual(laid.contentHeight, 56)
        XCTAssertEqual(LoomTokenFlow.layout(widths: [60, 90, 120], width: 340).end, CGPoint(x: 5, y: 30))
    }

    func testTheEditorNeedsAThirdOfANarrowFieldAndEightyPointsOfAWideOne() {
        for (token, width) in [(100, 180), (300, 400)] as [(CGFloat, CGFloat)] {
            XCTAssertEqual(LoomTokenFlow.layout(widths: [token], width: width).contentHeight, 30)
            XCTAssertEqual(LoomTokenFlow.layout(widths: [token], width: width - 1).contentHeight, 56)
        }
    }

    func testMeasuringTheHeightStopsAtTheLimitWithoutChangingTheResult() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<2000 {
            let width = CGFloat.random(in: 60...700, using: &random)
            let widths = (0..<Int.random(in: 0...30, using: &random)).map { _ in CGFloat.random(in: 34...240, using: &random) }
            var measured = 0
            let lazy = widths.lazy.map { width -> CGFloat in
                measured += 1
                return width
            }
            let short = LoomTokenFlow.layout(widths: lazy, width: width, heightOnly: true)
            XCTAssertTrue(short.origins.isEmpty)
            XCTAssertEqual(min(short.contentHeight, 108), min(LoomTokenFlow.layout(widths: widths, width: width).contentHeight, 108))
            XCTAssertLessThanOrEqual(measured, widths.count)
        }
        var measured = 0
        let many = (0..<100).lazy.map { _ -> CGFloat in
            measured += 1
            return 300
        }
        _ = LoomTokenFlow.layout(widths: many, width: 320, heightOnly: true)
        XCTAssertEqual(measured, 4)
    }

    func testTheTitleAndTheClearButtonAreCenteredInTheToken() {
        let token = LoomTokenFlow.token(title: CGSize(width: 40, height: 18), clear: CGSize(width: 13, height: 13))
        XCTAssertEqual(token.size, CGSize(width: 74, height: 22))
        XCTAssertEqual(token.title, CGRect(x: 9, y: 1, width: 40, height: 18))
        XCTAssertEqual(token.clear, CGRect(x: 53, y: 5, width: 13, height: 13))
        let desktop = LoomTokenFlow.token(title: CGSize(width: 40, height: 18), clear: CGSize(width: 13, height: 13), rasterized: false)
        XCTAssertEqual(desktop.size, token.size)
        XCTAssertEqual(desktop.title, CGRect(x: 9, y: 2, width: 40, height: 18))
        XCTAssertEqual(desktop.clear, CGRect(x: 53, y: 4.5, width: 13, height: 13))
    }

    func testTheEditorIsClippedOnlyWhileItIsPartlyScrolledOut() {
        let size = CGSize(width: 200, height: 108)
        XCTAssertNil(LoomTokenFlow.clip(of: CGRect(x: 5, y: 90, width: 190, height: 16), in: size))
        XCTAssertNil(LoomTokenFlow.clip(of: CGRect(x: 5, y: 300, width: 0, height: 16), in: size))
        XCTAssertEqual(LoomTokenFlow.clip(of: CGRect(x: 5, y: 100, width: 190, height: 16), in: size), CGRect(x: 0, y: 0, width: 190, height: 8))
        XCTAssertEqual(LoomTokenFlow.clip(of: CGRect(x: 5, y: -6, width: 190, height: 16), in: size), CGRect(x: 0, y: 6, width: 190, height: 10))
        XCTAssertEqual(LoomTokenFlow.clip(of: CGRect(x: 5, y: 200, width: 190, height: 16), in: size)?.isNull, true)
    }

    func testTheScrollKnobReachesBothEnds() {
        let visible = CGSize(width: 340, height: 108)
        XCTAssertNil(LoomTokenFlow.knob(content: 108, visible: visible, offset: 0))
        XCTAssertEqual(LoomTokenFlow.knob(content: 216, visible: visible, offset: 0), CGRect(x: 331, y: 3, width: 6, height: 51))
        XCTAssertEqual(LoomTokenFlow.knob(content: 216, visible: visible, offset: 108), CGRect(x: 331, y: 162, width: 6, height: 51))
    }
}
