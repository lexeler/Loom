import LoomCore
import XCTest
@testable import LoomUI

final class CounterRollPlanTests: XCTestCase {
    private func glyphs(_ text: String, animates: Bool = false) -> [LoomCounterRoll.Plan.Glyph] {
        LoomCounterText.segments(text, count: text).enumerated().map { .init(segment: $1, position: CGPoint(x: CGFloat($0) * 8, y: 10), animates: animates) }
    }

    private func plan(_ old: [LoomCounterRoll.Plan.Glyph], _ next: String, leaving: [LoomCounterRoll.Plan.Glyph] = [], animated: Bool = true, reversed: Bool = false) -> LoomCounterRoll.Plan {
        LoomCounterRoll.Plan(from: old, leaving: leaving, to: glyphs(next), animated: animated, reversed: reversed)
    }

    func testOnlyTheChangedDigitRolls() {
        let up = plan(glyphs("18"), "19")
        XCTAssertEqual(up.steps, [.keep(0), .enter(replacing: 1)])
        XCTAssertEqual(up.direction, 1)
        XCTAssertEqual(plan(glyphs("19"), "18").direction, -1)
        XCTAssertEqual(plan(glyphs("19"), "18", reversed: true).direction, 1)
        let shorter = plan(glyphs("100"), "99")
        XCTAssertEqual(shorter.removed, [0])
        XCTAssertEqual(shorter.steps, [.enter(replacing: 1), .enter(replacing: 2)])
        XCTAssertEqual(plan(glyphs("99"), "100").steps, [.enter(replacing: nil), .enter(replacing: 0), .enter(replacing: 1)])
    }

    func testARollingDigitTakesTheNextTextInPlace() {
        XCTAssertEqual(plan(glyphs("18", animates: true), "19").steps, [.keep(0), .keep(1)])
        XCTAssertEqual(plan(glyphs("18", animates: true), "19", animated: false).steps, [.keep(0), .enter(replacing: 1)])
    }

    func testADigitThatStillLeavesComesBackAtItsPlace() {
        let old = glyphs("19", animates: true)
        let eight = glyphs("18", animates: true)[1]
        XCTAssertEqual(plan(old, "18", leaving: [glyphs("7", animates: true)[0], eight]).steps, [.keep(0), .revive(1, replacing: 1)])
        var gone = eight
        gone.animates = false
        XCTAssertEqual(plan(old, "18", leaving: [gone]).steps, [.keep(0), .keep(1)])
        var moved = eight
        moved.position.x += 0.005
        XCTAssertEqual(plan(old, "18", leaving: [moved]).steps, [.keep(0), .revive(0, replacing: 1)])
        moved.position.x += 1
        XCTAssertEqual(plan(old, "18", leaving: [moved]).steps, [.keep(0), .keep(1)])
        var lower = eight
        lower.position.y += 0.5
        XCTAssertEqual(plan(old, "18", leaving: [lower]).steps, [.keep(0), .keep(1)])
        XCTAssertEqual(plan(old, "18", leaving: [eight], animated: false).steps, [.keep(0), .enter(replacing: 1)])
    }

    func testOnlySingleDigitsSwapInPlace() {
        func swapped(_ old: String, _ next: String) -> [Int]? { LoomCounterRuntimePlan.swappedDigits(from: glyphs(old).map(\.segment), to: glyphs(next).map(\.segment)) }
        XCTAssertEqual(swapped("1,234", "1,335"), [2, 4])
        XCTAssertNil(swapped("12", "12"))
        XCTAssertNil(swapped("99", "100"))
        XCTAssertNil(swapped("1,2", "1.2"))
        XCTAssertNil(swapped("1", "\u{0661}"))
    }

    func testGlyphsKeepTheirSubpixelPhaseInsideThePaddedPicture() {
        let layout = CounterGlyphLayout(text: CGSize(width: 8, height: 16), offset: 10.75, advance: 8, mid: 8, scale: 2)
        XCTAssertEqual(layout.phase, 0.25)
        XCTAssertEqual(layout.size, CGSize(width: 17, height: 24))
        XCTAssertEqual(layout.anchor, CGPoint(x: 8.25 / 17, y: 0.5))
        XCTAssertEqual(layout.inset, Insets(top: 4, leading: 4.25, bottom: 4, trailing: 4.75))
        XCTAssertEqual(CounterGlyphLayout(text: .zero, offset: 10.75, advance: 8, mid: 8, scale: 0).phase, 0.75)
    }

