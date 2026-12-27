import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

private final class RecordingHapticPerformer: LoomHapticPerformer {
    var played: [(LoomHapticKind, LoomHapticTiming)] = []

    func perform(_ kind: LoomHapticKind, timing: LoomHapticTiming) {
        played.append((kind, timing))
    }

    var kinds: [LoomHapticKind] { played.map(\.0) }
}

final class HapticTests: XCTestCase {
    private var performer = RecordingHapticPerformer()
    private var scheduled: [(Double, () -> Void)] = []
    private var savedPerformer: LoomHapticPerformer?
    private var savedSchedule: ((Double, @escaping () -> Void) -> Void)?

    override func setUp() {
        super.setUp()
        performer = RecordingHapticPerformer()
        scheduled = []
        savedPerformer = LoomHaptics.performer
        savedSchedule = LoomHaptics.schedule
        LoomHaptics.performer = performer
        LoomHaptics.schedule = { [unowned self] delay, work in self.scheduled.append((delay, work)) }
        LoomHaptics.presentedOverride = true
    }

    override func tearDown() {
        if let savedPerformer { LoomHaptics.performer = savedPerformer }
        if let savedSchedule { LoomHaptics.schedule = savedSchedule }
        LoomHaptics.presentedOverride = nil
        super.tearDown()
    }

    private let source = """
    import haptic
    state n = 0
    on tap(kind) { haptic.tap(kind) }
    on burst(times) { for i in range(times) { haptic.tap("generic") } }
    on drawn() { haptic.tap("alignment", "drawCompleted") }
    on rhythm(steps) { haptic.pattern(steps) }
    Text("\\(n)")
    """

    private func make(trust: LoomTrust = .untrusted) throws -> LoomView {
        return try rendered(source, width: 200, height: 100, trust: trust)
    }

    private func runScheduled() {
        let work = scheduled.sorted { $0.0 < $1.0 }
        scheduled = []
        for (_, run) in work { run() }
    }

    func testTapsPlayTheirKindOnlyFromAUserAction() throws {
        let view = try make()
        view.handle("tap", [.string("levelChange")])
        XCTAssertTrue(performer.played.isEmpty, "an untrusted document gets no haptic without a click, key or command")
        view.handle("tap", [.string("levelChange")], directInput: true)
        view.handle("tap", [.string("alignment")], directInput: true)
        view.handle("tap", [.string("unknown")], directInput: true)
        view.handle("tap", [.null], directInput: true)
        XCTAssertEqual(performer.kinds, [.levelChange, .alignment, .generic, .generic])
        XCTAssertTrue(performer.played.allSatisfy { $0.1 == .now })
        view.handle("drawn", directInput: true)
        XCTAssertEqual(performer.played.last?.0, .alignment)
        XCTAssertEqual(performer.played.last?.1, .drawCompleted)
    }

    func testAFollowUpEventInsideTheWindowIsAdmitted() throws {
        let view = try make()
        view.handle("tap", [.string("generic")], directInput: true)
        view.handle("tap", [.string("levelChange")])
        XCTAssertEqual(performer.kinds, [.generic, .levelChange], "a reply or arrive event right after the click still counts as its result")
    }

    func testCallsPerActionAndTapsPerSecondAreCapped() throws {
        let view = try make()
        view.handle("burst", [.int(10)], directInput: true)
        XCTAssertEqual(performer.played.count, LoomHapticBudget.plugin.callsPerAction)
        var taps = performer.played.count
        for _ in 0..<6 { view.handle("tap", [.string("generic")], directInput: true) }
        taps += 6
        XCTAssertEqual(performer.played.count, min(taps, LoomHapticBudget.plugin.tapsPerSecond))
        XCTAssertEqual(view.hapticState?.gate.refusedTaps, taps - LoomHapticBudget.plugin.tapsPerSecond)
    }

    func testAppDocumentsNeedNoUserAction() throws {
        let view = try make(trust: .app)
        view.handle("burst", [.int(40)])
        XCTAssertEqual(performer.played.count, LoomHapticBudget.app.tapsPerSecond)
        let plugin = try make(trust: .app)
        plugin.hapticBudget = .plugin
        plugin.handle("tap", [.string("generic")])
        XCTAssertEqual(performer.played.count, LoomHapticBudget.app.tapsPerSecond, "a host can hold an app-trust view to the add-on budget")
    }

