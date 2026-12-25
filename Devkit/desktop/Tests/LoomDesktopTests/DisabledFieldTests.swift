@testable import LoomDesktop
@testable import LoomRenderer
import XCTest

final class DisabledFieldTests: XCTestCase {
    override func setUp() {
        super.setUp()
        prepareDesktopText()
    }

    private func shot(_ text: String, _ modifiers: String, theme: String) throws -> Data {
        let source = "state text = \"\(text)\"\nVStack { TextField(\"Name\", text: $text)\(modifiers).fillWidth() }"
        return try PaintStage(source, CGSize(width: 160, height: 60), theme: theme).shot()
    }

    func testADisabledFieldShowsItsTextAtHalfStrength() throws {
        for theme in ["Day", "Night"] {
            for modifiers in ["", ".secure()", ".lineLimit(3)", ".font(size: 17)"] {
                let disabled = try shot("Hello", modifiers + ".color(\"#ff0000\").disabled(true)", theme: theme)
                XCTAssertEqual(disabled, try shot("Hello", modifiers + ".color(\"#ff0000@0.5\")", theme: theme), "\(theme) \(modifiers)")
            }
        }
    }

    func testThePlaceholderOfADisabledFieldStaysAsItIs() throws {
        XCTAssertEqual(try shot("", ".disabled(true)", theme: "Day"), try shot("", "", theme: "Day"))
    }
}
