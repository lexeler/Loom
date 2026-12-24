#if LOOM_PORTABLE && !canImport(CoreText)
import Foundation
import LoomCore
@testable import LoomUI
import XCTest

final class AttributeValueTests: XCTestCase {
    func testTouchingRunsWithTheirOwnFontsAndColorsStayApart() {
        for step in 0 ..< 3000 {
            let size = CGFloat(8 + step % 40), text = NSMutableAttributedString(string: "aabb")
            text.addAttributes([.font: LoomFont.systemFont(ofSize: size), .foregroundColor: LoomColor(red: CGFloat(step % 7) / 7, green: 0, blue: 0, alpha: 1)], range: NSRange(location: 0, length: 2))
            text.addAttributes([.font: LoomFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: LoomColor(red: CGFloat(step % 5) / 5, green: 1, blue: 0, alpha: 1)], range: NSRange(location: 2, length: 2))
            var fonts: [LoomFont] = []
            text.enumerateAttribute(.font, in: NSRange(location: 0, length: 4)) { value, _, _ in LoomFont.attribute(value).map { fonts.append($0) } }
            XCTAssertEqual(fonts.map(\.face.weight), [.regular, .bold])
        }
    }

    func testValuesAddedOneByOneStayApart() {
        for step in 0 ..< 3000 {
            let text = NSMutableAttributedString(string: "aabb"), level = CGFloat(step % 9) / 8
            for (start, weight) in [(0, LoomFontWeight.regular), (2, .bold)] {
                let range = NSRange(location: start, length: 2)
                text.addAttribute(.font, value: LoomFont.systemFont(ofSize: CGFloat(8 + step % 40), weight: weight), range: range)
                text.addAttribute(.foregroundColor, value: LoomColor(red: level, green: CGFloat(start), blue: 0, alpha: 1), range: range)
            }
            var runs = 0
            text.enumerateAttributes(in: NSRange(location: 0, length: 4)) { _, _, _ in runs += 1 }
            XCTAssertEqual(runs, 2)
        }
    }

    func testValuesWithoutAnySetBitAreCompared() {
        for color in [LoomColor.black, .white, .clear, LoomColor(red: 0.5, green: 0, blue: 0)] {
            let text = NSMutableAttributedString(string: "aabb")
            text.addAttribute(.foregroundColor, value: LoomColor.clear, range: NSRange(location: 0, length: 2))
            text.addAttribute(.foregroundColor, value: color, range: NSRange(location: 2, length: 2))
            var colors: [LoomColor] = []
            text.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: 4)) { value, _, _ in (value as? LoomColor).map { colors.append($0) } }
            XCTAssertEqual(colors, color == .clear ? [.clear] : [.clear, color])
        }
    }

    func testTouchingRunsWithEqualValuesJoin() {
        let text = NSMutableAttributedString(string: "aabb")
        for start in [0, 2] {
            text.addAttributes([.font: LoomFont.systemFont(ofSize: 13), .foregroundColor: LoomColor(red: 0, green: 0, blue: 1, alpha: 1)], range: NSRange(location: start, length: 2))
        }
        var runs = 0
        text.enumerateAttributes(in: NSRange(location: 0, length: 4)) { _, _, _ in runs += 1 }
        XCTAssertEqual(runs, 1)
        XCTAssertTrue((LoomFont.systemFont(ofSize: 13) as AnyObject) is NSObject)
        XCTAssertTrue((LoomColor.black as AnyObject) is NSObject)
        XCTAssertEqual(Set([LoomColor.black, LoomColor(red: 0, green: 0, blue: 0), .white]).count, 2)
        XCTAssertNotEqual(LoomFont.systemFont(ofSize: 13), .systemFont(ofSize: 14))
    }
}
#endif