    func testNothingPlaysWhileTheViewIsNotPresented() throws {
        let view = try make()
        LoomHaptics.presentedOverride = nil
        view.handle("tap", [.string("generic")], directInput: true)
        view.handle("rhythm", [.list([.string("generic"), .int(40), .string("generic")])], directInput: true)
        XCTAssertTrue(performer.played.isEmpty, "a view outside a window or an inactive app plays nothing")
        XCTAssertTrue(scheduled.isEmpty)
    }

    func testPatternsAreSpacedCappedAndReplaced() throws {
        let view = try make()
        view.handle("rhythm", [.list([.string("generic"), .int(40), .string("alignment"), .string("levelChange")])], directInput: true)
        XCTAssertEqual(performer.kinds, [.generic])
        XCTAssertEqual(scheduled.map(\.0).map { ($0 * 1000).rounded() }, [40, 60])
        runScheduled()
        XCTAssertEqual(performer.kinds, [.generic, .alignment, .levelChange])

        view.handle("rhythm", [.list([.int(30), .string("generic"), .int(500), .string("generic")])], directInput: true)
        let stale = scheduled
        scheduled = []
        view.handle("rhythm", [.list([.int(10), .string("alignment")])], directInput: true)
        for (_, run) in stale { run() }
        XCTAssertEqual(performer.kinds, [.generic, .alignment, .levelChange], "a new pattern drops the steps of the one it replaces")
        runScheduled()
        XCTAssertEqual(performer.kinds.last, .alignment)
    }

    func testPatternStepsAreBounded() {
        let budget = LoomHapticBudget.plugin
        let long = LoomHapticGate.steps(.list((0..<20).flatMap { _ in [Value.string("generic"), .int(30)] }), budget: budget)
        XCTAssertEqual(long.count, budget.patternTaps)
        let slow = LoomHapticGate.steps(.list([.string("generic"), .int(600), .string("generic"), .int(600), .string("levelChange")]), budget: budget)
        XCTAssertEqual(slow.map(\.delay), [0, 0.6], "steps past 1 s are dropped")
        let huge = LoomHapticGate.steps(.list([.double(.infinity), .int(-50), .string("generic"), .int(99999), .string("generic")]), budget: budget)
        XCTAssertEqual(huge.map(\.delay), [0, 1], "a pause is clamped to the pattern length and the last tap may land at 1 s")
        XCTAssertTrue(LoomHapticGate.steps(.string("generic"), budget: budget).isEmpty)
        let tight = LoomHapticGate.steps(.list([.string("generic"), .string("generic"), .int(5), .string("generic")]), budget: budget)
        XCTAssertEqual(tight.map { ($0.delay * 1000).rounded() }, [0, 20, 40])
    }

    func testTheGateWindowFollowsTheLastUserAction() {
        var gate = LoomHapticGate(budget: .plugin)
        XCTAssertFalse(gate.admitCall(directInput: false, actions: 0, actionAge: 0), "no user action yet")
        XCTAssertTrue(gate.admitCall(directInput: false, actions: 1, actionAge: 1.5))
        XCTAssertFalse(gate.admitCall(directInput: false, actions: 1, actionAge: 2.5), "more than 2 s after the action")
        XCTAssertTrue(gate.admitCall(directInput: true, actions: 2, actionAge: 0))
        XCTAssertTrue(gate.admitCall(directInput: false, actions: 2, actionAge: 0.1))
        XCTAssertTrue(gate.admitCall(directInput: false, actions: 2, actionAge: 0.2))
        XCTAssertTrue(gate.admitCall(directInput: false, actions: 2, actionAge: 0.3))
        XCTAssertFalse(gate.admitCall(directInput: false, actions: 2, actionAge: 0.4), "4 calls per action")
        XCTAssertTrue(gate.admitCall(directInput: true, actions: 3, actionAge: 0))
        XCTAssertEqual(gate.refusedCalls, 3)

        var rate = LoomHapticGate(budget: .plugin)
        for i in 0..<8 { XCTAssertTrue(rate.admitTap(at: 10 + Double(i) * 0.01)) }
        XCTAssertFalse(rate.admitTap(at: 10.5))
        XCTAssertTrue(rate.admitTap(at: 11.001))
        XCTAssertEqual(rate.performed, 9)
    }
}
