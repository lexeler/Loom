@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class CheckmarkTests: XCTestCase {
    private static let box = "Image(\"box\").checkmark(\"tick\")"

    private struct Stage {
        let session: LoomLayoutSession
        let painter: Painter

        init(_ source: String) throws {
            let document = try LoomCompiler.compile(source), images = try Images(icons: nil, media: nil)
            let type = Typesetter(palette: try Palette(file: nil, name: "Day"), images: images)
            session = LoomLayoutSession(document: document, measurer: type, trust: .app, visibleRowsOnly: true)
            painter = Painter(type: type, images: images, document: document)
        }

        func paint(at time: Double) -> (marks: [(rect: CGRect, opacity: Double)], wakes: Bool) {
            var marks: [(rect: CGRect, opacity: Double)] = []
            painter.art = { name, canvas, rect in
                if name == "tick" { marks.append((canvas.t.bounds(rect), canvas.alpha)) }
                return true
            }
            painter.time = time
            let size = CGSize(width: 200, height: 100), wake = painter.paint(session.layout(in: size), size: size, background: .clear)
            return (marks, wake != nil)
        }

        func set(_ name: String, _ value: Bool) { session.runtime.set(name, .bool(value)) }
    }

    func testTheCheckmarkGrowsAndFadesAroundTheCenter() throws {
        let stage = try Stage("state on = false\nZStack { \(Self.box).selected(on).frame(width: 20, height: 20) }")
        let off = stage.paint(at: 0)
        XCTAssertTrue(off.marks.isEmpty)
        XCTAssertFalse(off.wakes)
        stage.set("on", true)
        XCTAssertTrue(stage.paint(at: 1).marks.isEmpty)
        let growing = stage.paint(at: 1.04), late = stage.paint(at: 1.1), on = stage.paint(at: 1.31)
        let mark = try XCTUnwrap(growing.marks.first), wide = try XCTUnwrap(late.marks.first)
        XCTAssertTrue(growing.wakes && late.wakes)
        XCTAssertGreaterThan(mark.opacity, 0.2)
        XCTAssertLessThan(mark.opacity, wide.opacity)
        XCTAssertLessThan(wide.opacity, 1)
        XCTAssertGreaterThan(mark.rect.width, 4)
        XCTAssertLessThan(mark.rect.width, 20)
        XCTAssertGreaterThan(wide.rect.width, 20)
        XCTAssertEqual(mark.rect.midX, 100, accuracy: 1e-6)
        XCTAssertEqual(mark.rect.midY, 50, accuracy: 1e-6)
        XCTAssertFalse(on.wakes)
        XCTAssertEqual(try XCTUnwrap(on.marks.first).opacity, 1)
        XCTAssertEqual(try XCTUnwrap(on.marks.first).rect.width, 20, accuracy: 1e-6)
        stage.set("on", false)
        XCTAssertEqual(try XCTUnwrap(stage.paint(at: 2).marks.first).rect.width, 20, accuracy: 1e-6)
        XCTAssertLessThan(try XCTUnwrap(stage.paint(at: 2.1).marks.first).rect.width, 10)
        let gone = stage.paint(at: 2.21)
        XCTAssertTrue(gone.marks.isEmpty)
        XCTAssertFalse(gone.wakes)
    }

    func testAnotherClickContinuesFromTheShownCheckmark() throws {
        let stage = try Stage("state on = false\nZStack { \(Self.box).selected(on).frame(width: 20, height: 20) }")
        _ = stage.paint(at: 0)
        stage.set("on", true)
        _ = stage.paint(at: 1)
        let before = try XCTUnwrap(stage.paint(at: 1.05).marks.first)
        stage.set("on", false)
        let after = try XCTUnwrap(stage.paint(at: 1.05).marks.first), later = try XCTUnwrap(stage.paint(at: 1.1).marks.first)
        XCTAssertEqual(after.opacity, before.opacity, accuracy: 1e-6)
        XCTAssertEqual(after.rect.width, before.rect.width, accuracy: 1e-6)
        XCTAssertLessThan(later.opacity, before.opacity)
        XCTAssertLessThan(later.rect.width, before.rect.width)
    }

    func testACheckmarkThatWasNotShownDoesNotAnimate() throws {
        let hidden = try Stage("state on = false\nstate away = false\nZStack { \(Self.box).selected(on).hidden(away).frame(width: 20, height: 20) }")
        _ = hidden.paint(at: 0)
        hidden.set("away", true)
        hidden.set("on", true)
        XCTAssertFalse(hidden.paint(at: 1).wakes)
        hidden.set("away", false)
        let shown = hidden.paint(at: 2)
        XCTAssertEqual(try XCTUnwrap(shown.marks.first).opacity, 1)
        XCTAssertFalse(shown.wakes)

        let selected = try Stage("ZStack { \(Self.box).selected(true).frame(width: 20, height: 20) }").paint(at: 0)
        XCTAssertEqual(try XCTUnwrap(selected.marks.first).opacity, 1)
        XCTAssertFalse(selected.wakes)

        let rows = try Stage("ScrollView { List { for i in range(60) { HStack { \(Self.box).selected(i > 30).frame(width: 20, height: 20) }.frame(height: 20).fillWidth() } } }.fillWidth().fillHeight()")
        XCTAssertTrue(rows.paint(at: 0).marks.isEmpty)
        rows.session.runtime.root.scrollOffset.y = 900
        let scrolled = rows.paint(at: 0.02)
        XCTAssertFalse(scrolled.marks.isEmpty)
        XCTAssertTrue(scrolled.marks.allSatisfy { $0.opacity == 1 })
        XCTAssertFalse(scrolled.wakes)
    }

    func testTheCheckmarkIsDrawnAndMakesRoomForItself() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, width, height) in [("box", 16, 20), ("tick", 24, 14)] {
            try Data("<svg width=\"\(width)\" height=\"\(height)\" viewBox=\"0 0 \(width) \(height)\"><path d=\"M2 2H9V9H2Z\" fill=\"#00aa44\"/></svg>".utf8).write(to: folder.appendingPathComponent("\(name).svg"))
        }
        let images = try Images(icons: folder, media: nil), type = Typesetter(palette: try Palette(file: nil, name: "Day"), images: images)
        let session = LoomLayoutSession(document: try LoomCompiler.compile("ZStack { \(Self.box) }"), measurer: type)
        XCTAssertEqual(session.layout(in: CGSize(width: 100, height: 100)).children.first?.frame.size, CGSize(width: 24, height: 20))

        func shot(_ view: String) throws -> Data {
            let page = folder.appendingPathComponent("page.loom"), file = folder.appendingPathComponent("shot.png")
            try Data("ZStack { \(view) }".utf8).write(to: page)
            let options = try Options([page.path, "--icons", folder.path, "--size", "40,40", "--shot", file.path])
            XCTAssertTrue(try Desktop.run(Screen(options), options))
            return try Data(contentsOf: file)
        }
        let room = ".frame(width: 24, height: 20)", plain = try shot("Image(\"box\")" + room)
        XCTAssertEqual(try shot("\(Self.box).selected(false)" + room), plain)
        XCTAssertNotEqual(try shot("\(Self.box).selected(true)" + room), plain)
        let pair = "Image(\"box\") Image(\"tick\")", on = "\(Self.box).selected(true)", small = ".frame(width: 10, height: 10)"
        for view in [on, on + small, on + ".frame(width: 36, height: 36)", on + ".frame(width: 36, height: 36).clip()"] {
            XCTAssertEqual(try shot(view), try shot(pair), view)
        }
        XCTAssertNotEqual(try shot(on + small + ".clip()"), try shot(pair))
        let symbol = ".symbol(size: 12).frame(width: 36, height: 36)"
        XCTAssertEqual(try shot(on + symbol), try shot("Image(\"box\")\(symbol) Image(\"tick\")\(symbol)"))
    }
}
