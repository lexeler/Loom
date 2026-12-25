import Foundation
import LoomCore
import LoomUI
import XCTest

final class ColorAttributeTests: XCTestCase {
    func testOnlyAColorIsReadAsAColor() {
        let key = NSAttributedString.Key("ink")
        let color = LoomColor(red: 0.25, green: 0.5, blue: 0.75, alpha: 0.5)
        let others: [Any] = [LoomFont.systemFont(ofSize: 13), NSNumber(value: 1), "red"]
        let text = NSMutableAttributedString(string: "abcde", attributes: [:])
        text.addAttribute(key, value: color, range: NSRange(location: 0, length: 1))
        for (index, other) in others.enumerated() {
            text.addAttribute(key, value: other, range: NSRange(location: index + 1, length: 1))
        }
        XCTAssertEqual(LoomColor.attribute(text.attribute(key, at: 0, effectiveRange: nil))?.components, [0.25, 0.5, 0.75, 0.5])
        for index in 1..<5 { XCTAssertNil(LoomColor.attribute(text.attribute(key, at: index, effectiveRange: nil))) }
    }

    func testAGrayColorHasTheSameShadeOnEverySystem() throws {
        for (gray, shade) in [(CGFloat(0), 0.0), (0.07, 0.0886), (0.38, 0.4556), (0.68, 0.735), (0.96, 0.968), (1, 1)] {
            let parts = try XCTUnwrap(LoomTheme.srgbComponents(LoomColor(gray: gray, alpha: 0.25)))
            XCTAssertEqual(parts.count, 4)
            for part in parts.prefix(3) { XCTAssertEqual(part, shade, accuracy: 0.001) }
            XCTAssertEqual(parts[3], 0.25)
        }
    }
}
