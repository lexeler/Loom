#if LOOM_PORTABLE
@testable import LoomDesktop
@testable import LoomRenderer
import CLoomHost
import Foundation
#if os(Windows)
import WindowsClipboard
import WinSDK
#endif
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
    #elseif os(Windows)
    private func watching(_ body: (DispatchSemaphore) -> Void) {
        let saved = (RunLoopAlarm.ring, GlassHost.capturing, Desktop.pause), rung = DispatchSemaphore(value: 0)
        RunLoopAlarm.ring = { rung.signal() }
        GlassHost.capturing = true
        Desktop.followMainQueue()
        XCTAssertEqual(rung.wait(timeout: .now() + 5), .success)
        RunLoopAlarm.attend(runMainQueue)
        body(rung)
        loom_host_hold_main_queue(true)
        (RunLoopAlarm.ring, GlassHost.capturing, Desktop.pause) = saved
    }

    private func runMainQueue() {
        var ran = false
        DispatchQueue.main.async { ran = true }
        for _ in 0..<16 where !ran { _ = RunLoop.main.run(mode: .default, before: .distantPast) }
        XCTAssertTrue(ran)
    }

    func testAWatchedMainQueueRingsTheHostOnceForItsBlocks() {
        watching { rung in
            for round in 0..<50 {
                var ran = 0
                let posted = DispatchSemaphore(value: 0)
                DispatchQueue.global().async {
                    for _ in 0..<3 { DispatchQueue.main.async { ran += 1 } }
                    posted.signal()
                }
                posted.wait()
                XCTAssertEqual(rung.wait(timeout: .now() + 5), .success, "round \(round)")
                RunLoopAlarm.attend(runMainQueue)
                XCTAssertEqual(ran, 3, "round \(round)")
                XCTAssertEqual(rung.wait(timeout: .now() + 0.02), .timedOut, "round \(round)")
            }
        }
    }

    func testAWatchedMainQueueStillWakesTheRunLoop() {
        watching { _ in
            for _ in 0..<3 {
                let arrived = expectation(description: "main queue")
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { DispatchQueue.main.async { arrived.fulfill() } }
                wait(for: [arrived], timeout: 5)
                RunLoopAlarm.attend(runMainQueue)
            }
        }
    }

    func testAQuitOutlivesTheWorkOfTheHost() {
        watching { _ in
            for posted in [0, 1, 5] {
                for _ in 0..<posted { PostThreadMessageW(GetCurrentThreadId(), UINT(WM_APP), 0, 0) }
                PostQuitMessage(7)
                for _ in 0..<8 { RunLoopAlarm.attend { _ = RunLoop.main.run(mode: .default, before: .distantPast) } }
                var message = MSG()
                XCTAssertTrue(PeekMessageW(&message, nil, UINT(WM_QUIT), UINT(WM_QUIT), UINT(PM_REMOVE)), "\(posted) messages before the quit")
                XCTAssertEqual(message.wParam, 7, "\(posted) messages before the quit")
            }
            RunLoopAlarm.attend(runMainQueue)
            var message = MSG()
            XCTAssertFalse(PeekMessageW(&message, nil, UINT(WM_QUIT), UINT(WM_QUIT), UINT(PM_REMOVE)))
        }
    }

    func testNoBlockIsLostWhileTheHostAttends() {
        for work in [runMainQueue, WindowsPlatform.drain] {
            watching { rung in
                var ran = 0
                for _ in 0..<4 { DispatchQueue.global().async { for _ in 0..<5_000 { DispatchQueue.main.async { ran += 1 } } } }
                while ran < 20_000, rung.wait(timeout: .now() + 5) == .success { RunLoopAlarm.attend(work) }
                XCTAssertEqual(ran, 20_000)
            }
        }
    }

    func testTheHostRunsItsQueueAndItsTimersWhileMessagesWait() {
        watching { rung in
            var ran = 0, fired = 0
            for _ in 0..<40 { PostThreadMessageW(GetCurrentThreadId(), UINT(WM_APP + 1), 0, 0) }
            let timer = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: false) { _ in fired += 1 }
            Thread.sleep(forTimeInterval: 0.03)
            DispatchQueue.main.async {
                ran += 1
                _ = RunLoop.main.run(mode: .default, before: .distantPast)
                DispatchQueue.main.async { ran += 1 }
            }
            for _ in 0..<2 {
                XCTAssertEqual(rung.wait(timeout: .now() + 5), .success)
                RunLoopAlarm.attend(WindowsPlatform.drain)
                if ran == 2 { break }
            }
            XCTAssertEqual(ran, 2)
            XCTAssertEqual(fired, 1)
            XCTAssertFalse(timer.isValid)
            var message = MSG()
            while PeekMessageW(&message, HWND(bitPattern: -1), UINT(WM_APP + 1), UINT(WM_APP + 1), UINT(PM_REMOVE)) {}
        }
    }
    #endif
}
#endif
