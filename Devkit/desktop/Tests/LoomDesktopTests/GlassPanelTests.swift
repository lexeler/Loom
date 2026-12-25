@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class GlassPanelTests: XCTestCase {
    private func panel(_ fields: [String: Value], theme: String = "Day", corner: Double = 0) throws -> GlassPanel {
        GlassPanel(.record(["material": .string("glass")].merging(fields) { $1 }), try Palette(file: nil, name: theme), corner: corner)
    }

    private func shot(_ modifiers: String, glass: GlassBackend = .flat) throws -> Data {
        GlassSetting.requested = glass
        defer { GlassSetting.requested = nil }
        let source = "ZStack { ZStack {}.frame(width: 80, height: 50)\(modifiers) }.fillWidth().fillHeight().background(\"#3388ff\")"
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 120, height: 90), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["panel.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testCornersComeFromTheGlassThenTheViewThenTheDefault() throws {
        XCTAssertEqual(try shot(".glass()"), try shot(".glass(radius: 16)"))
        XCTAssertNotEqual(try shot(".glass()"), try shot(".glass(radius: 0)"))
        XCTAssertEqual(try shot(".cornerRadius(8).glass()"), try shot(".glass(radius: 8)"))
        XCTAssertEqual(try shot(".cornerRadius(8).glass(radius: 20)"), try shot(".glass(radius: 20)"))
        let own = Radii(3), size = CGSize(width: 40, height: 20)
        XCTAssertEqual(try panel([:]).radii(own, in: size), own)
        XCTAssertEqual(try panel([:]).radii(Radii(), in: size), Radii(10))
        XCTAssertEqual(try panel(["radius": .int(6)]).radii(own, in: size), Radii(6))
    }

    func testACustomTintKeepsItsOwnAlpha() throws {
        let red = Value.string("#ff0000")
        XCTAssertEqual(try panel(["tint": red, "tintAlpha": .double(0.5)]).fill, Ink(1, 0.5, 0.5, 0.97))
        XCTAssertEqual(try panel(["tint": red, "tintAlpha": .double(0.5), "customTint": .bool(true)]).fill, Ink(1, 0, 0, 0.97))
        XCTAssertEqual(try panel(["tint": .list([.double(2), .double(.nan), .double(0)])]).fill, Ink(1, 0, 0, 0.97))
        XCTAssertEqual(try panel(["tintAlpha": .double(9)], theme: "Night").fill, try Palette(file: nil, name: "Night").ink(.token("card"), "card").opaque(0.94))
    }

    func testAForcedBlurIsNoLensAndAnOpaqueTintCoversIt() throws {
        let forced: [String: Value] = ["material": "glass", "forceBlur": true]
        XCTAssertFalse(GlassLook.isGlass(.record(LoomRecord(forced))))
        XCTAssertEqual(try panel(forced).frost.blur, 30)
        XCTAssertEqual(try panel(forced.merging(["tint": "#ff0000"]) { $1 }).frost.tint.a, 0)
        let red = ".glass(radius: 0, tint: \"#ff0000\", customTint: true, forceBlur: true, shadow: false, border: false)"
        XCTAssertEqual(try shot(red), try shot(".background(\"#ff0000\")"))
        XCTAssertEqual(try shot(red, glass: .gpui), try shot(".background(\"#ff0000\")", glass: .gpui))
        XCTAssertNotEqual(try shot(".glass(radius: 0, forceBlur: true)", glass: .gpui), try shot(".glass(radius: 0)", glass: .gpui))
    }

    func testNullLeavesTheShadowAndTheBorderOn() throws {
        XCTAssertTrue(try panel(["shadow": .null, "border": .null]).spec.shadow)
        XCTAssertNotNil(try panel(["border": .null]).line)
        XCTAssertNil(try panel(["border": .bool(false)]).line)
        XCTAssertNotEqual(try shot(".glass(shadow: false)"), try shot(".glass()"))
    }

    func testChromeFollowsTheBackgroundOfTheTheme() throws {
        var night = try Palette(file: nil, name: "Night")
        night.apply(tokens: [.record(["background": .string("#ffffff")])])
        let chrome = GlassPanel(["material": "glass", "appearance": "chrome"], night), light = GlassPanel(["material": "glass", "appearance": "light"], night)
        XCTAssertEqual(chrome.fill, light.fill)
        XCTAssertNotEqual(chrome.fill, GlassPanel(["material": "glass"], night).fill)
    }
}