    func testTheNumberAlignsInsideItsContentAndNeverStartsBeforeIt() {
        let content = CGRect(x: 10, y: 5, width: 100, height: 20)
        func origin(_ width: CGFloat, _ align: Align) -> CGPoint { CounterGlyphLayout.origin(of: CGSize(width: width, height: 15), in: content, align: align) }
        XCTAssertEqual(origin(41, .start), CGPoint(x: 10, y: 8))
        XCTAssertEqual(origin(41, .center), CGPoint(x: 40, y: 8))
        XCTAssertEqual(origin(41, .end), CGPoint(x: 69, y: 8))
        XCTAssertEqual(origin(140, .end), CGPoint(x: 10, y: 8))
    }

    func testTheNumberSlidesNoFurtherThanItIsWide() {
        XCTAssertEqual(LoomCounterRoll.slide(from: 5, to: 2, widest: 3), 3)
        XCTAssertNil(LoomCounterRoll.slide(from: 6, to: 2, widest: 3))
        XCTAssertNil(LoomCounterRoll.slide(from: 2, to: 2, widest: 3))
    }

    func testALeavingGlyphGoesOnlyAfterItsFade() {
        func departure(_ begin: TimeInterval?) -> CounterDeparture { CounterDeparture(end: 10, begin: begin, time: 100.5) }
        XCTAssertFalse(departure(nil).isOver(at: 9.9))
        XCTAssertTrue(departure(nil).isOver(at: 10))
        XCTAssertFalse(departure(0).isOver(at: 20))
        XCTAssertEqual(departure(0).fadeEnd(at: 20), 10)
        XCTAssertTrue(departure(100).isOver(at: 10))
        XCTAssertFalse(departure(100.25).isOver(at: 10))
        XCTAssertEqual(departure(100.25).fadeEnd(at: 10), 10.17, accuracy: 1e-9)
    }

    func testASweepRunsWhenDueAndPlansTheRest() {
        var sweep = CounterSweep(), leaving = [1, 2], removed: [Int] = []
        func run(_ now: TimeInterval, _ fades: [Int: CounterDeparture]) -> TimeInterval? {
            sweep.run(&leaving, at: now, departure: { fades[$0] ?? CounterDeparture(end: 0, begin: nil, time: 0) }, remove: { removed.append($0) })
        }
        XCTAssertNil(run(5, [:]))
        XCTAssertTrue(sweep.plan(at: 10))
        XCTAssertFalse(sweep.plan(at: 11))
        XCTAssertEqual(run(9, [:]), 10)
        XCTAssertEqual(leaving, [1, 2])
        XCTAssertEqual(run(10, [2: CounterDeparture(end: 10, begin: 1, time: 1.02)]) ?? 0, 10.4, accuracy: 1e-9)
        XCTAssertEqual(removed, [1])
        XCTAssertEqual(run(10.4, [2: CounterDeparture(end: 10, begin: 0, time: 0)]) ?? 0, 10.4 + CounterSweep.slack, accuracy: 1e-9)
        XCTAssertNil(run(11, [:]))
        XCTAssertEqual(leaving, [])
        XCTAssertTrue(sweep.plan(at: 12))
    }

    private final class Target: CounterSweepTarget {
        var answers: [TimeInterval?]
        var times: [TimeInterval] = []

        init(_ answers: [TimeInterval?]) { self.answers = answers }

        func sweepIfDue(_ now: TimeInterval) -> TimeInterval? {
            times.append(now)
            return answers.isEmpty ? nil : answers.removeFirst()
        }
    }

    func testOneTimerServesEveryCounterThatIsStillAlive() {
        var now: TimeInterval = 0, timers: [(TimeInterval, () -> Void)] = []
        let sweeper = CounterSweeper(now: { now }, schedule: { timers.append(($0, $1)) })
        let first = Target([3, nil]), second = Target([nil])
        sweeper.add(first, at: 1)
        sweeper.add(first, at: 2)
        sweeper.add(second, at: 2)
        sweeper.add(Target([9]), at: 2)
        XCTAssertEqual(timers.map(\.0), [1])
        now = 1
        timers.removeFirst().1()
        XCTAssertEqual(first.times, [1])
        XCTAssertEqual(second.times, [1])
        XCTAssertEqual(timers.map(\.0), [2])
        now = 3
        timers.removeFirst().1()
        XCTAssertEqual(first.times, [1, 3])
        XCTAssertEqual(second.times, [1])
        XCTAssertTrue(timers.isEmpty)
        sweeper.add(second, at: 3.5)
        XCTAssertEqual(timers.map(\.0), [0.5])
    }
}
