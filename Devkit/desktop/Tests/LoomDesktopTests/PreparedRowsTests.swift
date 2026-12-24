#if os(Linux) || os(Windows)
@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class PreparedRowsTests: XCTestCase {
    private let size = CGSize(width: 420, height: 400)
    private let point = CGPoint(x: 210, y: 200)
    private var now = 0.0

    private func open() throws -> Screen {
        let words = Array(repeating: "lantern harbour тихий copper مرحبا signal", count: 6).joined(separator: " ")
        let rows = (0..<60).map { row -> Value in
            let spans = (0..<6).map { index -> Value in
                var span: [String: Value] = ["text": .string("row \(row) part \(index) \(words). ")]
                if index == 1 { span["weight"] = .string("semibold") }
                if index == 2 { span["italic"] = .bool(true) }
                if index == 3 { span["code"] = .bool(true) }
                if index == 4 { span["link"] = .string("https://example.com/\(row)") }
                if index == 5 { span["background"] = .string("accent@0.15") }
                return .record(LoomRecord(span))
            }
            let quote: Value = .record(["id": .string("code\(row)"), "code": .bool(true), "header": .string("Swift")])
            let code = Value.record(["text": .string("let value = compute(\(row))\nlet other = value"), "mono": .bool(true), "quote": quote])
            return .record(["id": .int(row), "name": .string("Sender \(row)"), "spans": .list(spans), "code": .list([code])])
        }
        let source = """
        state messages = []
        ScrollView {
            List(spacing: 10) {
                for m in messages key m.id {
                    VStack(alignment: .leading) {
                        Text(m.name)
                        Text(spans: m.spans).markdown(.rich).font(size: 14).lineHeight(1.35).fillWidth()
                        Text(spans: m.code).font(size: 12).padding(5).fillWidth()
                    }.fillWidth()
                }
            }.fillWidth()
        }.fillWidth().fillHeight()
        """
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: ["messages": .list(rows)])
        screen.clock.uptime = { [unowned self] in self.now }
        frame(screen)
        return screen
    }

    private func frame(_ screen: Screen) {
        now += 1.0 / 60
        screen.frame(size, scale: 1, time: now)
    }

    private func scroll(_ screen: Screen, _ dy: Double) {
        _ = screen.scroll(point, dx: 0, dy: dy, precise: true)
        frame(screen)
    }

    private func span(_ screen: Screen) throws -> ClosedRange<Int> {
        try XCTUnwrap(screen.runtime.lazyForEaches.first?.realizedSpan)
    }

    func testARowThatAppearsWasShapedInEarlierFrames() throws {
        let screen = try open()
        for _ in 0..<12 { scroll(screen, -20) }
        var appeared = 0
        for _ in 0..<150 {
            let last = try span(screen).upperBound, laid = screen.type.laidUnits
            scroll(screen, -20)
            guard try span(screen).upperBound > last else { continue }
            appeared += 1
            XCTAssertEqual(screen.type.laidUnits, laid, "row \(last + 1) laid text out in the frame that showed it")
        }
        XCTAssertGreaterThan(appeared, 4)
    }

    func testAFrameTakesOneStepAndARestingListNone() throws {
        let screen = try open()
        XCTAssertEqual(screen.prepared.stepsDone, 0)
        for _ in 0..<60 {
            let before = screen.prepared.stepsDone
            scroll(screen, -20)
            XCTAssertLessThanOrEqual(screen.prepared.stepsDone - before, 1)
        }
        XCTAssertGreaterThan(screen.prepared.stepsDone, 6)
        XCTAssertLessThanOrEqual(screen.prepared.held.count, PreparedRows.fewestRows * PreparedRows.viewportsAhead)
        let done = screen.prepared.stepsDone, held = screen.prepared.held
        for _ in 0..<20 { frame(screen) }
        XCTAssertEqual(screen.prepared.stepsDone, done)
        XCTAssertEqual(screen.prepared.held, held)
    }

    func testTurningRoundDropsThePreparedRows() throws {
        let screen = try open()
        for _ in 0..<100 { scroll(screen, -20) }
        let below = try span(screen).upperBound
        XCTAssertFalse(screen.prepared.held.isEmpty)
        XCTAssertTrue(screen.prepared.held.allSatisfy { $0 > below })
        scroll(screen, 20)
        let above = try span(screen).lowerBound
        XCTAssertTrue(screen.prepared.held.allSatisfy { $0 < above })
    }

    func testEveryFrameLooksAsWithoutPreparing() throws {
        let screen = try open(), plain = try open()
        let fling = Array(repeating: -45.0, count: 30) + Array(repeating: 0.0, count: 4) + Array(repeating: -25.0, count: 20)
        let moves = fling + Array(repeating: 45.0, count: 20) + Array(repeating: -45.0, count: 10)
        for (index, dy) in moves.enumerated() {
            plain.prepared = PreparedRows()
            for each in [screen, plain] {
                if dy != 0 { _ = each.scroll(point, dx: 0, dy: dy, precise: true) }
                frame(each)
            }
            let area = CGRect(origin: .zero, size: size)
            let shown = try XCTUnwrap(screen.picture(in: area, scale: 1)), expected = try XCTUnwrap(plain.picture(in: area, scale: 1))
            XCTAssertEqual(shown.pixels, expected.pixels, "frame \(index)")
        }
        XCTAssertGreaterThan(screen.prepared.stepsDone, 12)
        XCTAssertEqual(plain.prepared.stepsDone, 0)
    }
}
#endif
