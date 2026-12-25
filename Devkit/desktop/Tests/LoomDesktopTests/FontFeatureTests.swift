@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class FontFeatureTests: XCTestCase {
    private func shot(_ body: String) throws -> Data {
        let screen = try Screen(document: LoomCompiler.compile(body), title: "", size: CGSize(width: 80, height: 40), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["features.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testTextIsMeasuredWithTheFeaturesOfItsFont() throws {
        prepareDesktopText()
        let palette = try Palette(file: nil, name: "light")
        let type = try Typesetter(palette: palette, images: Images(icons: nil, media: nil))
        func width(_ features: String?) -> Double {
            let face = palette.face(FontSpec(size: 20, features: features))
            return Double(type.block(.init(spans: [Span(text: "1234567890", face: face)], width: .infinity)).size.width)
        }
        XCTAssertLessThan(width("sups"), width(nil) - 10)
        XCTAssertEqual(width("none"), width(nil))
    }

    func testMediumTextIsWiderThanRegularAndNarrowerThanSemibold() throws {
        #if os(Linux)
        prepareDesktopText()
        let palette = try Palette(file: nil, name: "light")
        let type = try Typesetter(palette: palette, images: Images(icons: nil, media: nil))
        for text in ["Settings and Privacy", "\u{41d}\u{430}\u{441}\u{442}\u{440}\u{43e}\u{439}\u{43a}\u{438}"] {
            func width(_ weight: String) -> Double {
                let face = palette.face(FontSpec(size: 40, weight: weight))
                return Double(type.block(.init(spans: [Span(text: text, face: face)], width: .infinity)).size.width)
            }
            XCTAssertGreaterThan(width("medium"), width("regular") + 0.5, text)
            XCTAssertLessThan(width("medium"), width("semibold") - 0.5, text)
        }
        #else
        throw XCTSkip("the fonts of the system have their own widths")
        #endif
    }

    func testAViewDrawsTheFeaturesItInherits() throws {
        let raised = try shot("VStack { Text(\"1234\") }.fontFeatures([\"sups\"])")
        XCTAssertEqual(raised, try shot("VStack { Text(\"1234\").fontFeatures([\"none\", \"sups\"]) }"))
        XCTAssertNotEqual(raised, try shot("VStack { Text(\"1234\") }"))
    }
}
