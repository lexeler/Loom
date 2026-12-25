@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import XCTest

final class HoverTargetTests: XCTestCase {
    private let size = CGSize(width: 200, height: 40)
    private var drawn: [String] = []

    private func open(_ source: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.emitted = { _, _ in true }
        screen.draw { name, _, _ in
            self.drawn.append(name)
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func highlighted(_ screen: Screen, _ x: Double) -> String? {
        screen.move(CGPoint(x: x, y: 20), held: false)
        return screen.highlighted?.style.id
    }

    private func row(_ button: String = "", _ above: String = "") -> String {
        """
        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                Rect().frame(width: 150, height: 40)
                HStack { Rect().frame(width: 50, height: 40) }.id("button").hoverColor(.accent).onTap {}\(button)
            }.id("row").hoverColor(.highlight).onTap {}
            \(above)
        }
        """
    }

    func testOnlyTheFrontmostViewWithAHoverColorIsHighlighted() throws {
        let screen = try open(row())
        XCTAssertEqual(highlighted(screen, 20), "row")
        XCTAssertEqual(highlighted(screen, 180), "button")
        XCTAssertEqual(highlighted(screen, 20), "row")
        screen.exit()
        XCTAssertNil(screen.highlighted)
    }

    func testAViewAboveWithoutAHoverColorKeepsTheHighlight() throws {
        let screen = try open(row("", "Rect().frame(width: 200, height: 40)"))
        XCTAssertEqual(highlighted(screen, 20), "row")
        screen.frame(size, scale: 1, time: 0.1)
        XCTAssertEqual(highlighted(screen, 180), "button")
        screen.frame(size, scale: 1, time: 0.2)
        XCTAssertEqual(highlighted(screen, 20), "row")
    }

    func testADisabledViewIsSkipped() throws {
        XCTAssertEqual(highlighted(try open(row(".disabled()")), 180), "row")
    }

    func testStateContentFollowsItsOwnButton() throws {
        let screen = try open("""
        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                Image("outer").hoverImage("outer over").frame(width: 100, height: 40)
                HStack { Image("inner").hoverImage("inner over").frame(width: 50, height: 40) }.onTap {}
                HStack {
                    Rect().frame(width: 50, height: 40)
                    Image("hidden").hoverImage("never").hidden(true)
                }.onTap {}
            }.onTap {}
            Rect().frame(width: 200, height: 40)
        }
        """)
        func images(_ x: Double) -> [String] {
            screen.move(CGPoint(x: x, y: 20), held: false)
            drawn = []
            screen.frame(size, scale: 1, time: 0)
            return drawn
        }
        XCTAssertEqual(images(20), ["outer over", "inner"])
        XCTAssertEqual(images(120), ["outer", "inner over"])
        XCTAssertEqual(images(180), ["outer over", "inner"])
    }

    func testADocumentWithoutTheModifiersIsNotSearched() throws {
        func uses(_ modifiers: String) throws -> [Bool] {
            let document = try LoomCompiler.compile("VStack { if true { Button { Image(\"face\")\(modifiers) }.onTap {} } }")
            let images = try Images(icons: nil, media: nil)
            let painter = Painter(type: Typesetter(palette: try Palette(file: nil, name: "Day"), images: images), images: images, document: document)
            return [painter.hoverColors, painter.stateContent]
        }
        XCTAssertEqual(try uses(""), [false, false])
        XCTAssertEqual(try uses(".hoverColor(.highlight)"), [true, false])
        for modifier in [".hoverImage(\"over\")", ".pressImage(\"down\")", ".hoverTint(.accent)", ".pressTint(.accent)"] {
            XCTAssertEqual(try uses(modifier), [false, true], modifier)
        }
    }
}
