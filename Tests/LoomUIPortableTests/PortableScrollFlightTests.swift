#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class PortableScrollFlightTests: XCTestCase {
    private let height: CGFloat = 200
    private var time = 0.0
    private var answers: [Bool] = []

    override func setUp() {
        super.setUp()
        let now = LoomHostMotion.now, still = LoomPortableInput.shared.reducesMotion
        time = max(now(), LoomHostMotion.latest)
        LoomHostMotion.now = { self.time }
        answers = []
        addTeardownBlock {
            LoomHostMotion.now = now
            LoomPortableInput.shared.reducesMotion = still
        }
    }

    private func numbers(_ keys: [Int]) -> Value { .list(keys.map { .int($0) }) }

    private func open(_ count: Int = 5000, at offset: CGFloat = 0, row: String = "Rect().fillWidth().frame(height: 20)", scroller: String = "ScrollView") throws -> (view: LoomView, list: Element) {
        let source = """
        state rows = []
        state tall = -1
        \(scroller) { List(spacing: 0) { for row in rows key row { \(row).id("row" + str(row)) } } }.fillWidth().fillHeight().id("list")
        """
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), initialState: ["rows": numbers(Array(0..<count))],
                            frame: CGRect(x: 0, y: 0, width: 100, height: height), trust: .app)
        let list = try XCTUnwrap(view.firstScroll())
        view.scroll(list, toOffset: offset, animated: false)
        view.updateNow()
        return (view, list)
    }

    private func frame(_ view: LoomView, after interval: Double = 0) {
        time += interval
        view.advanceScrolling()
        view.updateIfPending()
    }

    private func fly(_ page: (view: LoomView, list: Element), to offset: CGFloat, duration: Double = 1) {
        page.view.scroll(page.list, toOffset: offset, animated: true, duration: duration, timing: .named("linear")) { self.answers.append($0) }
    }

    private func place(_ id: String, in page: (view: LoomView, list: Element)) -> CGFloat? {
        page.view.element(id: id).map { page.view.rect(of: $0).minY - page.view.rect(of: page.list).minY }
    }

    private func built(_ view: LoomView) -> Set<Int> {
        let rows = view.runtime.lazyForEaches[0].lazyRows ?? []
        return Set(rows.indices.filter { rows[$0] != nil })
    }

    func testAFarScrollStartsOneViewportAwayAndBuildsOnlyWhatItShows() throws {
        for (from, to) in [(CGFloat(90_000), CGFloat(0)), (0, 90_000), (0, 99_800)] {
            let page = try open(at: from)
            answers = []
            var rows: Set<Int> = [], before = built(page.view), offsets: [CGFloat] = []
            page.view.scroll(page.list, toOffset: to, animated: true) { self.answers.append($0) }
            for _ in 0..<24 {
                frame(page.view, after: 1.0 / 60)
                let now = built(page.view)
                rows.formUnion(now.subtracting(before))
                before = now
                offsets.append(page.list.scrollOffset.y)
            }
            XCTAssertLessThanOrEqual(offsets.map { abs($0 - to) }.max() ?? 0, height, "\(from) \(to)")
            XCTAssertEqual(offsets, from < to ? offsets.sorted() : offsets.sorted(by: >), "\(from) \(to)")
            XCTAssertGreaterThan(Set(offsets).count, 5, "\(from) \(to)")
            XCTAssertLessThan(rows.count, 80, "\(from) \(to)")
            XCTAssertEqual(page.list.scrollOffset.y, to)
            XCTAssertEqual(answers, [true])
            XCTAssertNil(page.view.scrollFlight(of: page.list))
        }
    }

    func testANearScrollCoversItsWholeWay() throws {
        let page = try open(at: 100)
        fly(page, to: 300)
        frame(page.view)
        XCTAssertEqual(page.list.scrollOffset.y, 100)
        frame(page.view, after: 0.25)
        XCTAssertEqual(page.list.scrollOffset.y, 150, accuracy: 0.5)
        frame(page.view, after: 0.75)
        XCTAssertEqual(page.list.scrollOffset.y, 300)
        XCTAssertEqual(answers, [true])
    }

    func testRowsThatArriveOrLeaveAboveCarryTheFlight() throws {
        for (rows, shift) in [([5000, 5001, 5002] + Array(0..<5000), CGFloat(60)), (Array(3..<5000), -60)] {
            let page = try open(at: 1000)
            answers = []
            fly(page, to: 1200)
            frame(page.view, after: 0.5)
            XCTAssertEqual(page.list.scrollOffset.y, 1100, accuracy: 0.5)
            let shown = try XCTUnwrap(place("row56", in: page))
            page.view.runtime.set("rows", numbers(rows))
            page.view.updateNow()
            XCTAssertEqual(try XCTUnwrap(place("row56", in: page)), shown, accuracy: 0.5)
            XCTAssertEqual(try XCTUnwrap(page.view.scrollFlight(of: page.list)).remaining, 0.5, accuracy: 0.001)
            XCTAssertEqual(answers, [])
            frame(page.view, after: 0.25)
            XCTAssertEqual(page.list.scrollOffset.y, 1150 + shift, accuracy: 0.5)
            frame(page.view, after: 0.25)
            XCTAssertEqual(page.list.scrollOffset.y, 1200 + shift, accuracy: 0.5)
            XCTAssertEqual(try XCTUnwrap(place("row60", in: page)), 0, accuracy: 0.5)
            XCTAssertEqual(answers, [false])
        }
    }

    func testRowsMeasuredOnTheWayDoNotEndTheFlight() throws {
        let page = try open(2000, at: 30_000, row: "Rect().fillWidth().frame(height: 20 + row % 7 * 9)")
        page.view.scroll(page.list, toOffset: 0, animated: true) { self.answers.append($0) }
        var offsets: [CGFloat] = []
        for _ in 0..<24 {
            frame(page.view, after: 1.0 / 60)
            offsets.append(page.list.scrollOffset.y)
        }
        XCTAssertEqual(offsets, offsets.sorted(by: >))
        XCTAssertGreaterThan(Set(offsets).count, 5)
        XCTAssertEqual(page.list.scrollOffset.y, 0)
        XCTAssertEqual(answers, [true])
    }

    func testAFlightToTheEndFollowsTheEnd() throws {
        for scroller in ["ScrollView", "ScrollView(anchor: .bottom)"] {
            let page = try open(at: 0, scroller: scroller)
            answers = []
            XCTAssertEqual(page.list.anchorsBottom, scroller.contains("bottom"))
            fly(page, to: page.list.maxScrollOffset)
            frame(page.view, after: 0.5)
            page.view.runtime.set("rows", numbers(Array(0..<5005)))
            page.view.updateNow()
            frame(page.view)
            let shown = page.list.scrollOffset.y
            XCTAssertLessThan(shown, page.list.maxScrollOffset - 100, scroller)
            frame(page.view, after: 0.25)
            XCTAssertGreaterThan(page.list.scrollOffset.y, shown, scroller)
            frame(page.view, after: 0.25)
            XCTAssertEqual(page.list.maxScrollOffset, 99_900, scroller)
            XCTAssertEqual(page.list.scrollOffset.y, 99_900, scroller)
            XCTAssertEqual(page.list.sticksToBottom, page.list.anchorsBottom, scroller)
            XCTAssertEqual(answers, [false], scroller)
        }
    }

    func testContentShorterThanTheViewportEndsTheFlightAtItsTop() throws {
        let page = try open(at: 0)
        fly(page, to: 5000)
        frame(page.view, after: 0.5)
        page.view.runtime.set("rows", numbers([1, 2, 3]))
        page.view.updateNow()
        XCTAssertEqual(page.list.scrollOffset.y, 0)
        frame(page.view, after: 0.6)
        XCTAssertEqual(page.list.scrollOffset.y, 0)
        XCTAssertEqual(answers, [false])
        fly(page, to: 5000)
        XCTAssertEqual(answers, [false, true])
        XCTAssertNil(page.view.scrollFlight(of: page.list))
    }

    func testAListThatShrinksUnderAFlightNeverJumpsBack() throws {
        for (target, left, end) in [(CGFloat(5000), 240, CGFloat(4600)), (99_800, 4985, 99_500)] {
            let page = try open(at: 0)
            answers = []
            fly(page, to: target)
            frame(page.view, after: 0.5)
            page.view.runtime.set("rows", numbers(Array(0..<left)))
            page.view.updateNow()
            XCTAssertEqual(page.list.scrollOffset.y, end)
            for _ in 0..<6 {
                frame(page.view, after: 0.1)
                XCTAssertEqual(page.list.scrollOffset.y, end, accuracy: 0.01)
            }
            XCTAssertEqual(answers, [false])
        }
    }

    func testAScrollInsideAPresentationUpdateDoesNotLayOut() throws {
        let page = try open(at: 1000)
        let laidOut = page.view.surface.session.lastUpdate
        page.view.performPresentationUpdate { fly(page, to: 0) }
        XCTAssertEqual(page.view.surface.session.lastUpdate, laidOut)
        frame(page.view, after: 1)
        XCTAssertEqual(page.list.scrollOffset.y, 0)
    }

    func testTheUserStopsAFarFlightWhereItIsShown() throws {
        for stop in [{ view, list in view.scrollByUser(list, by: 0) }, { _, list in list.scrollOffset.y -= 7 }] as [(LoomView, Element) -> Void] {
            let page = try open(at: 90_000)
            answers = []
            fly(page, to: 0)
            frame(page.view, after: 0.5)
            XCTAssertEqual(page.list.scrollOffset.y, 100, accuracy: 0.5)
            stop(page.view, page.list)
            let stopped = page.list.scrollOffset.y
            for _ in 0..<4 { frame(page.view, after: 0.3) }
            XCTAssertEqual(page.list.scrollOffset.y, stopped)
            XCTAssertEqual(answers, [false])
        }
    }

    func testASecondScrollStartsFromTheShownOffsetAndEachAnswersOnce() throws {
        let page = try open(at: 1000)
        fly(page, to: 1200)
        frame(page.view, after: 0.5)
        page.view.scroll(page.list, toOffset: 1000, animated: true, duration: 1, timing: .named("linear")) { self.answers.append($0) }
        XCTAssertEqual(answers, [false])
        XCTAssertEqual(page.list.scrollOffset.y, 1100, accuracy: 0.5)
        frame(page.view, after: 0.5)
        XCTAssertEqual(page.list.scrollOffset.y, 1050, accuracy: 0.5)
        frame(page.view, after: 0.6)
        frame(page.view, after: 0.6)
        XCTAssertEqual(page.list.scrollOffset.y, 1000)
        XCTAssertEqual(answers, [false, true])
    }

    func testReducedMotionJumps() throws {
        let page = try open(at: 1000)
        LoomPortableInput.shared.reducesMotion = true
        fly(page, to: 50)
        XCTAssertEqual(page.list.scrollOffset.y, 50)
        XCTAssertEqual(answers, [true])
    }

    func testAFlightNobodyDrawsStillAnswers() throws {
        let page = try open(at: 1000), later = LoomHostMotion.later
        var alarms: [(delay: Double, ring: () -> Void)] = []
        LoomHostMotion.later = { alarms.append(($0, $1)) }
        defer { LoomHostMotion.later = later }
        fly(page, to: 0)
        XCTAssertEqual(alarms.count, 1)
        time += 0.4
        alarms.removeFirst().ring()
        XCTAssertEqual(answers, [])
        XCTAssertEqual(try XCTUnwrap(alarms.first).delay, 0.6 + LoomScrollNavigationPlan.trailPadding, accuracy: 0.001)
        time += try XCTUnwrap(alarms.first).delay
        alarms.removeFirst().ring()
        XCTAssertEqual(page.list.scrollOffset.y, 0)
        XCTAssertEqual(answers, [true])
        XCTAssertTrue(alarms.isEmpty)
    }
}
#endif
