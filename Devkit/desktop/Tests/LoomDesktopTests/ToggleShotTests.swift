@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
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

    func testTheKnobAndItsShadowAreThoseOfLoomUI() throws {
        func drawn(_ track: String, x: Int, knob: String = "#ffffff", shadow: Double = 0.12) throws -> Data {
            let bar = "Rect().background(\(track)).cornerRadius(10).frame(width: 44, height: 20).offset(x: 0, y: 2)"
            let shade = ".shadow(color: \"#000000\", opacity: \(shadow), radius: 0.5, x: 0, y: 0.5)"
            let thumb = "Rect().background(\"\(knob)\").cornerRadius(8).frame(width: 26, height: 16)\(shade).offset(x: \(x), y: 4)"
            return try shot("ZStack(alignment: .topLeading) { \(bar); \(thumb) }")
        }
        func toggle(_ on: Bool, _ modifiers: String = "") throws -> Data { try shot("ZStack(alignment: .topLeading) { Toggle(value: \(on))\(modifiers).frame(width: 44, height: 24) }") }
        XCTAssertEqual(try toggle(false), try drawn(".track", x: 2))
        XCTAssertEqual(try toggle(true, ".tint(.red)"), try drawn(".red", x: 16))
        XCTAssertEqual(try toggle(false, ".disabled(true)"), try drawn(".track", x: 2, knob: "#ffffff99", shadow: 0.072))
    }

    func testTheTrackFollowsTheTokensOfTheDocument() throws {
        let toggle = "Toggle(value: false)"
        XCTAssertEqual(try shot("meta tokens = [\"track\": \"red\"]\n" + toggle), try shot(toggle + ".offTint(.red)"))
    }

    func testAThemeKeepsItsOwnColorOfAToggleThatIsOff() throws {
        let red = Ink(rgb: 0xff0000), gray = Ink(rgb: 0x999999), tokens: [Value?] = [.record(["track": "#ff0000"])]
        var plain = try Palette(file: nil, name: "Day")
        plain.apply(tokens: tokens)
        XCTAssertEqual(plain.colors["toggleOff"], red)
        var skinned = try Palette(file: nil, name: "Day")
        skinned.adopt(["toggleOff": gray], fonts: [:])
        skinned.apply(tokens: tokens)
        XCTAssertEqual(skinned.colors["toggleOff"], gray)
        XCTAssertEqual(skinned.colors["track"], red)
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
