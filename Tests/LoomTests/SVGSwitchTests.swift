import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class SVGSwitchTests: XCTestCase {
    private func compile(_ body: String) throws -> (fills: [VectorPaint], warnings: [String]) {
        let (vector, warnings) = try LoomSVG.compile("<svg viewBox='0 0 10 10'>\(body)</svg>", limits: .app)
        return (vector.content.nodes.filter { !$0.group }.map(\.fill), warnings)
    }

    private let red = "<rect width='4' height='4' fill='#f00'/>"
    private let blue = "<rect width='4' height='4' fill='#00f'/>"

    func testIllustratorFallbackIsDrawn() throws {
        let result = try compile("<switch><foreignObject requiredExtensions='http://ns.adobe.com/AdobeIllustrator/10.0/' width='1' height='1'/><g>\(red)\(blue)</g></switch>")
        XCTAssertEqual(result.fills, [.color(0xff00_00ff), .color(0x0000_ffff)])
        XCTAssertEqual(result.warnings, [])
    }

    func testDrawsOnlyTheFirstUsableChild() throws {
        XCTAssertEqual(try compile("<switch>\(red)\(blue)</switch>").fills, [.color(0xff00_00ff)])
        XCTAssertEqual(try compile("<switch><title>t</title>\(blue)\(red)</switch>").fills, [.color(0x0000_ffff)])
        XCTAssertEqual(try compile("<switch><g requiredExtensions=''>\(red)</g>\(blue)</switch>").fills, [.color(0x0000_ffff)])
        for skipped in ["<foreignObject/>", "<text>a</text>", "<flowRoot/>", "<i:pgf/>"] {
            let result = try compile("<switch>\(skipped)\(red)\(blue)</switch>")
            XCTAssertEqual(result.fills, [.color(0xff00_00ff)], skipped)
            XCTAssertEqual(result.warnings, [], skipped)
        }
    }

    func testStillWarnsWhenNothingCanBeDrawn() throws {
        let result = try compile("<switch><foreignObject/></switch>")
        XCTAssertEqual(result.fills, [])
        XCTAssertEqual(result.warnings, ["foreignObject is not supported and is ignored"])
        XCTAssertEqual(try compile("<switch><g requiredExtensions='x'>\(red)</g></switch>").fills, [])
        XCTAssertEqual(try compile("<switch/>").fills, [])
    }

    func testSystemLanguageIsEnglish() throws {
        let named = "<rect width='4' height='4' fill='#f00' systemLanguage="
        for (languages, isDrawn) in [("en", true), ("en-US", true), ("EN-gb", true), ("ru, en", true), ("ru,\n en-US ,de", true), ("ru-RU", false), ("eng", false), ("", false)] {
            let first: VectorPaint = isDrawn ? .color(0xff00_00ff) : .color(0x0000_ffff)
            XCTAssertEqual(try compile("<switch>\(named)'\(languages)'/>\(blue)\(red)</switch>").fills, [first], languages)
            XCTAssertEqual(try compile("\(named)'\(languages)'/>").fills.count, isDrawn ? 1 : 0, languages)
        }
        XCTAssertEqual(try compile("<g systemLanguage='ru'>\(red)</g><defs systemLanguage='ru'><g id='a'>\(blue)</g></defs><use href='#a'/>").fills, [.color(0x0000_ffff)])
        let clip = "<clipPath id='c'><rect width='1' height='1' systemLanguage='ru'/><rect width='2' height='2'/></clipPath><rect width='4' height='4' clip-path='url(#c)'/>"
        XCTAssertEqual(try LoomSVG.compile("<svg viewBox='0 0 10 10'>\(clip)</svg>").vector.content.clipNodes.count, 1)
        XCTAssertEqual(try LoomSVG.compile("<svg viewBox='0 0 10 10' systemLanguage='ru'>\(red)</svg>").vector.content.nodes.count, 0)
    }

    func testLanguageOfAnElementIsReadOnce() throws {
        for drawn in ["<rect id='a' width='4' height='4' systemLanguage='ru, en'/>", "<symbol id='a' systemLanguage='ru, en'>\(red)</symbol><use href='#a'/>"] {
            try assertDrawnTwice(drawn) { $0.ids["a"]?.attrs["systemLanguage"] = "ru" }
        }
    }

    func testSwitchChoosesItsChildOnce() throws {
        try assertDrawnTwice("<switch id='a'>\(red)</switch>") { $0.ids["a"]?.children = [] }
    }

    private func assertDrawnTwice(_ body: String, change: (SVGBuilder) -> Void) throws {
        var reader = XMLReader(bytes: Array("<svg>\(body)</svg>".utf8), maxElements: 9, maxDepth: 9, maxBytes: 999)
        let root = try reader.parse(), drawn = try XCTUnwrap(root.children.last)
        var builder = SVGBuilder(limits: .app)
        builder.collectIds(root)
        for count in 1...2 {
            try builder.element(drawn, style: SVGStyle(), pending: .identity)
            XCTAssertEqual(builder.c.nodes.filter { !$0.group }.count, count, body)
            change(builder)
        }
    }
}
