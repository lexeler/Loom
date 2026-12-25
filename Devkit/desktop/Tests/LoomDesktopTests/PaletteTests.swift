@testable import LoomDesktop
import LoomCore
import XCTest
#if os(macOS)
import AppKit
#endif

final class PaletteTests: XCTestCase {
    private func packed(_ text: String) throws -> UInt32? {
        try Palette(file: nil, name: "Day").ink(ColorRef(string: text))?.packed
    }

    #if os(macOS)
    func testSystemColoursAreThoseOfTheMac() throws {
        for (theme, name) in [("Day", NSAppearance.Name.aqua), ("Night", .darkAqua)] {
            let palette = try Palette(file: nil, name: theme)
            for (token, color) in [("systemBlue", NSColor.systemBlue), ("systemTeal", .systemTeal), ("systemOrange", .systemOrange), ("systemYellow", .systemYellow)] {
                var shown: NSColor?
                try XCTUnwrap(NSAppearance(named: name)).performAsCurrentDrawingAppearance { shown = color.usingColorSpace(.sRGB) }
                let rgb = try XCTUnwrap(shown), ink = Ink(Double(rgb.redComponent), Double(rgb.greenComponent), Double(rgb.blueComponent))
                XCTAssertEqual(palette.ink(.token(token))?.packed, ink.packed, "\(token) in \(theme)")
            }
        }
    }

    func testAThemeFileReplacesASystemColour() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(##"{"Mine": {"colors": {"systemOrange": "#102030"}, "fonts": {}, "isDark": false}}"##.utf8).write(to: file)
        XCTAssertEqual(try Palette(file: file, name: "Mine").ink(.token("systemOrange"))?.packed, 0x1020_30ff)
    }
    #endif

    func testShadesScaleTheBrightnessOfTheirToken() throws {
        XCTAssertEqual(try packed("red.darker"), 0xd932_29ff)
        XCTAssertEqual(try packed("red*0.85"), 0xd932_29ff)
        XCTAssertEqual(try packed("white.lighter"), 0xffff_ffff)
        XCTAssertNil(try packed("nope.darker"))
    }

    func testAMixWithAFadedColourKeepsTheStrongerInk() throws {
        XCTAssertEqual(try packed("accent+clear~0.5"), 0x2481_cc80)
        XCTAssertEqual(try packed("black+white@0.5~0.5"), 0x5555_55bf)
        XCTAssertEqual(try packed("black+white~0.5"), 0x8080_80ff)
    }

    func testAnHSBMixTakesTheShorterHueArc() throws {
        XCTAssertEqual(try packed("mixhsb(red,blue,0.5)"), 0xda45_ffff)
    }

    func testColoursBlendInTheGenericRGBSpaceOfMacOS() throws {
        XCTAssertEqual(try packed("mix(red,blue,0.25)"), 0xcd48_6fff)
        XCTAssertEqual(try packed("mix(black,white,0.5)"), 0x9292_92ff)
        XCTAssertEqual(try packed("mix(white,white,0.5)"), 0xffff_ffff)
        XCTAssertNil(try packed("mix(red,nope,0.5)"))
    }

    func testTokensResolveAgainstTheThemeAndLaterLayersWin() throws {
        var palette = try Palette(file: nil, name: "Day")
        palette.apply(tokens: [.record(LoomRecord(["red": .string("blue"), "card": .string("red"), "text": .string("nope@")])),
                               .record(LoomRecord(["card": .string("missing"), "red": .string("#010203")]))])
        XCTAssertEqual(palette.ink(.token("red"))?.packed, 0x0102_03ff)
        XCTAssertEqual(palette.ink(.token("card"))?.packed, 0xff3b_30ff)
        XCTAssertEqual(palette.ink(.token("text"))?.packed, 0x0000_00ff)
    }
}
