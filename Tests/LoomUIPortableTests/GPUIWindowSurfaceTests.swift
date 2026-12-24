import XCTest
@testable import LoomUI

final class GPUIWindowSurfaceTests: XCTestCase {
    private final class Window {
        var visible = true
        var orderedOut = false
        var next = GPUIWindowFrame.presented(changed: true, animates: false)
        var calls = 0
        var starts = 0
        var stops = 0
        var releases = 0
        var rests = 0
        var tick: (() -> Void)?
        var replaceRoot = false
        var onPresent: (() -> Void)?
    }

    private final class Backend: GPUIWindowBackend {
        weak var owner: Window?
        var showsFrames: Bool { owner != nil }

        static func visibleTarget(for window: Window) -> Window? {
            window.visible ? window : nil
        }

        static func isOrderedOut(_ window: Window) -> Bool { window.orderedOut }

        func present(_ target: Window, at time: Double?, ticking: Bool, stop: () -> Void) -> GPUIWindowFrame {
            owner = target
            target.calls += 1
            if target.replaceRoot {
                stop()
                target.replaceRoot = false
            }
            target.onPresent?()
            return target.next
        }

        func startClock(_ tick: @escaping () -> Void) -> (() -> Void)? {
            guard let owner else { return nil }
            owner.starts += 1
            owner.tick = tick
            return { [weak owner] in
                owner?.stops += 1
                owner?.tick = nil
            }
        }

        func rest() {
            owner?.rests += 1
            owner = nil
        }

        func release() {
            owner?.releases += 1
            owner = nil
        }
    }

    func testGeometryRoundsInPixelsAndIncludesTheBackingScale() throws {
        let size = CGSize(width: 80.25, height: 40.1)
        let pixels = try XCTUnwrap(GPUIWindowGeometry(size: size, scale: 2))
        XCTAssertEqual(pixels.width, 161)
        XCTAssertEqual(pixels.height, 80)
        XCTAssertNotEqual(pixels, GPUIWindowGeometry(size: CGSize(width: 161, height: 80), scale: 1))
        XCTAssertEqual(GPUIWindowGeometry(size: size, scale: 1.5)?.height, 60)
        XCTAssertNil(GPUIWindowGeometry(size: size, scale: 0))
        XCTAssertNil(GPUIWindowGeometry(size: size, scale: .infinity))
        XCTAssertNil(GPUIWindowGeometry(size: CGSize(width: 1, height: 0.1), scale: 2))
        XCTAssertNil(GPUIWindowGeometry(size: CGSize(width: CGFloat.nan, height: 1), scale: 1))
    }

    func testNoBackendWhileHiddenOrClosed() {
        let window = Window()
        let surface = GPUIWindowSurface<Backend>(window: window)
        window.visible = false
        surface.present(at: nil)
        XCTAssertNil(surface.backend)
        for _ in 0..<10_000 {
            window.visible = true
            surface.present(at: nil)
            weak var live = surface.backend
            window.visible = false
            surface.release()
            surface.release()
            surface.present(at: 1)
            if live != nil || surface.backend != nil || window.tick != nil {
                XCTFail("Closed window still owns a backend or a tick")
                break
            }
        }
        XCTAssertEqual(surface.submissions, 10_000)
        XCTAssertEqual(window.releases, 10_000)
        XCTAssertEqual(window.starts, window.stops)
    }

    func testTwentyQuietTicksStopTheClockAndAMutationRestartsIt() {
        let window = Window()
        let surface = GPUIWindowSurface<Backend>(window: window)
        surface.present(at: nil)
        surface.present(at: nil)
        XCTAssertEqual(window.calls, 1)
        window.next = .presented(changed: false, animates: false)
        func tick() {
            window.tick?()
            surface.present(at: nil)
        }
        for _ in 0..<19 { tick() }
        XCTAssertTrue(surface.keepsClock)
        window.next = .presented(changed: false, animates: true)
        tick()
        window.next = .presented(changed: false, animates: false)
        for _ in 0..<19 { tick() }
        XCTAssertTrue(surface.keepsClock)
        tick()
        XCTAssertFalse(surface.keepsClock)
        window.next = .presented(changed: true, animates: false)
        surface.present(at: nil)
        XCTAssertTrue(surface.keepsClock)
        XCTAssertEqual(window.starts, 2)
        XCTAssertEqual(surface.submissions, 2)
    }

