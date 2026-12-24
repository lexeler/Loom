@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import LoomCore
import XCTest

final class RowReplayTests: XCTestCase {
    private struct Film {
        let size: CGSize
        let scale: Float
        let frame: (Double) -> Void
        let step: (Int) -> Bool
    }

    private static var film: Film?

    private func picture(_ film: Film) throws -> Data {
        Self.film = film
        defer { Self.film = nil }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(loom_host_capture(file.path, Float(film.size.width), Float(film.size.height), film.scale, { _, _, scale, _ in RowReplayTests.film?.frame(Double(scale)) },
                                        { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { RowReplayTests.film?.step(Int($0)) ?? false }))
        return try Data(contentsOf: file)
    }

    private let source = """
    state rows = []
    state ink = "text"
    ScrollView {
        VStack(spacing: 6) {
            for row in rows key row.id {
                HStack(spacing: 8) {
                    Circle().fill("accent").frame(width: 28, height: 28)
                    VStack(alignment: "leading", spacing: 3) {
                        Text(row.title).font(size: 13, weight: "bold")
                        Text(row.body).font(size: 12).color("secondary")
                        Text("plain")
                        if row.id % 4 == 0 { Text("slanted").font(size: 11).transform(matrix: [1, 0.2, 0, 1, 4, 0]) }
                        if row.id % 4 == 2 { HStack(spacing: 4) { for n in [1, 2] key n { HStack { Rect().fill("accent").frame(width: 6 + n, height: 8) } } }.replicate(count: 3, x: 30, opacity: -0.2) }
                        if row.id % 4 == 3 { Text("round the edge").font(size: 10).frame(width: 90, height: 40).alongPath(radius: 12, speed: 20) }
                        if row.live > 0 { Text("live").font(size: 11).keyframes(opacity: [1, 0.2, 1], duration: 0.4, repeat: true, restart: row.live) }
                        ZStack { Rect().fill("red").frame(width: 60, height: 20) Text("cut off here") }.frame(width: 40, height: 14).cornerRadius(5).clip()
                    }
                    .padding(8).background("surface").cornerRadius(10).border("separator", width: 1)
                }
                .padding(4).hoverColor("highlight").animation(0.2)
            }
        }
    }
    .color(ink).fillWidth().fillHeight().id("feed")
    """

    private func rows(_ count: Int, edited: Int? = nil) -> Value {
        .list((0..<count).map { i in
            .record(["id": .int(i), "title": .string("Row \(i)"), "body": .string(i == edited ? "edited" : String(repeating: "word \(i) ", count: 1 + i % 5)), "live": .int(i % 4 == 1 ? (i == 25 && edited != nil ? 2 : 1) : 0)])
        })
    }

    private func slide(reuses: Bool) throws -> (picture: Data, replayed: Int) {
        let size = CGSize(width: 260, height: 300), list = try Screen(document: LoomCompiler.compile("ScrollView { VStack { for i in range(0, 20) key i { HStack { Text(\"Album \" + i) Spacer() }.padding(10).fillWidth() } } }"), title: "", size: size, state: [:])
        let screen = try Screen(document: LoomCompiler.compile("state x = 220\nMedia(\"list\").frame(width: 260, height: 300).offset(x: x)"), title: "", size: size, state: [:])
        screen.embedded = { $0 == "list" ? list : nil }
        list.painter.reusesRows = reuses
        var time = 0.0
        screen.clock.uptime = { time }
        let picture = try picture(Film(size: size, scale: 1, frame: { screen.frame(size, scale: $0, time: time) }, step: { step in
            guard step < 14 else { return false }
            time = Double(step + 1) / 60
            screen.change(0) { $0.set("x", .int(max(0, 200 - step * 20))) }
            return true
        }))
        return (picture, list.painter.replayed)
    }

    func testRowsOfAListThatSlidesIntoTheWindowAreNotCutOff() throws {
        let painted = try slide(reuses: false), reused = try slide(reuses: true)
        XCTAssertEqual(painted.replayed, 0)
        XCTAssertGreaterThan(reused.replayed, 0)
        XCTAssertEqual(painted.picture, reused.picture)
    }

    private func feed(_ change: String = "", steps: Int, scale: Float, reuses: Bool) throws -> (picture: Data, replayed: Int) {
        let size = CGSize(width: 260, height: 300), source = source.replacingOccurrences(of: ".padding(4)", with: ".padding(4)" + change)
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: ["rows": rows(30)])
        var time = 0.0
        screen.painter.reusesRows = reuses
        screen.clock.uptime = { time }
        let picture = try picture(Film(size: size, scale: scale, frame: { screen.frame(size, scale: $0, time: time) }, step: { step in
            guard step < steps else { return false }
            time = Double(step + 1) / 60
            screen.scroll(CGPoint(x: 100, y: 100), dx: 0, dy: step % 9 == 8 ? 11.3 : step % 5 == 4 ? -3.7 : -6, precise: true)
            switch step {
            case 8: screen.change(0) { $0.set("rows", self.rows(30, edited: 2)) }
            case 14: screen.move(CGPoint(x: 120, y: 90), held: false)
            case 20: screen.change(0) { $0.set("ink", "accent") }
            case 26: screen.repaint(dark: true)
            case 32: screen.change(0.2) { $0.set("rows", self.rows(31, edited: 3)) }
            default: break
            }
            return true
        }))
        return (picture, screen.painter.replayed)
    }

