@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import LoomGeometry
import XCTest

final class TextAlongPathTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        prepareDesktopText()
    }

    private func source(_ arguments: String, _ text: String = "Along the edge", _ modifiers: String = "") -> String {
        "ZStack { Text(\"\(text)\").font(size: 14)\(modifiers).frame(width: 140, height: 100).alongPath(\(arguments)) }.frame(width: 200, height: 160)"
    }

    private func run(_ stage: PaintStage) throws -> TextAlongPath {
        var found: TextAlongPath?
        stage.session.layout(in: stage.size).forEachDescendant { if $0.kind == .text { found = stage.painter.look($0).pathText } }
        return try XCTUnwrap(found)
    }

    func testEveryArgumentChangesThePicture() throws {
        for theme in ["Day", "Night"] {
            let base = "radius: 20"
            var seen: Set<Data> = [try PaintStage("ZStack { Text(\"Along the edge\").font(size: 14).frame(width: 140, height: 100) }.frame(width: 200, height: 160)", theme: theme).shot()]
            let variants = [base, "radius: 50", base + ", offset: 30", base + ", inset: 12", base + ", anchor: \"center\"", base + ", tracking: 3", base + ", repeat: 2", base + ", rect: [10, 10, 100, 70]"]
            for arguments in variants { seen.insert(try PaintStage(source(arguments), theme: theme).shot()) }
            XCTAssertEqual(seen.count, variants.count + 1, theme)
        }
    }

    func testClustersKeepTheirShapedAdvances() throws {
        for text in ["AVATAR", "مرحبا", "A👩‍👧e\u{301}B", "AB שלום"] {
            let stage = try PaintStage(source("radius: 20", text))
            XCTAssertNil(stage.frame(0), text)
            let places = try run(stage).places.sorted { $0.distance < $1.distance }
            XCTAssertEqual(places.count, text.filter { $0 != " " }.count, text)
            var block: TextBlock?
            stage.session.layout(in: stage.size).forEachDescendant { if $0.kind == .text { block = stage.painter.look($0).text($0, stage.painter.type, width: $0.frame.width).block } }
            let width = try XCTUnwrap(block?.widths.first)
            XCTAssertGreaterThan(Double(try XCTUnwrap(places.first).distance), 0, text)
            XCTAssertLessThan(Double(try XCTUnwrap(places.last).distance), width, text)
        }
    }

    func testCopiesShareThePathAndWrappedLinesFollowEachOther() throws {
        let twice = try PaintStage(source("radius: 20, repeat: 3", "Loop"))
        _ = twice.frame(0)
        XCTAssertEqual(try run(twice).places.map(\.copy), [0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2])
        let wrapped = try PaintStage(source("radius: 20", "One\\nTwo"))
        _ = wrapped.frame(0)
        let distances = try run(wrapped).places.map(\.distance)
        XCTAssertEqual(distances.count, 6)
        XCTAssertEqual(distances, distances.sorted())
    }

    func testTextTravelsOnlyWhileItMayMoveOnScreen() throws {
        let stage = try PaintStage(source("radius: 20, speed: 40"))
        XCTAssertEqual(try XCTUnwrap(stage.frame(1)), 1.0 / 60, accuracy: 1e-9)
        _ = stage.frame(1.5)
        XCTAssertEqual(try run(stage).travelled, 20, accuracy: 1e-6)
        XCTAssertEqual(try PaintStage(source("radius: 20, speed: 40")).shot(1, 1.5), try PaintStage(source("radius: 20, offset: 20")).shot())
        stage.painter.isActive = { false }
        XCTAssertNil(stage.frame(2))
        stage.painter.isActive = { true }
        XCTAssertNotNil(stage.frame(9))
        XCTAssertEqual(try run(stage).travelled, 20, accuracy: 1e-6)
        stage.painter.reducesMotion = true
        XCTAssertNil(stage.frame(10))
        XCTAssertNil(try PaintStage(source("radius: 20, speed: 40, rect: [900, 0, 80, 80]")).frame(1))
        XCTAssertNil(try PaintStage(source("radius: 20, speed: 40") + ".speed(0)").frame(1))
    }

    func testANewColorKeepsTheDistanceAndANewArgumentRestarts() throws {
        let stage = try PaintStage("state red = false\nstate wide = 0\n" + source("radius: 20, speed: 40, inset: wide", "Loop", ".foreground(red ? \"#ff0000\" : \"text\")"))
        _ = stage.frame(0)
        _ = stage.frame(1)
        stage.session.runtime.set("red", .bool(true))
        _ = stage.frame(1.5)
        XCTAssertEqual(try run(stage).travelled, 60, accuracy: 1e-6)
        stage.session.runtime.set("wide", .int(4))
        _ = stage.frame(2)
        XCTAssertEqual(try run(stage).travelled, 0)
    }

    func testTextWithASpanBackgroundStaysOnItsLine() throws {
        let label = "Text { Span(\"Plain \"); Span(\"filled\").background(.red) }.frame(width: 140, height: 100)"
        XCTAssertEqual(try PaintStage(label + ".alongPath(radius: 20)").shot(), try PaintStage(label).shot())
    }
}
