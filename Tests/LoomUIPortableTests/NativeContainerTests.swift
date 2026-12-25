#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
import LoomNavigation
import LoomUI
import XCTest

final class NativeContainerTests: XCTestCase {
    private class LibraryControl: LoomHostProvider {
        let library = LoomHostView(frame: CGRect(x: 7, y: 7, width: 300, height: 300))
        var nativeHost: LoomHost { library }
        let hitPolicy: LoomNativeHitPolicy
        var updates: [Double] = []
        init(_ policy: LoomNativeHitPolicy = .none) { hitPolicy = policy }
        func update(_ element: Element, theme: LoomTheme, animated: Bool) { updates.append(Double(element.style.value)) }
    }

    private final class LibraryPlayer: LibraryControl, LoomNativePlaybackControl {
        var playable: [Bool] = []
        var playsInBackgroundWindow = false
        func setPlayable(_ playable: Bool) { self.playable.append(playable) }
    }

    private final class Placed: LoomHostProvider {
        let nativeHost: LoomHost = LoomHostView(frame: .zero)
        let followsAncestorOpacity = true, followsAncestorMotion = true, followsAncestorTransforms = true, clipsToScrollViewport = true
        let hitPolicy = LoomNativeHitPolicy.subviews
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
        func frame(for rect: CGRect) -> CGRect { rect.insetBy(dx: 5, dy: 5) }
    }

    private let window = LoomViewWindow(size: CGSize(width: 300, height: 200))
    private let source = """
    state mirrored = false
    state big = false
    state covered = 0
    ZStack(alignment: .topLeading) {
        Rect().frame(width: 300, height: 200).onTap { }
        Media("video").frame(width: big ? 240 : 190, height: 106).value(covered).scaleX(mirrored ? -1 : 1).cornerRadius(big ? 20 : 12, curve: "continuous").offset(x: 20, y: 10).id("video")
    }.frame(width: 300, height: 200)
    """

    private let now = LoomHostMotion.now
    private var time = 0.0

    override func setUp() {
        super.setUp()
        time = max(LoomHostClock.now, LoomHostMotion.latest)
        LoomHostMotion.now = { [unowned self] in time }
    }

    override func tearDown() {
        LoomHostMotion.now = now
        super.tearDown()
    }

    private func stage(_ control: LoomNativeControl, _ source: String? = nil) throws -> (LoomView, LoomNativeContainer) {
        let container = LoomNativeContainer.wrapping(control)
        return (try show(source ?? self.source) { _, _ in container }, container)
    }

