import CLoomHost
@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import XCTest

final class NaturalTextAlignmentTests: XCTestCase {
    private static let english = #"["image": "english", "text": "*"], ["text": " A long English heading"]"#
    private static let hebrew = #"["text": "שלום", "link": "home"], ["image": "hebrew", "text": "*"]"#

    private struct Shown: Equatable {
        var images: [String: Double] = [:]
        var link = CGRect.null
    }

    override func setUpWithError() throws {
        let image = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: image) }
        XCTAssertTrue(loom_host_capture(image.path, 16, 16, 1, { _, _, _, _ in }, { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { _ in false }))
    }

    private func show(_ lines: [String], _ modifiers: String, rightToLeft: Bool = false) throws -> (shown: Shown, screen: Screen) {
        let source = "VStack(alignment: .leading) { Text(spans: [\(lines.joined(separator: #", ["text": "\n"], "#))]).font(size: 13)\(modifiers) }.onLink { emit(\"open\", url) }"
        let size = CGSize(width: 260, height: 80)
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:], rightToLeft: rightToLeft)
        var shown = Shown()
        screen.draw { name, _, rect in
            shown.images[name] = Double(rect.minX)
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        shown.link = try XCTUnwrap(screen.accessNodes().first { $0.role == .link }).frame
        return (shown, screen)
    }

    func testEveryLineStartsOnTheSideOfItsOwnScript() throws {
        for lines in [[Self.english, Self.hebrew], [Self.hebrew, Self.english]] {
            for indent in ["", ".firstLineIndent(24)"] {
                let leading = try show(lines, ".textAlign(.leading)" + indent).shown, trailing = try show(lines, ".textAlign(.trailing)" + indent).shown
                let expected = Shown(images: ["english": try XCTUnwrap(leading.images["english"]), "hebrew": try XCTUnwrap(trailing.images["hebrew"])], link: trailing.link)
                XCTAssertGreaterThan(expected.images["hebrew"]!, try XCTUnwrap(leading.images["hebrew"]) + 40)
                XCTAssertEqual(try show(lines, ".textAlign(.natural)" + indent).shown, expected)
                XCTAssertEqual(try show(lines, ".textAlign(.natural).fillWidth()" + indent).shown, expected)
            }
        }
    }

    func testTheDirectionOfTheInterfaceDoesNotMoveNaturalLines() throws {
        let lines = [Self.english, Self.hebrew], modifiers = ".textAlign(.natural).fillWidth()"
        XCTAssertEqual(try show(lines, modifiers, rightToLeft: true).shown, try show(lines, modifiers).shown)
    }

    func testALinkOpensWhereItsLineIsDrawn() throws {
        let lines = [Self.english, Self.hebrew]
        let leading = try show(lines, ".textAlign(.leading)").shown.link, (natural, screen) = try show(lines, ".textAlign(.natural)")
        XCTAssertFalse(leading.intersects(natural.link))
        var opened: [String] = []
        screen.emitted = { opened.append(([$0] + $1.map(\.text)).joined(separator: " ")); return true }
        for frame in [leading, natural.link] {
            let point = CGPoint(x: frame.midX, y: frame.midY)
            screen.down(point, button: 0, clicks: 1, modifiers: 0)
            screen.up(point, button: 0, clicks: 1, modifiers: 0)
        }
        XCTAssertEqual(opened, ["open home"])
    }
}
