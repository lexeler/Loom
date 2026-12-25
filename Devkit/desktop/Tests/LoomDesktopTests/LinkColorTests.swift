@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class LinkColorTests: XCTestCase {
    private func inks(_ text: String, theme: [String: String]?) throws -> [Ink] {
        var file: URL?
        if let theme {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
            try JSONSerialization.data(withJSONObject: ["Night": ["colors": theme, "fonts": [String: Any](), "isDark": true] as [String: Any]]).write(to: url)
            file = url
        }
        defer { if let file { try? FileManager.default.removeItem(at: file) } }
        let palette = try Palette(file: file, name: file == nil ? "Day" : "Night")
        let type = Typesetter(palette: palette, images: try Images(icons: nil, media: nil))
        let session = LoomLayoutSession(document: try LoomCompiler.compile("VStack { \(text) }"), measurer: type)
        func find(_ e: Element) -> Element? { e.kind == .text ? e : e.children.lazy.compactMap(find).first }
        return type.content(try XCTUnwrap(find(session.layout(in: CGSize(width: 400, height: 100))))).spans.map(\.ink)
    }

    func testLinksTakeTheLinkColorOfTheTheme() throws {
        let night = ["accent": "#2ea6ff", "link": "#62bcf9"], link = Ink(rgb: 0x62bcf9)
        XCTAssertEqual(try inks("Text(\"a [b](c)\").markdown()", theme: night).last, link)
        XCTAssertEqual(try inks("Text(spans: [[\"text\": \"b\", \"link\": \"c\"]])", theme: night), [link])
    }

    func testAnOwnColorWins() throws {
        let night = ["accent": "#2ea6ff", "link": "#62bcf9"]
        XCTAssertEqual(try inks("Text(\"a [b](c)\").markdown([\"links\": true, \"linkColor\": \"#ff0000\"])", theme: night).last, Ink(rgb: 0xff0000))
        XCTAssertEqual(try inks("Text(spans: [[\"text\": \"b\", \"link\": \"c\", \"color\": \"#00ff00\"]])", theme: night), [Ink(rgb: 0x00ff00)])
    }

    func testAThemeWithoutALinkColorUsesTheAccent() throws {
        XCTAssertEqual(try inks("Text(\"a [b](c)\").markdown()", theme: ["accent": "#2ea6ff"]).last, Ink(rgb: 0x2ea6ff))
        let day = try Palette(file: nil, name: "Day")
        XCTAssertEqual(day.ink(.token("link")), day.ink(.token("accent")))
    }
}
