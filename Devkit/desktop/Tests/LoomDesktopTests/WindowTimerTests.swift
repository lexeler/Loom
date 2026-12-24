#if os(Linux) || os(Windows)
@testable import LoomDesktop
@testable import LoomCore
import LoomCompiler
import XCTest

final class WindowTimerTests: XCTestCase {
    private let wake = DispatchSemaphore(value: 0)
    private let signal = HostTimers.signal

    override func setUp() {
        super.setUp()
        HostTimers.signal = { [wake] in wake.signal() }
        LoomStandardLibrary.hostTime = HostTimers().time
    }

    override func tearDown() {
        LoomStandardLibrary.hostTime = nil
        HostTimers.signal = signal
        super.tearDown()
    }

    @discardableResult
    private func loop(for seconds: Double, until isDone: () -> Bool = { false }) -> Int {
        let end = DispatchTime.now() + seconds
        var turns = 0
        while !isDone(), wake.wait(timeout: end) == .success {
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
            loop(for: 3) { number("slept", in: screen) == 1 }
            XCTAssertEqual(number("slept", in: screen), 1, sleeps)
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
}
#endif
