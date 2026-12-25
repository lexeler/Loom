#if LOOM_PORTABLE
@testable import LoomUI
import XCTest

final class WatchedImageNamesTests: XCTestCase {
    private var calls: [String] = []
    private var hooks = (refresh: LoomImageNames.refresh, letGo: LoomImageNames.letGo)

    override func setUp() {
        super.setUp()
        hooks = (LoomImageNames.refresh, LoomImageNames.letGo)
        LoomImageNames.refresh = { [unowned self] in note("refresh", $0) }
        LoomImageNames.letGo = { [unowned self] in note("let go of", $0) }
    }

    override func tearDown() {
        (LoomImageNames.refresh, LoomImageNames.letGo) = hooks
        super.tearDown()
    }

    private func note(_ call: String, _ names: Set<String>) {
        XCTAssertTrue(Thread.isMainThread)
        calls.append(([call] + names.sorted().map { LoomImageNames.isWatched($0) ? "watched \($0)" : $0 }).joined(separator: " "))
    }

    func testEveryCallHandsOverAllItsNamesAtOnce() {
        LoomImageNames.watch("b")
        LoomImageNames.invalidate(["b", "a"])
        LoomImageNames.forget(["b", "a"])
        LoomImageNames.unwatch("b")
        LoomImageNames.invalidate([])
        LoomImageNames.forget([])
        XCTAssertEqual(calls, ["refresh a watched b", "let go of a watched b", "let go of b"])
    }

    func testOnlyTheLastUnwatchLetsGo() {
        LoomImageNames.watch("a")
        LoomImageNames.watch("a")
        LoomImageNames.unwatch("a")
        XCTAssertTrue(LoomImageNames.isWatched("a"))
        XCTAssertEqual(calls, [])
        LoomImageNames.unwatch("a")
        XCTAssertFalse(LoomImageNames.isWatched("a"))
        LoomImageNames.unwatch("a")
        LoomImageNames.unwatch("never watched")
        XCTAssertEqual(calls, ["let go of a"])
    }

    func testCallsFromAnotherThreadArriveOnTheMainThreadInTheirOrder() {
        let arrived = expectation(description: "arrived")
        Thread.detachNewThread {
            LoomImageNames.invalidate(["b"])
            LoomImageNames.invalidate(["a"])
            DispatchQueue.main.async { arrived.fulfill() }
        }
        wait(for: [arrived], timeout: 10)
        XCTAssertEqual(calls, ["refresh b", "refresh a"])
    }
}
#endif
