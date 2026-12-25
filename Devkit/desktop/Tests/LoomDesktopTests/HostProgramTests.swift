#if LOOM_PORTABLE
@testable import LoomDesktop
import CLoomHost
import Foundation
import XCTest

final class HostProgramTests: XCTestCase {
    func testAHostNeedsNoScreenFile() throws {
        let options = try Options(["--size", "900x640", "--shot", "out.png", "--click", "10,20"], opensScreen: false)
        XCTAssertNil(options.screen)
        XCTAssertFalse(options.home)
        XCTAssertEqual(options.size, CGSize(width: 900, height: 640))
        XCTAssertEqual(options.shot, "out.png")
        XCTAssertEqual(options.steps.count, 1)
    }

    func testAHostRefusesAScreenFile() {
        XCTAssertThrowsError(try Options(["settings.loom"], opensScreen: false))
    }

    func testAHostTakesOnlyTheOptionsOfAWindow() {
        XCTAssertThrowsError(try LoomHostProgram(["--test", "folder"], size: CGSize(width: 1, height: 1)))
        XCTAssertThrowsError(try LoomHostProgram(["--bench", "chat"], size: CGSize(width: 1, height: 1)))
    }

    func testWorkFromAnotherThreadReachesTheMainQueueWhileWaiting() {
        let pause = Desktop.pause
        defer { Desktop.pause = pause }
        Desktop.followMainQueue()
        var arrived = 0
        for _ in 0..<3 {
            DispatchQueue.global().async { DispatchQueue.main.async { arrived += 1 } }
            Desktop.pause?(0.2)
        }
        XCTAssertEqual(arrived, 3)
    }

    func testWorkThatGoesBackAndForthEndsWithinOneWait() {
        let pause = Desktop.pause
        defer { Desktop.pause = pause }
        Desktop.followMainQueue()
        var turns = 0
        func turn() {
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.03) {
                DispatchQueue.main.async {
                    turns += 1
                    if turns < 5 { turn() }
                }
            }
        }
        turn()
        Desktop.pause?(1)
        XCTAssertEqual(turns, 5)
    }

    #if !os(macOS)
    func testARunLoopTimerRingsTheHostWithoutOtherWork() {
        let ring = RunLoopAlarm.ring, capturing = GlassHost.capturing, rung = DispatchSemaphore(value: 0)
        RunLoopAlarm.ring = { rung.signal() }
        GlassHost.capturing = false
        defer { (RunLoopAlarm.ring, GlassHost.capturing) = (ring, capturing) }
        var fired = 0
        let timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { _ in fired += 1 }
        RunLoopAlarm.follow()
        XCTAssertEqual(rung.wait(timeout: .now() + 10), .success)
        XCTAssertEqual(fired, 0)
        RunLoopAlarm.attend {}
        for _ in 0..<16 where timer.isValid {
            XCTAssertEqual(rung.wait(timeout: .now() + 10), .success)
            Thread.sleep(forTimeInterval: 0.01)
            RunLoopAlarm.attend { _ = RunLoop.main.run(mode: .default, before: .distantPast) }
        }
        XCTAssertEqual(fired, 1)
        XCTAssertFalse(timer.isValid)
    }
    #endif

    #if os(Linux)
    func testAWatchedMainQueueStillWakesTheRunLoop() {
        XCTAssertTrue(loom_host_watch_main_queue())
        let arrived = expectation(description: "main queue")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { DispatchQueue.main.async { arrived.fulfill() } }
        wait(for: [arrived], timeout: 5)
        var ran = false
        DispatchQueue.main.async { ran = true }
        XCTAssertTrue(loom_host_main_queue_waits())
        Desktop.runMainQueue()
        XCTAssertTrue(ran)
    }
    #endif
}
#endif
