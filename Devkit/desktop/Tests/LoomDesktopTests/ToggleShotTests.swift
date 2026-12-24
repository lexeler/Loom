@testable import LoomDesktop
import LoomCompiler
import XCTest

final class ToggleShotTests: XCTestCase {
    private func shot(_ body: String) throws -> Data {
        let screen = try Screen(document: LoomCompiler.compile(body), title: "", size: CGSize(width: 60, height: 40), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["toggle.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testADisabledToggleTakesItsDisabledTint() throws {
        let toggle = "Toggle(value: true).disabled(true).tint(.green).offTint(.orange)"
        let red = try shot(toggle + ".disabledTint(.red)")
        XCTAssertEqual(red, try shot("Toggle(value: true).disabled(true).tint(.blue).disabledTint(.red)"))
        XCTAssertNotEqual(red, try shot(toggle + ".disabledTint(.blue)"))
        XCTAssertNotEqual(red, try shot("Toggle(value: true).tint(.red)"))
        XCTAssertEqual(try shot(toggle), try shot(toggle + ".disabledTint(.track)"))
        XCTAssertNotEqual(try shot(toggle), try shot("Toggle(value: false).disabled(true)"))
    }

    func testPaddingLiesAroundAWholeToggle() throws {
        for on in [true, false] {
            let toggle = "Toggle(value: \(on))", whole = try shot("ZStack { \(toggle) }"), cut = try shot("ZStack { \(toggle).clip() }")
            XCTAssertEqual(try shot("ZStack { \(toggle).padding(8) }"), whole, "\(on)")
            for modifiers in [".padding(8)", ".padding(8).cornerRadius(8)", ".padding(8).frame(width: 60, height: 40)"] {
                XCTAssertEqual(try shot("ZStack { \(toggle)\(modifiers).clip() }"), cut, "\(on) \(modifiers)")
            }
        }
    }
}
