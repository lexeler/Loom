@testable import LoomDesktop
@testable import LoomRenderer
import CLoomHost
import LoomCompiler
import XCTest

final class VectorShotTests: XCTestCase {
    private func shot(_ body: String) throws -> Data {
        try render("Svg(\"\"\"<svg viewBox=\"0 0 100 100\">\(body)</svg>\"\"\").frame(width: 100, height: 100)")
    }

    private func render(_ source: String, _ steps: [String] = []) throws -> Data {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 100, height: 100), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["vector.loom", "--shot", file.path] + steps)))
        return try Data(contentsOf: file)
    }

    func testAKeptDrawingFollowsItsPlaceColorSizeAndContent() throws {
        let curves = (0..<8).map { "C\($0 * 9) \(90 - $0 * 7) \(30 + $0 * 5) \($0 * 8) \(20 + $0 * 9) \(80 - $0 * 9)" }.joined(separator: " ")
        for shape in ["<path d='M5 5 H80 V60 Z' fill='currentColor' stroke='#0000ff' stroke-width='3'/>",
                      "<g transform='rotate(9)'><path d='M5 5 \(curves) Z' fill='currentColor' fill-rule='evenodd' stroke='#00ff00' stroke-width='2'/></g>"] {
            func source(_ step: Int) -> String {
                let other = "<path d='M50 5 L90 90 L10 90 Z' fill='currentColor'/>"
                func svg(_ body: String) -> String { "Svg(\"\"\"<svg viewBox=\"0 0 100 100\">\(body)</svg>\"\"\")" }
                let look = ".color(step >= 2 ? \"red\" : \"text\").frame(width: step >= 3 ? 61 : 40, height: step >= 3 ? 61 : 40).offset(x: step >= 1 ? 7.3 : 2, y: step >= 1 ? 3.7 : 2)"
                return """
                state step = \(step)
                ZStack(alignment: .topLeading) {
                    if step >= 4 { \(svg(other))\(look) } else { \(svg(shape))\(look) }
                }.frame(width: 100, height: 100).onTap { step = step + 1 }
                """
            }
            let click = ["--click", "50,50"], rest = ["--wait", "0.1", "--wait", "0.1"]
            var steps = rest, shots: [Data] = []
            for step in 0...4 {
                shots.append(try render(source(step)))
                XCTAssertEqual(try render(source(0), steps), shots[step], "step \(step)")
                steps += click + rest
            }
            XCTAssertEqual(Set(shots).count, 5)
        }
    }

    func testAShortDrawingIsKeptByItsNameUnlessItIsDashed() throws {
        func kept(_ attributes: String) throws -> UInt64 {
            let stage = try PaintStage("Svg(\"\"\"<svg viewBox=\"0 0 100 100\"><path d='M20 10 L80 10 L80 50 Z' \(attributes)/></svg>\"\"\").frame(width: 100, height: 100)")
            var names: [UInt64] = []
            stage.painter.overlays = { _ in
                names.append(loom_path_kept())
                return nil
            }
            _ = try stage.shot()
            return try XCTUnwrap(names.first)
        }
        XCTAssertNotEqual(try kept("fill='#ff0000'"), 0)
        XCTAssertEqual(try kept("fill='none' stroke='#ff0000' stroke-width='4' stroke-dasharray='6 4'"), 0)
    }

    func testAQuadraticCurveAfterCloseStartsAtTheSubpathStart() throws {
        let implicit = try shot("<path d='M20 10 L80 10 L80 50 Z Q50 90 20 90 Z' fill='#ff0000'/>")
        let explicit = try shot("<path d='M20 10 L80 10 L80 50 Z M20 10 Q50 90 20 90 Z' fill='#ff0000'/>")
        let triangle = try shot("<path d='M20 10 L80 10 L80 50 Z' fill='#ff0000'/>")
        XCTAssertEqual(implicit, explicit)
        XCTAssertNotEqual(implicit, triangle)
    }

    func testAViewDashesTheStrokesOfItsDrawing() throws {
        for group in ["", "opacity='0.5'"] {
            func line(_ attributes: String, _ modifiers: String = "", side: Int = 100) throws -> Data {
                let path = "<path d='M10 25 H40' stroke='#ff0000' stroke-width='6' fill='none' \(attributes)/>"
                let svg = "<svg viewBox=\"0 0 50 50\"><g \(group)>\(path)\(path)</g></svg>"
                return try render("ZStack { Svg(\"\"\"\(svg)\"\"\")\(modifiers).frame(width: \(side), height: \(side)).scale(\(100 / side)) }.frame(width: 100, height: 100)")
            }
            let dashed = try line("stroke-dasharray='6 4'"), moved = try line("stroke-dasharray='3 4 6 4 6 4 6 4'")
            XCTAssertEqual(Set([try line(""), dashed, moved, try line("", ".dash([6, 4])")]).count, 4, group)
            XCTAssertEqual(try line("", ".dash([12, 8])"), dashed, group)
            XCTAssertEqual(try line("", ".dash([6, 4])", side: 50), dashed, group)
            XCTAssertEqual(try line("stroke-dasharray='2 1' stroke-dashoffset='1'", ".dash([12, 8])"), dashed, group)
            XCTAssertEqual(try line("", ".dash([\"pattern\": [12, 8], \"phase\": 6])"), moved, group)
        }
    }

    func testStrokeKeyframesRunAlongTheStrokesOfADrawing() throws {
        for group in ["", "opacity='0.5'"] {
            func line(_ attributes: String, _ modifiers: String, _ tracks: String? = nil, width: Int = 6) throws -> Data {
                let path = "<path d='M10 25 H40' stroke='#ff0000' stroke-width='\(width)' fill='none' \(attributes)/>"
                let frames = tracks.map { ".keyframes(\($0), duration: 1, curve: \"linear\").scrub(by: 0.5)" } ?? ""
                return try render("Svg(\"\"\"<svg viewBox=\"0 0 50 50\"><g \(group)>\(path)\(path)</g></svg>\"\"\")\(modifiers)\(frames).frame(width: 100, height: 100)")
            }
            let trimmed = try line("", ".stroke(start: 0.25, end: 0.75)"), moved = try line("", ".dash([\"pattern\": [12, 8], \"phase\": 6])")
            XCTAssertEqual(try line("", "", "strokeStart: [0, 0.5], strokeEnd: [0.5, 1]"), trimmed, group)
            XCTAssertEqual(try line("", ".stroke(start: 0.25, end: 1)", "strokeEnd: [0.5, 1]"), trimmed, group)
            XCTAssertEqual(try line("", ".dash([12, 8])", "lineDashPhase: [0, 12]"), moved, group)
            XCTAssertEqual(try line("stroke-dasharray='6 4' stroke-dashoffset='1'", "", "lineDashPhase: [0, 12]"), moved, group)
            XCTAssertEqual(try line("", "", "lineWidth: [2, 6]"), try line("", "", width: 2), group)
            XCTAssertEqual(try line("", ".border(\"#0000ff\", 8)", "lineWidth: [2, 6]"), try line("", ".border(\"#0000ff\", 8)", width: 2), group)
            XCTAssertEqual(try line("", "", "lineWidth: [0, 0]"), try line("", ".stroke(end: 0)"), group)
        }
        func rails(_ width: Int, _ modifiers: String = "") throws -> Data {
            let lines = [20, 30].map { "<path d='M10 \($0) H40' stroke='#ff0000' stroke-width='\(width)' fill='none'/>" }.joined()
            return try render("Svg(\"\"\"<svg viewBox=\"0 0 50 50\"><g opacity='0.5'>\(lines)</g></svg>\"\"\")\(modifiers).frame(width: 100, height: 100)")
        }
        XCTAssertEqual(try rails(2, ".keyframes(lineWidth: [28, 28], duration: 1).scrub(by: 0)"), try rails(14))
    }

    func testDrawingsWithOtherDashesDoNotShareAPicture() throws {
        let path = "<path d='M10 25 H40' stroke='#ff0000' stroke-width='6'/>"
        let svg = "Svg(\"\"\"<svg viewBox=\"0 0 50 50\"><g opacity=\"0.5\">\(path)\(path)</g></svg>\"\"\")"
        let short = svg + ".dash([3, 2]).frame(width: 48, height: 48)", long = svg + ".dash([6, 4]).frame(width: 48, height: 48)"
        let grown = "ZStack { \(svg).dash([3, 2]).frame(width: 24, height: 24).scale(2) }.frame(width: 48, height: 48)"
        func pair(_ left: String, _ right: String) throws -> Data { try render("HStack(spacing: 0) {\n\(left)\n\(right)\n}.frame(width: 100, height: 100)") }
        XCTAssertNotEqual(try pair(short, long), try pair(short, short))
        XCTAssertEqual(try pair(short, grown), try pair(short, long))
    }

    func testAnEmptyClipPathHidesWhatItClips() throws {
        let kept = "<rect x='60' y='60' width='20' height='20' fill='#0000ff'/>"
        let expected = try shot(kept)
        for units in ["userSpaceOnUse", "objectBoundingBox"] {
            let empty = "<defs><clipPath id='c' clipPathUnits='\(units)'></clipPath></defs>"
            XCTAssertEqual(try shot(empty + "<rect width='40' height='40' fill='#ff0000' clip-path='url(#c)'/>" + kept), expected)
            XCTAssertEqual(try shot(empty + "<g clip-path='url(#c)'><rect width='40' height='40' fill='#ff0000'/><circle cx='30' cy='30' r='20'/></g>" + kept), expected)
        }
        let round = "<defs><clipPath id='c'></clipPath><clipPath id='r'><circle cx='20' cy='20' r='15'/></clipPath></defs>"
        XCTAssertEqual(try shot(round + "<g clip-path='url(#r)'><rect width='40' height='40' fill='#ff0000' clip-path='url(#c)'/></g>" + kept), expected)
        XCTAssertEqual(try shot(round + "<g clip-path='url(#r)'><g clip-path='url(#c)'><rect width='40' height='40' fill='#ff0000'/></g></g>" + kept), expected)
        XCTAssertNotEqual(try shot("<rect width='40' height='40' fill='#ff0000'/>" + kept), expected)
    }

    func testAnEmptyGroupWithAnEmptyClipKeepsTheRoundEdge() throws {
        let clips = "<defs><g id='e'></g><clipPath id='c'></clipPath><clipPath id='r'><circle cx='50' cy='50' r='40'/></clipPath></defs>"
        let filled = "<rect width='100' height='100' fill='#0000ff'/>"
        let round = try shot(clips + "<g clip-path='url(#r)'>\(filled)</g>")
        XCTAssertEqual(try shot(clips + "<g clip-path='url(#r)'><use href='#e' clip-path='url(#c)'/>\(filled)</g>"), round)
        XCTAssertNotEqual(try shot("<rect x='10' y='10' width='80' height='80' fill='#0000ff'/>"), round)
    }

    func testACurvedPathFillsItsFrame() throws {
        func drawn(_ modifier: String) throws -> Data {
            try render("ZStack { Path(\"M0 0 Q50 100 100 0 Z\").fill(.red)\(modifier).frame(width: 100, height: 50) }")
        }
        XCTAssertEqual(try drawn(""), try drawn(".contentMode(\"original\")"))
    }
}