    func testReplayedRowsLookLikePaintedOnes() throws {
        for scale in [Float(1), 2] {
            for steps in [3, 7, 9, 13, 15, 18, 21, 25, 27, 31, 33, 37, 48] {
                let painted = try feed(steps: steps, scale: scale, reuses: false), replayed = try feed(steps: steps, scale: scale, reuses: true)
                XCTAssertEqual(painted.replayed, 0)
                XCTAssertGreaterThan(replayed.replayed, 0)
                XCTAssertEqual(replayed.picture, painted.picture, "step \(steps) at \(scale)x")
            }
        }
    }

    func testARowWithAMatrixIsPaintedInEveryFrame() throws {
        for matrix in ["[1.1, 0, 0, 1.1, 8, 0]", "[1, 0.1, 0, 0.9, 0, 0]"] {
            let change = ".transform(matrix: \(matrix))"
            for steps in [9, 33] {
                let painted = try feed(change, steps: steps, scale: 1, reuses: false), shown = try feed(change, steps: steps, scale: 1, reuses: true)
                XCTAssertEqual(shown.replayed, 0)
                XCTAssertEqual(shown.picture, painted.picture, "\(matrix) step \(steps)")
            }
        }
    }

    private func overflowing(_ row: String, reuses: Bool) throws -> (picture: Data, replayed: Int) {
        let size = CGSize(width: 120, height: 200)
        let document = try LoomCompiler.compile("ScrollView { for n in \(Array(0..<20)) key n { VStack(alignment: \"leading\") { \(row) }.frame(width: 80, height: 30) } }.fillWidth().fillHeight()")
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        screen.painter.reusesRows = reuses
        let picture = try picture(Film(size: size, scale: 1, frame: { screen.frame(size, scale: $0, time: 1) }, step: { step in
            screen.scroll(CGPoint(x: 60, y: 60), dx: 0, dy: -2, precise: true)
            return step < 16
        }))
        return (picture, screen.painter.replayed)
    }

    func testAChildPastTheWindowComesBackWithItsRow() throws {
        let spacer = "Spacer().frame(width: 10, height: 34)"
        for child in ["Rect().fill(\"red\").frame(width: 30, height: 12)", "Rect().fill(\"linear 0 #ff0000 #0000ff\").frame(width: 30, height: 12)", "Circle().fill(\"accent\").frame(width: 12, height: 12)", "Text(\"below\")"] {
            let row = spacer + " " + child, painted = try overflowing(row, reuses: false), replayed = try overflowing(row, reuses: true)
            XCTAssertGreaterThan(replayed.replayed, 0, child)
            XCTAssertEqual(replayed.picture, painted.picture, child)
        }
    }
}
