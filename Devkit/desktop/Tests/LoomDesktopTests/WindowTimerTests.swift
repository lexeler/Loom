#if os(Linux) || os(Windows)
@testable import LoomDesktop
@testable import LoomCore
import LoomCompiler
import XCTest

final class WindowTimerTests: XCTestCase {
    private let wake = DispatchSemaphore(value: 0)
    private let signal = HostTimers.signal
    private let budget = HostTimers.budget

    override func setUp() {
        super.setUp()
        HostTimers.signal = { [wake] in wake.signal() }
        LoomStandardLibrary.hostTime = HostTimers().time
    }

    override func tearDown() {
        LoomStandardLibrary.hostTime = nil
        HostTimers.signal = signal
        HostTimers.budget = budget
        super.tearDown()
    }

    @discardableResult
    private func loop(for seconds: Double, until isDone: () -> Bool = { false }) -> Int {
        let end = DispatchTime.now() + seconds
        var turns = 0
        while !isDone(), DispatchTime.now() < end, wake.wait(timeout: end) == .success {
            turns += 1
            HostTimers.deliver()
        }
        return turns
    }

    private func open(_ source: String) throws -> Screen {
        let size = CGSize(width: 200, height: 100)
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func number(_ name: String, in screen: Screen) -> Double { screen.runtime.value(of: name)?.asDouble ?? -1 }

    func testTimersOfADocumentWakeAWindowThatIsAtRest() throws {
        let screen = try open("""
        import time
        state ticks = 0 from time.tick(50)
        state first = 0 from time.now(100, false)
        state now = 0 from time.now(100)
        state slept = 0
        state late = 0
        VStack {
            Text("\\(ticks) \\(now) \\(slept) \\(late)").onAppear {
                await time.sleep(120)
                await time.sleep(60)
                slept += 1
            }
            Text("late").onAppear {
                try { await(timeout: 0.15) time.sleep(60000) } catch error { late += 1 }
            }
        }
        """)
        loop(for: 20) { number("ticks", in: screen) >= 8 && number("slept", in: screen) == 1 && number("late", in: screen) == 1 && number("now", in: screen) - number("first", in: screen) >= 0.2 }
        XCTAssertGreaterThanOrEqual(number("ticks", in: screen), 8)
        XCTAssertEqual(number("slept", in: screen), 1)
        XCTAssertEqual(number("late", in: screen), 1)
        XCTAssertGreaterThanOrEqual(number("now", in: screen) - number("first", in: screen), 0.2)
    }

    func testASleepEndsWithoutAnotherTimer() throws {
        for sleeps in ["await time.sleep(120)\n        await time.sleep(60)", "await all(time.sleep(120), time.sleep(60))"] {
            let screen = try open("""
            import time
            state slept = 0
            Text("\\(slept)").onAppear {
                \(sleeps)
                slept += 1
            }
            """)
            let turns = loop(for: 3) { number("slept", in: screen) == 1 }
            XCTAssertEqual(number("slept", in: screen), 1, sleeps)
            XCTAssertEqual(turns, 2, sleeps)
            XCTAssertEqual(loop(for: 0.2), 0, sleeps)
        }
    }

    func testAWindowWithoutTimersStaysAsleep() throws {
        let screen = try open("import time\nstate now = 0 from time.now(100, false)\nText(\"\\(now)\")")
        XCTAssertEqual(loop(for: 0.5), 0)
        XCTAssertGreaterThan(number("now", in: screen), 0)
    }

    func testAClosedScreenIsReleasedWhileATimerWaits() throws {
        weak var runtime: LoomRuntime?
        try {
            let screen = try open("import time\nstate ticks = 0 from time.tick(50)\nText(\"\\(ticks)\").onAppear { await time.sleep(60000) }")
            loop(for: 20) { number("ticks", in: screen) >= 1 }
            runtime = screen.runtime
            XCTAssertNotNil(runtime)
        }()
        XCTAssertNil(runtime)
        loop(for: 0.1)
        XCTAssertEqual(loop(for: 0.3), 0)
    }

    func testManyTimersThatFallDueTogetherAllRunOnce() {
        let time = HostTimers().time
        var ran = [Int](repeating: 0, count: 500)
        let cancels = ran.indices.map { i in time.wait(0.05) { ran[i] += 1 } }
        for i in stride(from: 0, to: 500, by: 5) { cancels[i]() }
        loop(for: 0.5)
        XCTAssertEqual(ran, ran.indices.map { $0 % 5 == 0 ? 0 : 1 })
    }

    func testATimerThatIsDueCanStillBeCancelled() {
        let time = HostTimers().time
        var ran = false
        let cancel = time.wait(0.01) { ran = true }
        XCTAssertEqual(wake.wait(timeout: .now() + 20), .success)
        cancel()
        _ = RunLoop.main.run(mode: .default, before: .distantPast)
        XCTAssertFalse(ran)
    }

    func testASleepOfZeroInALoopLeavesTheWindowAlive() throws {
        let screen = try open("""
        import time
        state spun = 0
        state ticks = 0 from time.tick(50)
        Text("\\(spun) \\(ticks)").onAppear {
            for i in range(100000) {
                await all(time.sleep(0), time.sleep(0))
                spun += 1
            }
        }
        """)
        var longest = 0.0
        var spun = 0.0
        var turns = 0
        let end = DispatchTime.now() + 20
        HostTimers.deliver()
        while number("ticks", in: screen) < 3, DispatchTime.now() < end {
            XCTAssertEqual(wake.wait(timeout: .now() + 1), .success)
            let start = LoomTraceClock.uptime()
            HostTimers.deliver()
            longest = max(longest, LoomTraceClock.uptime() - start)
            XCTAssertGreaterThanOrEqual(number("spun", in: screen), spun)
            spun = number("spun", in: screen)
            turns += 1
        }
        XCTAssertGreaterThanOrEqual(number("ticks", in: screen), 3)
        XCTAssertGreaterThan(spun, 0)
        XCTAssertGreaterThan(turns, 3)
        XCTAssertLessThan(longest, 2, "the longest turn")
        XCTAssertEqual(wake.wait(timeout: .now() + 1), .success)
    }

    func testTimersFireWhileTheWindowIsHidden() throws {
        let screen = try open("""
        import time
        state ticks = 0 from time.tick(50)
        state slept = 0
        Text("\\(ticks) \\(slept)").onAppear {
            await time.sleep(80)
            slept += 1
        }
        """)
        XCTAssertFalse(screen.loomIsVisible)
        loop(for: 20) { number("ticks", in: screen) >= 4 && number("slept", in: screen) == 1 }
        XCTAssertGreaterThanOrEqual(number("ticks", in: screen), 4)
        XCTAssertEqual(number("slept", in: screen), 1)
    }

    func testACancelledSleepWakesNobody() throws {
        let screen = try open("""
        import time
        state first = 0
        Text("\\(first)").onAppear {
            let _ = await race(time.sleep(400), time.sleep(50))
            first = 1
        }
        """)
        loop(for: 20) { number("first", in: screen) == 1 }
        XCTAssertEqual(number("first", in: screen), 1)
        XCTAssertEqual(loop(for: 0.8), 0)
    }

    func testTheMainQueueRunsUntilItIsEmpty() {
        HostTimers.budget = 60
        var steps = 0
        func queue() { DispatchQueue.main.async { steps += 1; if steps < 40 { queue() } } }
        queue()
        HostTimers.deliver()
        XCTAssertEqual(steps, 40)
        XCTAssertEqual(wake.wait(timeout: .now()), .timedOut)
    }

    func testAQueueThatNeverEndsIsGivenBackAndAsksForAnotherTurn() {
        HostTimers.budget = 0.002
        var steps = 0
        var stop = false
        func queue() { DispatchQueue.main.async { steps += 1; if !stop, steps < 100_000_000 { queue() } } }
        queue()
        var seen = 0
        for _ in 0..<5 {
            HostTimers.deliver()
            XCTAssertGreaterThan(steps, seen)
            seen = steps
            XCTAssertEqual(wake.wait(timeout: .now() + 1), .success)
        }
        stop = true
        HostTimers.deliver()
        XCTAssertEqual(wake.wait(timeout: .now()), .timedOut)
    }
}
#endif
