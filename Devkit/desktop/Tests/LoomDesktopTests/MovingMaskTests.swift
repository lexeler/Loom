@testable import LoomDesktop
@testable import LoomRenderer
import CLoomHost
import LoomCompiler
import LoomCore
import XCTest

final class MovingMaskTests: XCTestCase {
    private final class Stage {
        let session: LoomLayoutSession
        let painter: Painter
        let size: CGSize

        init(_ source: String, _ size: CGSize = CGSize(width: 200, height: 100)) throws {
            let images = try Images(icons: nil, media: nil), type = Typesetter(palette: try Palette(file: nil, name: "Day"), images: images)
            session = LoomLayoutSession(document: try LoomCompiler.compile(source), measurer: type)
            painter = Painter(type: type, images: images, document: session.runtime.document)
            self.size = size
        }

        func frame(at time: Double) -> Double? {
            painter.time = time
            return painter.paint(session.layout(in: size), size: size, background: Ink(1, 1, 1))
        }
    }

    private static var stage: Stage?
    private static var time = 0.0

    private func shot(_ source: String, at time: Double) throws -> Data {
        Self.stage = try Stage(source)
        Self.time = time
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer {
            Self.stage = nil
            try? FileManager.default.removeItem(at: file)
        }
        XCTAssertTrue(loom_host_capture(file.path, 200, 100, 1, { _, _, _, _ in _ = MovingMaskTests.stage?.frame(at: MovingMaskTests.time) },
                                        { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { _ in false }))
        return try Data(contentsOf: file)
    }

    func testStripsCoverTheViewOnWholePixels() throws {
        let area = Area(left: 10.3, top: 5, right: 110.3, bottom: 25)
        let mask = try XCTUnwrap(LoomMovingMask("shimmer", width: 100, at: 0.8))
        let strips = MaskStrip.cut(mask, area, scale: 2, x: { $0 - 10.3 }, place: { $0 + 10.3 })
        XCTAssertEqual(strips.first?.area.left, 10.3)
        XCTAssertEqual(strips.last?.area.right, 110.3)
        XCTAssertEqual(strips.first?.area.right, 30.5)
        XCTAssertEqual(strips.last?.area.left, 90.5)
        XCTAssertEqual(strips.count, 2 * MaskStrip.steps + 2)
        for (a, b) in zip(strips, strips.dropFirst()) {
            XCTAssertEqual(a.area.right, b.area.left)
            XCTAssertEqual(a.area.right * 2, (a.area.right * 2).rounded())
        }
        XCTAssertEqual(try XCTUnwrap(strips.first).alpha, 0.35, accuracy: 1e-6)
        XCTAssertGreaterThan(try XCTUnwrap(strips.map(\.alpha).max()), 0.95)
        XCTAssertTrue(MaskStrip.cut(mask, Area(left: 5, top: 5, right: 5, bottom: 25), scale: 1, x: { $0 }, place: { $0 }).isEmpty)
        let narrow = MaskStrip.cut(try XCTUnwrap(LoomMovingMask("shimmer", width: 6, at: 0.8)), Area(left: 0, top: 0, right: 6, bottom: 6), scale: 1, x: { $0 }, place: { $0 })
        XCTAssertLessThanOrEqual(narrow.count, 6)
    }

    func testOnlyAMovingMaskOnScreenAsksForFrames() throws {
        func next(_ modifiers: String) throws -> Double? { try Stage("ZStack { Text(\"Thinking\")\(modifiers) }.frame(width: 200, height: 100)").frame(at: 0.4) }
        for mask in ["shimmer", "pending", "thinking"] { XCTAssertNotNil(try next(".mask(\"\(mask)\")"), mask) }
        XCTAssertNil(try next(""))
        XCTAssertNil(try next(".mask(\"circle\")"))
        XCTAssertNotNil(try next(".mask(\"shimmer\").rotation(20)"))
        XCTAssertNil(try next(".mask(\"shimmer\").offset(x: 400)"))
    }

    func testAMaskFadesTheViewAndItsChildren() throws {
        func text(_ modifiers: String) -> String { "ZStack { Text(\"Thinking\").font(24)\(modifiers) }.frame(width: 200, height: 100)" }
        let plain = try shot(text(""), at: 0.8)
        for mask in ["shimmer", "pending", "thinking"] {
            XCTAssertNotEqual(plain, try shot(text(".mask(\"\(mask)\")"), at: 0.8), mask)
            XCTAssertNotEqual(try shot(text(".mask(\"\(mask)\")"), at: 0.3), try shot(text(".mask(\"\(mask)\")"), at: 0.6), mask)
        }
        XCTAssertEqual(plain, try shot(text(".mask([\"value\": \"pending\", \"alpha\": 1])"), at: 0.8))
        let row = "HStack { Rect().fill(\"red\").frame(width: 40, height: 40) Text(\"abc\") }"
        XCTAssertNotEqual(try shot(row, at: 0.8), try shot(row + ".mask(\"shimmer\")", at: 0.8))
        XCTAssertEqual(try shot(row + ".mask(\"shimmer\")", at: 0), try shot(row + ".opacity(0.35)", at: 0))
    }

    func testKeyframesMoveAPathMask() throws {
        func drawn(_ mask: String, _ frames: String = "", shape: String = "Rect()") throws -> Data {
            let frames = frames.isEmpty ? "" : ".keyframes(\(frames), duration: 1, curve: \"linear\").scrub(by: 0.5)"
            return try shot("ZStack { \(shape).fill(\"red\").frame(width: 80, height: 80)\(mask)\(frames) }.frame(width: 200, height: 100)", at: 0)
        }
        func line(_ data: String, _ width: Int) -> String { ".mask(path: \"\(data)\", stroke: \(width))" }
        XCTAssertEqual(try drawn(line("M10 40 H70", 12), "strokeEnd: [0, 1]"), try drawn(line("M10 40 H40", 12)))
        XCTAssertEqual(try drawn(line("M10 40 H70", 12), "strokeStart: [0, 1]"), try drawn(line("M40 40 H70", 12)))
        XCTAssertEqual(try drawn(line("M10 40 H70", 12), "lineWidth: [2, 38]"), try drawn(line("M10 40 H70", 20)))
        XCTAssertEqual(try drawn(line("M10 40 H70", 12), "lineWidth: [0, 0]"), try drawn(".hidden(true)"))
        let outline = ".mask(path: \"M10 40 H70\", outline: [12])"
        XCTAssertEqual(try drawn(outline, "strokeEnd: [0, 1], lineWidth: [2, 38]"), try drawn(outline))
        let narrow = "M0 0 H20 V80 H0 Z", wide = "M0 0 H60 V80 H0 Z", wipe = "path: [\"\(narrow)\", \"M0 0 H100 V80 H0 Z\"]"
        for shape in ["Rect()", "Path(\"M0 0 H80 V80 H0 Z\")"] {
            XCTAssertEqual(try drawn(".mask(path: \"\(narrow)\")", wipe, shape: shape), try drawn(".mask(path: \"\(wide)\")", shape: shape))
        }
    }

    func testStrokeTracksMoveAPathMaskAndTheStrokesBehindIt() throws {
        func drawn(_ content: String...) throws -> Data {
            try shot("ZStack { ZStack(alignment: .topLeading) {\n\(content.joined(separator: "\n"))\n}.frame(width: 80, height: 80) }.frame(width: 200, height: 100)", at: 0)
        }
        func rect(_ color: String, _ x: Int, _ y: Int, _ width: Int, _ height: Int) -> String { "Rect().fill(\"\(color)\").frame(width: \(width), height: \(height)).offset(x: \(x), y: \(y))" }
        func moving(_ view: String, _ mask: String, _ tracks: String) -> String {
            "\(view).frame(width: 80, height: 80).mask(path: \"\(mask)\", stroke: 80).keyframes(\(tracks), duration: 1, curve: \"linear\").scrub(by: 0.5)"
        }
        let border = "Rect().fill(\"#00ff00\").border(\"#ff0000\", 10, dash: [20, 10])"
        XCTAssertEqual(try drawn(moving(border, "M0 40 H80", "strokeEnd: [0, 1]")),
                       try drawn(rect("#00ff00", 0, 0, 40, 80), rect("#ff0000", 5, 0, 20, 10), rect("#ff0000", 35, 0, 5, 10)))
        let drawing = "Svg(\"\"\"<svg viewBox='0 0 80 80'><path d='M0 40 H80' stroke='#ff0000' stroke-width='30' fill='none'/></svg>\"\"\")"
        XCTAssertEqual(try drawn(moving(drawing, "M40 0 V80", "strokeEnd: [0, 1], lineWidth: [20, 60]")), try drawn(rect("#ff0000", 20, 20, 20, 20)))
    }

    private func revealed(_ text: String, _ count: Int, _ modifiers: String = "") throws -> (bands: [CGRect]?, text: Typesetter.Placed, size: CGSize) {
        let stage = try Stage("VStack { Text(\"\(text)\").font(24)\(modifiers) }")
        _ = stage.frame(at: 0)
        let element = try XCTUnwrap(stage.session.runtime.root.children.first), placed = stage.painter.type.placed(element)
        return (placed.bands(TextReveal(from: 0, to: Double(count), progress: 1), at: .zero, in: element.frame.size), placed, element.frame.size)
    }

    func testARevealEndsAtTheLeadingEdgeOfTheNextLetter() throws {
        let line = try revealed("Hello world", 6), edge = CGFloat(line.text.block.x(0, 6))
        XCTAssertEqual(line.bands?.filter { !$0.isEmpty }, [CGRect(x: 0, y: 0, width: edge, height: line.size.height)])
        XCTAssertEqual(try revealed("Hello world", 0).bands?.filter { !$0.isEmpty }, [])
        XCTAssertNil(try revealed("Hello world", 11).bands)
        XCTAssertEqual(try revealed("a\u{1F44D}\u{1F3FD}b", 2).bands, try revealed("a\u{1F44D}\u{1F3FD}b", 1).bands)
        XCTAssertNotEqual(try revealed("a\u{1F44D}\u{1F3FD}b", 5).bands, try revealed("a\u{1F44D}\u{1F3FD}b", 1).bands)

        let first = try XCTUnwrap(revealed("A quiet dawn\\nThe train leaves", 13, ".lineLimit(0)").bands), second = try revealed("A quiet dawn\\nThe train leaves", 14, ".lineLimit(0)")
        XCTAssertEqual(first.filter { !$0.isEmpty }.count, 1)
        XCTAssertEqual(first[0].width, second.size.width)
        XCTAssertLessThan(first[0].height, second.size.height)
        XCTAssertEqual(second.bands?.first, first[0])
        XCTAssertEqual(second.bands?.last, CGRect(x: 0, y: first[0].maxY, width: CGFloat(second.text.block.x(1, 14)), height: second.size.height - first[0].maxY))

        let hebrew = try revealed("\u{5E9}\u{5DC}\u{5D5}\u{5DD}", 1), letter = try XCTUnwrap(hebrew.bands?.last)
        XCTAssertGreaterThan(letter.minX, hebrew.size.width / 2)
        XCTAssertEqual(letter.maxX, hebrew.text.rects(0..<8)[0].maxX, accuracy: 0.01)
    }

    func testARevealClipsTheTextAndItsBackground() throws {
        func drawn(_ frames: String) throws -> Data { try shot("ZStack { Text(\"Hello world\").font(24).padding(10).background(\"#ffff00\")\(frames) }.frame(width: 200, height: 100)", at: 0) }
        func reveal(_ progress: Double) -> String { ".keyframes(reveal: [0, 11], duration: 1).scrub(by: \(progress))" }
        let whole = try drawn(""), empty = try drawn(".hidden(true)"), half = try drawn(reveal(0.5))
        XCTAssertEqual(try drawn(reveal(0)), empty)
        XCTAssertEqual(try drawn(reveal(1)), whole)
        XCTAssertNotEqual(half, whole)
        XCTAssertNotEqual(half, empty)
        XCTAssertNotEqual(half, try drawn(reveal(0.7)))
        let ending = "Text(\"Hello world\").font(24).keyframes(reveal: [0, 5], duration: 1)"
        XCTAssertEqual(try PaintStage(ending).shot(0, 2, 3), try PaintStage(ending + ".scrub(by: 1)").shot())
        XCTAssertNotEqual(try PaintStage(ending).shot(0, 2, 3), try PaintStage("Text(\"Hello world\").font(24)").shot())
    }

    func testARevealOpensChangingLettersAsFarAsTheTextUnderThem() throws {
        func drawn(_ text: String, _ tracks: String) throws -> Data {
            try shot("ZStack { Text(\"\(text)\").font(24).background(\"#ffff00\").frame(width: 160, height: 60).keyframes(\(tracks), duration: 1).scrub(by: 0.5) }.frame(width: 200, height: 100)", at: 0)
        }
        let letters = "text: [\"MMMM\", \"WWWW\"]", hidden = try drawn("iiii", "opacity: [0, 0]")
        let edge = try XCTUnwrap(revealed("iiii", 2, ".frame(width: 160, height: 60)").bands?.last).maxX, half = "maskRect: [[0, 0, \(edge), 60], [0, 0, \(edge), 60]]"
        XCTAssertEqual(try drawn("iiii", letters + ", reveal: [0, 4]"), try drawn("iiii", letters + ", " + half))
        XCTAssertNotEqual(try drawn("iiii", letters + ", reveal: [0, 4]"), try drawn("iiii", "reveal: [0, 4]"))
        XCTAssertNotEqual(try drawn("", letters), hidden)
        XCTAssertEqual(try drawn("", letters + ", reveal: [0, 4]"), hidden)
    }
}
