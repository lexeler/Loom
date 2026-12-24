#if os(Linux) || os(Windows)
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
