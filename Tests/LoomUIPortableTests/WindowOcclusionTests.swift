#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
import LoomNavigation
@testable import LoomUI
import XCTest

final class WindowOcclusionTests: XCTestCase {
    private final class System: LoomWindowSystem {
        var occluded: Bool?
        func isOccluded(_: LoomViewWindow) -> Bool? { occluded }
        func visibleScreenFrame(of _: LoomViewWindow) -> CGRect? { nil }
        func setCaptureExclusion(_ rect: CGRect?, of _: LoomViewWindow) -> Bool { true }
        func isFullScreen(_: LoomViewWindow) -> Bool? { nil }
        func titleChanged(of _: LoomViewWindow) {}
        func hasSheetOrMenu(_: LoomViewWindow) -> Bool { false }
    }

    private final class Artwork: LoomHostedArtwork {
        override func playbackChanged() {}
    }

    private let window = LoomViewWindow(size: CGSize(width: 200, height: 200))

    private func view(_ source: String = "Rect()", layers: LoomHostedLayerFactory? = nil) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 100, height: 100), layers: layers, trust: .app)
        window.root.addSubview(view)
        return view
    }

    override func setUp() {
        super.setUp()
        LoomFrameClock.assumeVisible = false
    }

    override func tearDown() {
        LoomFrameClock.assumeVisible = false
        super.tearDown()
    }

    func testAWindowShowsFramesOnlyWhenVisibleUncoveredAndNotMinimized() throws {
        let view = try view()
        XCTAssertTrue(view.showsFrames(ignoringOcclusion: false))
        let system = System()
        window.system = system
        XCTAssertTrue(view.showsFrames(ignoringOcclusion: false))
        system.occluded = false
        XCTAssertTrue(view.showsFrames(ignoringOcclusion: false))
        system.occluded = true
        XCTAssertFalse(view.showsFrames(ignoringOcclusion: false))
        XCTAssertTrue(view.showsFrames(ignoringOcclusion: true))
        system.occluded = nil
        XCTAssertTrue(view.showsFrames(ignoringOcclusion: false))
        window.isMiniaturized = true
        XCTAssertFalse(view.showsFrames(ignoringOcclusion: false))
        XCTAssertFalse(view.showsFrames(ignoringOcclusion: true))
        window.isMiniaturized = false
        XCTAssertTrue(view.showsFrames(ignoringOcclusion: false))
        window.isVisible = false
        XCTAssertFalse(view.showsFrames(ignoringOcclusion: true))
        window.isVisible = true
        XCTAssertTrue(view.showsFrames(ignoringOcclusion: false))
    }

    func testHiddenAndEmptyViewsDoNotShowFrames() throws {
        let view = try view()
        view.isHidden = true
        XCTAssertFalse(view.showsFrames(ignoringOcclusion: true))
        view.isHidden = false
        view.frame = .zero
        XCTAssertFalse(view.showsFrames(ignoringOcclusion: true))
    }

    func testFramesStopWhenCoveredAndStartAgainWhenWindowReturns() throws {
        let view = try view(), system = System()
        window.system = system
        let clock = LoomFrameClock(view: view)
        let stop = clock.add(maxFps: 0) { _ in }
        defer { stop() }
        XCTAssertTrue(clock.isRunning)
        system.occluded = true
        NotificationCenter.default.post(name: LoomViewWindow.didChangeOcclusionStateNotification, object: window)
        XCTAssertFalse(clock.isRunning)
        system.occluded = false
        NotificationCenter.default.post(name: LoomViewWindow.didChangeOcclusionStateNotification, object: window)
        XCTAssertTrue(clock.isRunning)
        window.isMiniaturized = true
        XCTAssertFalse(clock.isRunning)
        window.isMiniaturized = false
        XCTAssertTrue(clock.isRunning)
        window.isVisible = false
        XCTAssertFalse(clock.isRunning)
        window.isVisible = true
        XCTAssertTrue(clock.isRunning)
        system.occluded = nil
        NotificationCenter.default.post(name: LoomViewWindow.didChangeOcclusionStateNotification, object: window)
        XCTAssertTrue(clock.isRunning)
    }

    func testViewFramesSkipTicksWhileCoveredOrMinimizedAndResumeWhenBack() throws {
        let view = try view(), system = System()
        window.system = system
        var ticks: [Double] = []
        let stop = view.loomFrames(maxFps: 10) { ticks.append($0) }
        defer { stop() }
        let start = LoomHostMotion.now() + 1
        LoomHostMotion.advance(to: start)
        XCTAssertEqual(ticks.count, 1)
        system.occluded = true
        LoomHostMotion.advance(to: start + 1)
        XCTAssertEqual(ticks.count, 1)
        LoomFrameClock.assumeVisible = true
        LoomHostMotion.advance(to: start + 1)
        XCTAssertEqual(ticks.count, 2)
        LoomFrameClock.assumeVisible = false
        window.isMiniaturized = true
        LoomHostMotion.advance(to: start + 2)
        XCTAssertEqual(ticks.count, 2)
        system.occluded = false
        window.isMiniaturized = false
        LoomHostMotion.advance(to: start + 2)
        XCTAssertEqual(ticks.count, 3)
    }

    func testMediaStopsInCoveredMinimizedAndHiddenWindows() throws {
        let artwork = Artwork(), system = System()
        let view = try view("Media(\"clip\").frame(width: 40, height: 30)") { _ in artwork }
        view.updateNow()
        XCTAssertTrue(artwork.isPlayable)
        window.system = system
        system.occluded = true
        NotificationCenter.default.post(name: LoomViewWindow.didChangeOcclusionStateNotification, object: window)
        XCTAssertFalse(artwork.isPlayable)
        system.occluded = nil
        NotificationCenter.default.post(name: LoomViewWindow.didChangeOcclusionStateNotification, object: window)
        XCTAssertTrue(artwork.isPlayable)
        window.isMiniaturized = true
        XCTAssertFalse(artwork.isPlayable)
        window.isMiniaturized = false
        XCTAssertTrue(artwork.isPlayable)
        window.isVisible = false
        XCTAssertFalse(artwork.isPlayable)
        window.isVisible = true
        XCTAssertTrue(artwork.isPlayable)
        window.isKeyWindow = false
        XCTAssertTrue(artwork.isPlayable)
        view.pausesWhenInactive = true
        XCTAssertFalse(artwork.isPlayable)
        window.isKeyWindow = true
        XCTAssertTrue(artwork.isPlayable)
    }
}
#endif
