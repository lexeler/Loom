@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class RingTests: XCTestCase {
    private let ring = "M30 1A29 29 0 1 1 30 59A29 29 0 1 1 30 1Z", arcs = "M32 1A29 29 0 0 1 58 38M56 43A29 29 0 0 1 4 43"
    private let square = "M21 1H39A20 20 0 0 1 59 21V39A20 20 0 0 1 39 59H21A20 20 0 0 1 1 39V21A20 20 0 0 1 21 1Z", corner = "M2 50L30 -6L58 50"

    private func pixels(_ source: String, _ time: Double = 0) throws -> [UInt8] {
        try XCTUnwrap(TestPNG.decode(PaintStage(source, CGSize(width: 90, height: 80)).shot(0, time))).rgba
    }

    private func difference(_ a: [UInt8], _ b: [UInt8]) -> Int { zip(a, b).map { abs(Int($0) - Int($1)) }.max() ?? 255 }

    func testAStrokedMaskPaintsTheSameRingAsAMaskedPicture() throws {
        let paints = [
            ".gradient(colors: [\"#34C76F\", \"#3DA1FD\"], angle: 90)", ".gradient(colors: [\"#ff0000\", \"#00ff00\", \"#0000ff\"], angle: 30)",
            ".gradient(colors: [\"#ff0000\", \"#00ff00\", \"#0000ff\"], stops: [0.2, 0.3, 0.9], angle: 200)", ".gradient(colors: [\"#ff000080\", \"#0000ff\"], angle: 0)",
            ".gradient(type: \"radial\", colors: [\"#ff0000\", \"#0000ff\"])", ".gradient(type: \"conic\", colors: [\"#ff0000\", \"#0000ff\"])", ".fill(\"#3DA1FD\")", ".fill(\"#3DA1FD80\")",
        ]
        for (index, paint) in paints.enumerated() {
            for (path, width) in [(ring, 2.0), (arcs, 2), (square, 2), (corner, 6)] {
                for place in ["", ".offset(x: 3.3, y: 4.6)", ".scale(1.2)", ".opacity(0.5)"] {
                    func view(_ mask: String) -> String { "ZStack { Rect()\(paint).frame(width: 60, height: 60)\(mask)\(place) }.frame(width: 90, height: 80)" }
                    let picture = "Path(\"\(path)\").contentMode(\"original\").border(\"#FFFFFFFF\", \(width)).lineCap(\"round\").frame(width: 60, height: 60)"
                    let masked = try pixels(view(".mask { \(picture) }")), drawn = try pixels(view(".mask(path: \"\(path)\", stroke: \(width), cap: \"round\")"))
                    XCTAssertGreaterThan(Set(masked).count, 8)
                    XCTAssertLessThanOrEqual(difference(masked, drawn), 2, "\(index) \(path) \(place)")
                }
            }
        }
    }

    func testAGradientKeepsItsPlaceOnOpenEndsCornersAndLoosePoints() throws {
        let paint = ".gradient(colors: [\"#ff0000\", \"#0000ff\"], angle: 30)", loose = "M30 1A29 29 0 1 1 30 59M100 100"
        for (path, cap, join) in [("M10 20L50 20", "butt", "miter"), ("M5 50L30 5L55 50", "butt", "round"), ("M5 50L30 5L55 50", "round", "bevel"), ("M5 50L30 5L55 50Z", "butt", "bevel"), (arcs, "square", "round"), (loose, "round", "round")] {
            func view(_ mask: String) -> String { "ZStack { Rect()\(paint).frame(width: 60, height: 60)\(mask) }.frame(width: 90, height: 80)" }
            let picture = "Path(\"\(path)\").contentMode(\"original\").border(\"#FFFFFFFF\", 8).lineCap(\"\(cap)\").lineJoin(\"\(join)\").frame(width: 60, height: 60)"
            let drawn = try pixels(view(".mask(path: \"\(path)\", stroke: 8, cap: \"\(cap)\", join: \"\(join)\")"))
            XCTAssertLessThanOrEqual(difference(try pixels(view(".mask { \(picture) }")), drawn), 2, "\(path) \(cap) \(join)")
        }
    }

    func testAMovingRingIsPaintedLikeAStillOne() throws {
        let gradient = "Rect().gradient(colors: [\"#34C76F\", \"#3DA1FD\"], angle: 90)", solid = "Rect().fill(\"#3DA1FD\")"
        for (still, moving) in [
            (gradient + ".frame(width: 60, height: 60).mask(path: \"\(ring)\", stroke: 4)", gradient + ".frame(width: 60, height: 60).mask(path: \"\(ring)\", stroke: 2).keyframes(lineWidth: [2, 6], duration: 2, curve: \"linear\")"),
            (gradient + ".frame(width: 60, height: 60).mask(path: \"\(ring)\", stroke: 2).scale(1.5)", gradient + ".frame(width: 60, height: 60).mask(path: \"\(ring)\", stroke: 2).keyframes(scale: [1, 2], duration: 2, curve: \"linear\")"),
            ("Rect().fill(\"#FF8000\").frame(width: 60, height: 60).mask(path: \"\(ring)\", stroke: 2)", solid + ".frame(width: 60, height: 60).mask(path: \"\(ring)\", stroke: 2).keyframes(foreground: [\"#FF8000\", \"#FF8000\"], duration: 2)"),
        ] {
            func view(_ ring: String) -> String { "ZStack { \(ring) }.frame(width: 90, height: 80)" }
            XCTAssertLessThanOrEqual(difference(try pixels(view(still)), try pixels(view(moving), 1)), 2, moving)
        }
        for track in ["strokeEnd: [0, 1]", "strokeStart: [0.2, 0.6]"] {
            func view(_ mask: String) -> String { "ZStack { Rect().gradient(colors: [\"#34C76F\", \"#3DA1FD\"], angle: 0).frame(width: 60, height: 60)\(mask) }.frame(width: 90, height: 80)" }
            let picture = "Path(\"\(ring)\").contentMode(\"original\").border(\"#FFFFFFFF\", 2).lineCap(\"round\").frame(width: 60, height: 60).keyframes(\(track), duration: 2, curve: \"linear\")"
            let drawn = try pixels(view(".mask(path: \"\(ring)\", stroke: 2, cap: \"round\").keyframes(\(track), duration: 2, curve: \"linear\")"), 1)
            XCTAssertLessThanOrEqual(difference(try pixels(view(".mask { \(picture) }"), 1), drawn), 2, track)
        }
    }

    func testARippleIsShownInsideAStrokedMask() throws {
        for paint in [".fill(\"#00ff00\")", ".gradient(colors: [\"#00ff00\", \"#0000ff\"])"] {
            let stage = try PaintStage("ZStack { Rect()\(paint).ripple(\"#ff0000\").frame(width: 60, height: 60).mask(path: \"\(ring)\", stroke: 8) }.frame(width: 90, height: 80)", CGSize(width: 90, height: 80))
            let still = try XCTUnwrap(TestPNG.decode(stage.shot(0))).rgba
            stage.painter.ripples.begin(stage.session.layout(in: stage.size).children[0], at: CGPoint(x: 30, y: 5), time: 0)
            XCTAssertGreaterThan(difference(still, try XCTUnwrap(TestPNG.decode(stage.shot(0.2))).rgba), 100, paint)
        }
    }

    func testTurnedOutlinesAreDrawnAsTheyAre() throws {
        let line = "Path(\"\(ring)\").contentMode(\"original\").border(\"#3DA1FD\", 2).lineCap(\"round\").frame(width: 60, height: 60)"
        let moving = line + ".stroke(start: 0, end: 0.0333).keyframes(strokeStart: [0, 0.0333, 0.0333, 0], times: [0, 0.45, 0.55, 1], duration: 2.5, repeat: true, curve: \"linear\")"
        let turning = ".keyframes(rotation: [0, 360], duration: 4, repeat: true, curve: \"linear\")"
        for (inside, around) in [(moving, ".replicate(count: 30, rotation: 12, delay: 0.025)" + turning), (line + ".rotation(20)", ".opacity(0.5).rotation(30)"), (line, ".cornerRadius(20).clip().rotation(30)"), (line, ".scale(x: 1.4, y: 0.8)")] {
            func view(_ other: String) -> String { "ZStack { ZStack { \(inside) }.frame(width: 60, height: 60)\(other)\(around) }.frame(width: 90, height: 80)" }
            for time in [0, 0.4, 1.3, 2.2] {
                let drawn = try pixels(view(""), time)
                XCTAssertGreaterThan(Set(drawn).count, 8)
                XCTAssertEqual(difference(drawn, try pixels(view(".hoverColor(\"card\")"), time)), 0, "\(around) \(time)")
            }
        }
    }

    func testOnlyPlainOutlinesTurnWithoutAPicture() throws {
        let line = "Path(\"\(ring)\").border(\"#3DA1FD\", 2).frame(width: 60, height: 60)"
        func turns(_ view: String) throws -> Bool {
            let stage = try PaintStage("ZStack { \(view) }.frame(width: 90, height: 80)")
            _ = stage.frame(0)
            let view = stage.session.layout(in: stage.size).children[0]
            return stage.painter.turnsExactly(view, stage.painter.look(view), nil)
        }
        for view in [line, "ZStack { \(line) }", "ZStack { ZStack { \(line)\n\(line).rotation(30) }\n\(line) }.replicate(count: 3, rotation: 30)", "ZStack { \(line)\nText(\"A\").hidden(true) }"] {
            XCTAssertTrue(try turns(view), view)
        }
        for change in [".shadow(radius: 4)", ".blur(2)", ".blend(\"multiply\")", ".mask(\"circle\")", ".backdrop(\"blur\")"] {
            XCTAssertFalse(try turns(line + change), change)
            XCTAssertFalse(try turns("ZStack { \(line) }" + change), change)
            XCTAssertFalse(try turns("ZStack { \(line + change) }"), change)
        }
        for view in ["Text(\"A\")", "ZStack { \(line)\nText(\"A\") }", "ZStack { \(line) }.background(\"card\")", "ZStack { \(line) }.clip()", "ZStack { \(line) }.hoverColor(\"card\")", "Rect().fill(\"card\").frame(width: 20, height: 20)"] {
            XCTAssertFalse(try turns(view), view)
        }
    }
}