    private func show(_ source: String, _ media: @escaping LoomNativeControlFactory) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(source), frame: window.root.bounds, media: media, trust: .app)
        window.root.addSubview(view)
        view.updateNow()
        return view
    }

    private func set(_ view: LoomView, _ name: String, _ value: Value) {
        view.runtime.set(name, value)
        view.updateNow()
    }

    private func surface(_ container: LoomNativeContainer) throws -> LoomNativeContainerView { try XCTUnwrap(container.view as? LoomNativeContainerView) }

    func testMirroringKeepsTheFrameAndLeavesTheLibraryViewAlone() throws {
        let control = LibraryControl()
        let (view, container) = try stage(control)
        let surface = try surface(container), frame = CGRect(x: 20, y: 10, width: 190, height: 106)
        XCTAssertTrue(container.mountHost === container.view && container.view.superview === view)
        XCTAssertTrue(control.library.superview === surface)
        XCTAssertEqual(surface.frame, frame)
        XCTAssertEqual(control.library.frame, CGRect(origin: .zero, size: frame.size))
        XCTAssertEqual(surface.mirror, CGPoint(x: 1, y: 1))
        set(view, "mirrored", .bool(true))
        XCTAssertEqual(surface.mirror, CGPoint(x: -1, y: 1))
        XCTAssertEqual(surface.frame, frame)
        XCTAssertEqual(control.library.frame, CGRect(origin: .zero, size: frame.size))
        XCTAssertEqual(control.library.cornerRadius, 0)
        XCTAssertEqual(control.library.layer?.affineTransform.isIdentity, true)
        set(view, "big", .bool(true))
        XCTAssertEqual(surface.frame, CGRect(x: 20, y: 10, width: 240, height: 106))
        XCTAssertEqual(control.library.frame, CGRect(x: 0, y: 0, width: 240, height: 106))
        set(view, "mirrored", .bool(false))
        XCTAssertEqual(surface.mirror, CGPoint(x: 1, y: 1))
        XCTAssertEqual(surface.frame, CGRect(x: 20, y: 10, width: 240, height: 106))
    }

    func testCornersClipTheContainerAndTakeTheLargestRadius() throws {
        let (view, container) = try stage(LibraryControl())
        XCTAssertEqual(container.view.cornerRadius, 12)
        XCTAssertEqual(container.view.layer?.loomContinuousCorners, true)
        XCTAssertTrue(container.view.masksToBounds)
        set(view, "big", .bool(true))
        XCTAssertEqual(container.view.cornerRadius, 20)
        let (_, topped) = try stage(LibraryControl(), "Media(\"video\").frame(width: 80, height: 60).cornerRadius(topLeading: 6, topTrailing: 9)")
        XCTAssertEqual(topped.view.cornerRadius, 9)
        XCTAssertEqual(topped.view.layer?.loomContinuousCorners, false)
    }

    private func pass(_ seconds: Double) {
        time += seconds
        LoomHostMotion.advance(to: time)
    }

    func testARadiusGlidesFromWhatIsShownAndJumpsWithoutAnAnimation() throws {
        let (view, container) = try stage(LibraryControl(), """
        state radius = 10
        state seconds = 1
        Media("video").frame(width: 80, height: 60).cornerRadius(radius).animation(duration: seconds, curve: "linear")
        """)
        func shows(_ radius: CGFloat, line: UInt = #line) { XCTAssertEqual(container.view.shownCornerRadius, radius, accuracy: 0.01, line: line) }
        set(view, "radius", .int(20))
        XCTAssertEqual(container.view.cornerRadius, 20)
        shows(10)
        pass(0.5)
        shows(15)
        set(view, "radius", .int(5))
        shows(15)
        pass(0.5)
        shows(10)
        pass(0.6)
        shows(5)
        set(view, "seconds", .int(0))
        set(view, "radius", .int(12))
        shows(12)
        window.inLiveResize = true
        set(view, "seconds", .int(1))
        set(view, "radius", .int(30))
        shows(30)
    }

    func testAMoveSlidesFromWhatIsShownAndStopsWithoutACurve() throws {
        let control = LibraryControl()
        let (_, container) = try stage(control)
        let view = container.view, linear = LoomCurve(kind: .timing("linear"), duration: 1, delay: 0)
        container.move(to: CGRect(x: 120, y: 10, width: 100, height: 60), curve: linear)
        XCTAssertEqual(view.frame, CGRect(x: 120, y: 10, width: 100, height: 60))
        XCTAssertEqual(control.library.frame, CGRect(x: 0, y: 0, width: 100, height: 60))
        XCTAssertEqual(view.shownFrame.minX, 20, accuracy: 0.01)
        pass(0.5)
        XCTAssertEqual(view.shownFrame.minX, 70, accuracy: 0.01)
        container.move(to: CGRect(x: 170, y: 10, width: 100, height: 60), curve: linear)
        XCTAssertEqual(view.shownFrame.minX, 70, accuracy: 0.01)
        pass(0.5)
        XCTAssertEqual(view.shownFrame.minX, 120, accuracy: 0.01)
        container.move(to: CGRect(x: 120, y: 10, width: 100, height: 60), curve: linear)
        XCTAssertEqual(view.shownFrame.minX, 120, accuracy: 0.01)
        XCTAssertEqual(view.shownFrame.width, 122.5, accuracy: 0.01)
        pass(1)
        container.move(to: CGRect(x: 120, y: 10, width: 100, height: 60), curve: linear)
        XCTAssertFalse(view.isSliding)
        container.move(to: CGRect(x: 20, y: 10, width: 100, height: 60), curve: linear)
        pass(0.25)
        XCTAssertTrue(view.isSliding)
        let target = CGRect(x: 5, y: 5, width: 80, height: 40)
        container.move(to: target, curve: nil)
        XCTAssertFalse(view.isSliding)
        XCTAssertEqual(view.shownFrame, target)
        XCTAssertEqual(control.library.frame, CGRect(x: 0, y: 0, width: 80, height: 40))
    }

    func testNoHitAreaUnlessTheControlWantsOne() throws {
        for (policy, hits) in [(LoomNativeHitPolicy.none, false), (.view, true)] {
            let control = LibraryControl(policy)
            let (view, container) = try stage(control)
            XCTAssertEqual(container.view.hitTest(CGPoint(x: 100, y: 60)) === control.library, hits)
            XCTAssertEqual(container.view.hitTest(CGPoint(x: 100, y: 60)) != nil, hits)
            XCTAssertNil(container.view.hitTest(CGPoint(x: 5, y: 5)))
            XCTAssertEqual(view.hitTest(CGPoint(x: 100, y: 60)) === view, !hits)
            view.removeFromSuperview()
        }
    }

    func testThePlacementIsTheChoiceOfTheWrappedControl() {
        let container = LoomNativeContainer.wrapping(Placed()), plain = LoomNativeContainer.wrapping(LibraryControl())
        XCTAssertEqual(container.hitPolicy, .subviews)
        XCTAssertTrue(container.followsAncestorOpacity && container.followsAncestorMotion && container.clipsToScrollViewport)
        XCTAssertFalse(container.followsAncestorTransforms)
        XCTAssertEqual(container.frame(for: CGRect(x: 0, y: 0, width: 100, height: 50)), CGRect(x: 5, y: 5, width: 90, height: 40))
        XCTAssertFalse(plain.followsAncestorOpacity || plain.followsAncestorMotion || plain.clipsToScrollViewport)
        XCTAssertEqual(plain.frame(for: CGRect(x: 0, y: 0, width: 100, height: 50)), CGRect(x: 0, y: 0, width: 100, height: 50))
    }

    func testPlaybackReachesTheWrappedControl() throws {
        XCTAssertFalse(LoomNativeContainer.wrapping(LibraryControl()) is LoomNativePlaybackControl)
        let player = LibraryPlayer()
        let (view, container) = try stage(player)
        let playback = try XCTUnwrap(container as? LoomNativePlaybackControl)
        XCTAssertEqual(player.playable, [true])
        XCTAssertFalse(playback.playsInBackgroundWindow)
        player.playsInBackgroundWindow = true
        XCTAssertTrue(playback.playsInBackgroundWindow)
        view.setPlaybackActive(false)
        XCTAssertEqual(player.playable, [true, false])
        view.setPlaybackActive(true)
        view.removeFromSuperview()
        XCTAssertEqual(player.playable, [true, false, true, false])
    }

    func testALibraryViewWrappedAgainLeavesItsFirstContainer() {
        let control = LibraryControl()
        let first = LoomNativeContainer.wrapping(control), second = LoomNativeContainer.wrapping(control)
        XCTAssertTrue(first.view.subviews.isEmpty)
        XCTAssertTrue(control.library.superview === second.view)
        second.view.frame = CGRect(x: 0, y: 0, width: 60, height: 40)
        first.view.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        XCTAssertEqual(control.library.frame, CGRect(x: 0, y: 0, width: 60, height: 40))
    }

    func testTheLivePreviewOfAModelIsWrappedWhereverItsHostPutsIt() throws {
        let live = LoomHostView(frame: .zero)
        let view = try show("""
        state live = true
        VStack {
            ZStack { Media(live ? "modelpreview:live" : "").fillWidth().fillHeight().cornerRadius(10).id("preview") }.frame(width: 120, height: 90)
        }
        """) { element, _ in
            element.style.image == "modelpreview:live" ? LoomNativeContainer.wrapping(LoomDocumentModalView.HostedControl(view: live)) : nil
        }
        let container = try XCTUnwrap(view.element(id: "preview").flatMap(view.nativeView))
        XCTAssertTrue(live.superview === container && live.window === window)
        XCTAssertEqual(container.cornerRadius, 10)
        XCTAssertEqual(live.frame, CGRect(x: 0, y: 0, width: 120, height: 90))
        XCTAssertTrue(view.hitTest(CGPoint(x: container.frame.midX, y: container.frame.midY)) === live)
        view.removeFromSuperview()
        XCTAssertNil(live.window)
    }

    func testTheVideoOfACallTakesItsSizeAndCoverAndGoesUnderItsSiblings() throws {
        final class VideoControl: LoomHostProvider {
            let video = LoomHostView(frame: .zero)
            var nativeHost: LoomHost { video }
            var hitPolicy: LoomNativeHitPolicy { .none }
            var isCovered = false, sizes: [CGSize] = []
            func update(_ element: Element, theme: LoomTheme, animated: Bool) { isCovered = element.style.value > 0 }
            func frame(for rect: CGRect) -> CGRect {
                sizes.append(rect.size)
                return rect
            }
        }
        let control = VideoControl(), container = LoomNativeContainer.wrapping(control)
        container.view.layer?.zPosition = -1
        let view = try show(source) { _, _ in container }, sibling = LoomHostView(frame: .zero)
        XCTAssertEqual(control.sizes.last, CGSize(width: 190, height: 106))
        XCTAssertFalse(control.isCovered)
        set(view, "covered", .int(1))
        XCTAssertTrue(control.isCovered)
        set(view, "big", .bool(true))
        XCTAssertEqual(control.sizes.last, CGSize(width: 240, height: 106))
        XCTAssertEqual(control.video.frame.size, CGSize(width: 240, height: 106))
        view.addSubview(sibling, positioned: .below, relativeTo: container.view)
        XCTAssertEqual(view.paintedSubviews.map { $0 === container.view }, [true, false])
        XCTAssertTrue(view.hitTest(CGPoint(x: 100, y: 60)) === view)
    }
}
#endif
