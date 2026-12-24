import XCTest
@testable import LoomCore
#if canImport(AppKit)
import AppKit
#endif

final class FieldLineTests: XCTestCase {
    func testTheHeightOfAFieldCountsWholeLines() {
        XCTAssertEqual((1...4).map { LoomFieldLine.fieldHeight(lines: $0, advance: 16) }, [28, 44, 60, 76])
        XCTAssertEqual(LoomFieldLine.fieldHeight(lines: 1, advance: 13), 28)
        let line = LoomFieldLine(ascent: 14.502, descent: 3.164)
        XCTAssertEqual([line.baseline, line.height, line.advance, line.rounding], [15, 19, 18, 1])
    }

    #if canImport(AppKit)
    func testTheLineIsTheOneAppKitUses() throws {
        for size in 9...23 {
            let font = NSFont.systemFont(ofSize: CGFloat(size)), line = LoomFieldLine(ascent: CTFontGetAscent(font), descent: CTFontGetDescent(font))
            let field = NSTextField(string: "Hg")
            field.isBordered = false
            field.font = font
            XCTAssertEqual(line.advance, NSLayoutManager().defaultLineHeight(for: font), "\(size)")
            XCTAssertEqual(line.baseline, NSLayoutManager().defaultBaselineOffset(for: font), "\(size)")
            XCTAssertEqual(line.height, field.intrinsicContentSize.height, "\(size)")
        }
    }
    #endif
}