    func testRetryDrivenPassAndRootChange() {
        let window = Window()
        let surface = GPUIWindowSurface<Backend>(window: window)
        window.next = .unavailable
        surface.present(at: nil)
        XCTAssertFalse(surface.keepsClock)
        window.next = .waiting
        surface.present(at: nil)
        XCTAssertTrue(surface.keepsClock)
        window.next = .refused
        window.tick?()
        surface.present(at: nil)
        XCTAssertTrue(surface.keepsClock)
        XCTAssertEqual(surface.submissions, 0)
        window.next = .presented(changed: true, animates: false)
        surface.present(at: 2)
        XCTAssertEqual(surface.submissions, 1)
        XCTAssertEqual(window.starts, 1)
        window.replaceRoot = true
        window.tick?()
        surface.present(at: nil)
        XCTAssertEqual(window.starts, 2)
        XCTAssertEqual(window.stops, 1)
        window.next = .failed
        window.tick?()
        surface.present(at: nil)
        surface.present(at: 3)
        XCTAssertNil(surface.backend)
        XCTAssertFalse(surface.keepsClock)
        XCTAssertEqual(window.releases, 1)
        XCTAssertEqual(surface.submissions, 2)
    }

    func testAWindowRestsOnlyWhenItStaysOrderedOut() {
        let window = Window()
        var pending: [() -> Void] = []
        let surface = GPUIWindowSurface<Backend>(window: window) { delay, work in
            XCTAssertGreaterThan(delay, 0)
            pending.append(work)
        }
        func fire() {
            if !pending.isEmpty { pending.removeFirst()() }
        }
        func pass(visible: Bool, orderedOut: Bool) {
            (window.visible, window.orderedOut) = (visible, orderedOut)
            window.tick?()
            surface.present(at: nil)
        }
        pass(visible: true, orderedOut: false)
        pass(visible: false, orderedOut: false)
        XCTAssertTrue(pending.isEmpty)
        pass(visible: false, orderedOut: true)
        pass(visible: false, orderedOut: true)
        XCTAssertEqual(pending.count, 1)
        pass(visible: true, orderedOut: false)
        pass(visible: false, orderedOut: true)
        XCTAssertEqual(pending.count, 2)
        fire()
        XCTAssertEqual(window.rests, 0)
        window.orderedOut = false
        fire()
        XCTAssertEqual(window.rests, 0)
        pass(visible: false, orderedOut: true)
        XCTAssertEqual(pending.count, 1)
        let live = surface.backend
        fire()
        XCTAssertEqual(window.rests, 1)
        XCTAssertTrue(surface.backend === live)
        XCTAssertFalse(surface.keepsClock)
        pass(visible: false, orderedOut: true)
        XCTAssertTrue(pending.isEmpty)
        let calls = window.calls
        pass(visible: true, orderedOut: false)
        XCTAssertEqual(window.calls, calls + 1)
        XCTAssertTrue(surface.showsFrames)
        XCTAssertEqual(window.releases, 0)
        pass(visible: false, orderedOut: true)
        surface.release()
        fire()
        XCTAssertEqual(window.rests, 1)
        XCTAssertEqual(window.releases, 1)
    }

    func testClosingDuringPresentationCannotRestartTheClock() {
        let window = Window()
        let surface = GPUIWindowSurface<Backend>(window: window)
        window.onPresent = { [weak surface] in surface?.release() }
        surface.present(at: nil)
        XCTAssertFalse(surface.keepsClock)
        XCTAssertNil(surface.backend)
        XCTAssertEqual(window.starts, 0)
        XCTAssertEqual(window.releases, 1)
    }

    func testSurfaceAndWindowLifetimesAreIndependent() throws {
        let window = Window()
        var surface: GPUIWindowSurface<Backend>? = GPUIWindowSurface(window: window)
        surface?.present(at: nil)
        surface = nil
        XCTAssertEqual(window.stops, 1)
        XCTAssertEqual(window.releases, 1)
        var temporary: Window? = Window()
        let retained = GPUIWindowSurface<Backend>(window: try XCTUnwrap(temporary))
        retained.present(at: nil)
        temporary = nil
        XCTAssertNil(retained.window)
    }
}
