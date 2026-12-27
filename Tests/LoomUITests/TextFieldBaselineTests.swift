import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class TextFieldBaselineTests: XCTestCase {
    func testSingleLineFieldBaselinesRespectVerticalMargins() throws {
        let view = try rendered(Self.fixture("field-baseline-margins"), width: 400, height: 100)
        let label = try XCTUnwrap(view.element(id: "label"))
        let labelBaseline = label.frame.minY + (try XCTUnwrap(view.textSystem.firstBaseline(label)))
        for id in ["plain", "balanced", "top", "bottom"] {
            let element = try XCTUnwrap(view.element(id: id))
            let field = try XCTUnwrap(view.textField(for: element))
            XCTAssertEqual(field.frame.minY + field.firstBaselineOffsetFromTop, labelBaseline, accuracy: 0.1, id)
        }
    }
}
