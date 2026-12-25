@testable import LoomDesktop
@testable import LoomRenderer
import CLoomHost
import LoomCompiler
import LoomCore
import XCTest

final class FractionalFrameTests: XCTestCase {
    private struct Film {
        let frame: (Double) -> Void
        let step: (Int) -> Bool
    }

    private static var film: Film?
    private let size = CGSize(width: 64, height: 44)

    private func draw(_ source: String, _ scale: Double, reuses: Bool = true, act: @escaping (Screen, Int) -> Bool = { _, _ in false }) throws -> TestPNG.Picture {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        var time = 0.0
        screen.painter.reusesRows = reuses
        screen.clock.uptime = { time }
        Self.film = Film(frame: { [size] in screen.frame(size, scale: $0, time: time) }, step: { step in
            time = Double(step + 1) / 60
            return act(screen, step)
        })
        defer { Self.film = nil }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(loom_host_capture(file.path, Float(size.width), Float(size.height), Float(scale), { _, _, scale, _ in FractionalFrameTests.film?.frame(Double(scale)) },
                                        { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { FractionalFrameTests.film?.step(Int($0)) ?? false }))
        return try XCTUnwrap(TestPNG.decode(try Data(contentsOf: file)))
    }

    private func page(_ view: String) -> String {
        "ZStack(alignment: .center) { \(view) }.frame(width: 64, height: 44).background(\"#ffffff\")"
    }

    private func edges(_ picture: TestPNG.Picture, _ ink: [Int], on under: [Int], down: Bool, at place: Int) -> [Double] {
        let channel = (0..<3).max { abs(ink[$0] - under[$0]) < abs(ink[$1] - under[$1]) }!
        let line = (0..<(down ? picture.height : picture.width)).map { i -> Double in
            let pixel = down ? i * picture.width + place : place * picture.width + i
            let color = (0..<3).map { Int(picture.rgba[pixel * 4 + $0]) }
            let share = Double(color[channel] - under[channel]) / Double(ink[channel] - under[channel])
            let isBetween = (0..<3).allSatisfy { abs(Double(color[$0] - under[$0]) - share * Double(ink[$0] - under[$0])) < 12 }
            return isBetween ? max(0, min(1, share)) : 0
        }
        guard let first = line.firstIndex(where: { $0 > 0.95 }), let last = line.lastIndex(where: { $0 > 0.95 }) else { return [] }
        return [Double(first) - (first > 0 ? line[first - 1] : 0), Double(last + 1) + (last + 1 < line.count ? line[last + 1] : 0)]
    }

    private let red = [208, 32, 32], white = [255, 255, 255], green = [160, 224, 192], blue = [48, 96, 208]

    func testEdgesLieWhereTheMacDrawsThem() throws {
        let box = "Rect().fill(\"#d02020\").frame(width: 40.796, height: 22.4)"
        let wide = "ZStack(alignment: .topLeading) { Rect().fill(\"#3060d0\").frame(width: 90, height: 60) }.frame(width: 40.796, height: 22.4)"
        func inside(_ child: String) -> String {
            "ZStack(alignment: .topLeading) { Rect().fill(\"#d02020\").frame(width: 10, height: 10)\(child).margin(leading: 3.3, top: 3.3) }.frame(width: 40.796, height: 22.4).background(\"#a0e0c0\")"
        }
        let whole = [11.602, 52.398, 10.8, 33.2]
        let cases: [(name: String, view: String, ink: [Int], under: [Int], at: [Double], mac: [Double: [Double]])] = [
            ("rect", box, red, white, [32, 22], [1: whole, 1.5: whole, 2: whole]),
            ("round", box + ".cornerRadius(7)", red, white, [32, 22], [1: whole, 1.5: whole, 2: whole]),
            ("clip", wide + ".clip()", blue, white, [32, 22], [1: [11.841, 52.396, 10.961, 33.198], 1.5: [11.762, 52.399, 10.905, 33.201], 2: [11.684, 52.399, 10.92, 33.198]]),
            ("round clip", wide + ".cornerRadius(7).clip()", blue, white, [32, 22], [1: [11.841, 52.396, 10.961, 33.198], 1.5: [11.762, 52.399, 10.905, 33.201], 2: [11.684, 52.399, 10.92, 33.198]]),
            ("fractional child", inside(".pixelSnap(false)"), red, green, [20, 19], [1: [14.901, 24.901, 14.099, 24.099], 1.5: [14.903, 24.903, 14.101, 24.101], 2: [14.901, 24.901, 14.099, 24.099]]),
            ("plain child", inside(""), red, green, [20, 19], [1: [14.604, 24.604, 13.802, 23.802], 1.5: [14.934, 24.934, 14.132, 24.132], 2: [15.102, 25.102, 14.299, 24.299]]),
            ("turned child", inside(".rotation(90)"), red, green, [20, 19], [1: [14.604, 24.604, 13.802, 23.802], 1.5: [14.934, 24.934, 14.132, 24.132], 2: [15.102, 25.102, 14.299, 24.299]]),
            ("scaled child", inside(".scale(1.2)"), red, green, [20, 19], [1: [13.604, 25.604, 12.802, 24.802], 1.5: [13.934, 25.934, 13.132, 25.132], 2: [14.102, 26.102, 13.299, 25.299]]),
        ]
        for (name, view, ink, under, at, mac) in cases {
            for (scale, places) in mac {
                func drawn(_ modifier: String) throws -> [Double] {
                    let picture = try draw(page(view + modifier), scale)
                    return edges(picture, ink, on: under, down: false, at: Int(at[1] * scale)) + edges(picture, ink, on: under, down: true, at: Int(at[0] * scale))
                }
                let found = try drawn(".pixelSnap(false)")
                XCTAssertEqual(found.count, 4, "\(name) at \(scale)x")
                for (found, place) in zip(found, places) { XCTAssertEqual(found, place * scale, accuracy: 0.15, "\(name) at \(scale)x") }
                guard under == white else { continue }
                for edge in try drawn("") { XCTAssertEqual(edge, edge.rounded(), accuracy: 0.02, "\(name) at \(scale)x") }
            }
        }
    }

    func testAChildKeepsItsDistanceToTheDrawnParent() throws {
        for (scale, tie) in [(1, 3.5), (1.25, 2.8)] {
            let holder = "ZStack(alignment: .topLeading) { Rect().fill(\"#d02020\").frame(width: 12, height: 12).pixelSnap(false).margin(leading: 3.25, top: 3.25) }.frame(width: 28, height: 24).background(\"#3060d0\").margin(leading: \(tie), top: \(tie))"
            let cases = [
                (holder, white),
                ("ZStack(alignment: .topLeading) { \(holder) }.frame(width: 50, height: 36).background(\"#a0e0c0\").pixelSnap(false).margin(leading: 4.25, top: 4.25)", green),
            ]
            for (view, under) in cases {
                let picture = try draw("ZStack(alignment: .topLeading) { \(view) }.frame(width: 64, height: 44).background(\"#ffffff\")", scale)
                for down in [false, true] {
                    let parent = edges(picture, blue, on: under, down: down, at: Int(26 * scale)), child = edges(picture, red, on: blue, down: down, at: Int(13 * scale))
                    XCTAssertEqual(try XCTUnwrap(child.first) - XCTUnwrap(parent.first), 3.25 * scale, accuracy: 0.02, "\(scale)x \(view)")
                }
            }
        }
    }

    private func center(_ picture: TestPNG.Picture) -> (x: Double, y: Double) {
        var (x, y, all) = (0.0, 0.0, 0.0)
        for i in 0..<picture.width * picture.height {
            let weight = Double(765 - Int(picture.rgba[i * 4]) - Int(picture.rgba[i * 4 + 1]) - Int(picture.rgba[i * 4 + 2]))
            (x, y, all) = (x + weight * Double(i % picture.width), y + weight * Double(i / picture.width), all + weight)
        }
        return (x / all, y / all)
    }

    func testContentMovesByPartsOfAPixel() throws {
        let views = [
            "Text(\"Hamburg\").font(size: 13).color(\"#000000\")",
            "Path(\"M0 0 L20 0 L10 10 Z\").fill(\"#208040\").frame(width: 20, height: 12)",
            "Svg(\"\"\"<svg viewBox=\"0 0 10 10\"><circle cx='5' cy='5' r='4' fill='#0000ff'/></svg>\"\"\").frame(width: 20, height: 20)",
            "ZStack(alignment: .topLeading) { Text(\"Hi\").font(size: 12).color(\"#000000\") }.frame(width: 30, height: 20).cornerRadius(6).clip().background(\"#a0e0c0\")",
            "ZStack(alignment: .topLeading) { ZStack(alignment: .topLeading) { Text(\"Hi\").font(size: 12).color(\"#000000\") }.margin(leading: 3) }.frame(width: 30, height: 20).background(\"#a0e0c0\")",
        ]
        for scale in [1, 1.5, 2.0] {
            for view in views {
                func place(_ x: Double, _ y: Double, _ modifier: String) throws -> (x: Double, y: Double) {
                    center(try draw("ZStack(alignment: .topLeading) { \(view)\(modifier).margin(leading: \(x), top: \(y)) }.frame(width: 64, height: 44).background(\"#ffffff\")", scale))
                }
                let whole = try place(4, 6, ".pixelSnap(false)"), moved = try place(4 + 0.3 / scale, 6 + 0.4 / scale, ".pixelSnap(false)")
                XCTAssertEqual(moved.x - whole.x, 0.3, accuracy: 0.06, "\(view) at \(scale)x")
                XCTAssertEqual(moved.y - whole.y, 0.4, accuracy: 0.06, "\(view) at \(scale)x")
                let plain = try place(4, 6, "")
                XCTAssertEqual(whole.x, plain.x, accuracy: 0.001)
                XCTAssertEqual(whole.y, plain.y, accuracy: 0.001)
            }
        }
    }

    func testViewsWithoutTheModifierStayAsTheyWere() throws {
        let views = """
        ZStack(alignment: .topLeading) {
            Text("Ham").font(size: 13).color("#000000").margin(leading: 3.3, top: 2.4)
            Rect().fill("#d02020").frame(width: 10.4, height: 10.3).cornerRadius(3).margin(leading: 33.3, top: 3.3)
            ZStack { Rect().fill("#3060d0").frame(width: 90, height: 60) }.frame(width: 20.6, height: 11.3).cornerRadius(4).clip().margin(leading: 6.7, top: 24.4)
        }
        """
        for scale in [1, 1.25, 1.5, 2] {
            func shown(_ modifier: String) throws -> [UInt8] {
                try draw("ZStack(alignment: .topLeading) { \(views); Rect().fill(\"#ffffff\").frame(width: 4, height: 4)\(modifier).margin(leading: 58, top: 38) }.frame(width: 64, height: 44).background(\"#ffffff\")", scale).rgba
            }
            XCTAssertEqual(try shown(".pixelSnap(false)"), try shown(""), "\(scale)x")
        }
    }

    func testAMovedViewLeavesNoTraces() throws {
        func source(_ x: String) -> String {
            """
            state x = \(x)
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) { Text("Hi").font(size: 12).color("#000000") Rect().fill("#d02020").frame(width: 8.5, height: 8.5).margin(leading: 16.3, top: 3.3) }
                    .frame(width: 30.5, height: 17.3).background("#a0e0c0").pixelSnap(false).margin(leading: x, top: 5 + x / 2)
            }
            .frame(width: 64, height: 44).background("#ffffff")
            """
        }
        for scale in [1, 1.5, 2.0] {
            let moved = try draw(source("2.3"), scale) { screen, step in
                guard step < 5 else { return false }
                screen.change(0) { $0.set("x", .double([9.8, 3.1, 20.45, 7.75, 12.6][step])) }
                return true
            }
            XCTAssertEqual(moved.rgba, try draw(source("12.6"), scale).rgba, "\(scale)x")
            XCTAssertNotEqual(moved.rgba, try draw(source("12.4"), scale).rgba, "\(scale)x")
        }
    }

    func testScrolledRowsLookLikePaintedOnes() throws {
        let source = """
        ScrollView {
            VStack(spacing: 3.3) {
                for i in range(20) key i {
                    HStack(spacing: 4) {
                        Text("Row " + i).font(size: 11).color("#000000").pixelSnap(false)
                        ZStack { Rect().fill("#d02020").frame(width: 9.5, height: 7.4).pixelSnap(false) }.frame(width: 12, height: 10)
                    }
                    .padding(2).background("#a0e0c0")
                }
            }
        }
        .frame(width: 64, height: 44).background("#ffffff")
        """
        for scale in [1, 1.5, 2.0] {
            for steps in [3, 8, 13] {
                func scrolled(_ reuses: Bool) throws -> [UInt8] {
                    try draw(source, scale, reuses: reuses) { screen, step in
                        guard step < steps else { return false }
                        screen.scroll(CGPoint(x: 20, y: 20), dx: 0, dy: step % 5 == 4 ? 3.7 : -6.3, precise: true)
                        return true
                    }.rgba
                }
                XCTAssertEqual(try scrolled(true), try scrolled(false), "step \(steps) at \(scale)x")
            }
        }
    }

    func testThePointerMeetsTheFractionalFrame() throws {
        let screen = try Screen(document: LoomCompiler.compile(page("Rect().fill(\"#d02020\").frame(width: 40.796, height: 22.4).pixelSnap(false).id(\"box\")")), title: "", size: size, state: [:])
        _ = screen.session.layout(in: size)
        func meets(_ x: Double) -> Bool { screen.hit(CGPoint(x: x, y: 20)) { $0.style.id == "box" } != nil }
        XCTAssertEqual([11.55, 11.65, 52.35, 52.45].map(meets), [false, true, true, false])
    }
}
