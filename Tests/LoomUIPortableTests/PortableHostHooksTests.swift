#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class PortableHostHooksTests: XCTestCase {
    private func view(_ source: String = "Rect().id(\"box\")") throws -> LoomView {
        LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 100, height: 100), trust: .app)
    }

    func testAViewHearsWhenItOrAParentIsHidden() throws {
        let window = LoomViewWindow(size: CGSize(width: 200, height: 200)), parent = LoomHostView(frame: window.root.bounds), view = try view()
        var log: [String] = []
        view.onHostHide = { log.append("hide") }
        view.onHostUnhide = { log.append("unhide") }
        window.root.addSubview(parent)
        parent.addSubview(view)
        parent.isHidden = true
        view.isHidden = true
        XCTAssertEqual(log, ["hide"])
        parent.isHidden = false
        XCTAssertEqual(log, ["hide"])
        view.isHidden = false
        XCTAssertEqual(log, ["hide", "unhide"])
    }

    func testAViewReportsTheAreaThatShows() throws {
        let window = LoomViewWindow(size: CGSize(width: 200, height: 200)), parent = LoomHostView(frame: window.root.bounds), view = try view()
        var areas: [CGRect] = []
        view.onVisibleRectChange = { areas.append($0) }
        parent.addSubview(view)
        XCTAssertEqual(areas, [])
        window.root.addSubview(parent)
        XCTAssertEqual(areas, [CGRect(x: 0, y: 0, width: 100, height: 100)])
        parent.frame = CGRect(x: 0, y: 0, width: 200, height: 40)
        view.setFrameOrigin(CGPoint(x: 0, y: -30))
        XCTAssertEqual(areas.dropFirst(), [CGRect(x: 0, y: 0, width: 100, height: 40), CGRect(x: 0, y: 30, width: 100, height: 40)])
        parent.setFrameOrigin(.zero)
        XCTAssertEqual(areas.count, 3)
        view.onVisibleRectChange = nil
        parent.frame = window.root.bounds
        XCTAssertEqual(areas.count, 3)
    }

    func testAViewPlaysTheKeyframesOfAnElement() throws {
        let view = try view("Rect().id(\"box\").keyframes(opacity: [1, 0], duration: 1)"), page = LoomHostView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertTrue(view.mirrorKeyframes(of: "box", onto: page))
        XCTAssertTrue(page.isAnimatingKeyframes)
        view.stopMirroringKeyframes(onto: page)
        XCTAssertFalse(page.isAnimatingKeyframes)
    }

    func testAWheelNothingScrollsReachesTheFallbackBeforeTheParent() throws {
        final class Parent: LoomHostView {
            var wheels = 0
            override func scrollWheel(with event: LoomInputEvent) { wheels += 1 }
        }
        let view = try view(), parent = Parent(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        parent.addSubview(view)
        var heard = 0, takes = true
        view.onUnconsumedScrollWheel = { _ in heard += 1; return takes }
        view.scrollWheel(with: InputEventStub(dy: -20))
        XCTAssertEqual([heard, parent.wheels], [1, 0])
        takes = false
        view.scrollWheel(with: InputEventStub(dy: -20))
        XCTAssertEqual([heard, parent.wheels], [2, 1])
        LoomView.makeSurface = { ScrollingSurface($0) }
        defer { LoomView.makeSurface = nil }
        let list = try self.view()
        list.onUnconsumedScrollWheel = { _ in heard += 1; return true }
        list.scrollWheel(with: InputEventStub(dy: -20))
        XCTAssertEqual(heard, 2)
    }

    private final class ScrollingSurface: LoomViewSurface {
        let session: LoomLayoutSession
        var inputCaptureHint: String?
        init(_ request: LoomViewSurfaceRequest) { session = LoomPlainSurface(request).session }
        func wear(_ theme: LoomTheme) {}
        func scroll(_ event: LoomInputEvent, at point: CGPoint) -> Bool { true }
    }

    func testANewDocumentKeepsTheSwipeHooks() throws {
        final class Surface: LoomViewSurface {
            let session: LoomLayoutSession
            var inputCaptureHint: String?
            var onSwipedRowChange: ((String?) -> Void)?
            var makeSwipeIcon: LoomRevealIconFactory?
            var swipedRow: LoomSurfaceSwipe? { LoomSurfaceSwipe("row", isOpen: true, isTracked: false) }
            init(_ request: LoomViewSurfaceRequest) { session = LoomPlainSurface(request).session }
            func wear(_ theme: LoomTheme) {}
        }
        LoomView.makeSurface = { Surface($0) }
        defer { LoomView.makeSurface = nil }
        let view = try view()
        var shown: [String?] = []
        view.onRevealChange = { shown.append($0) }
        view.makeRevealIcon = { _, _, _, _ in nil }
        view.update(context: view.context, document: try LoomCompiler.compile("Rect().id(\"other\")"))
        let surface = try XCTUnwrap(view.surface as? Surface)
        surface.onSwipedRowChange?("row")
        XCTAssertEqual(shown, ["row"])
        XCTAssertNotNil(surface.makeSwipeIcon)
        XCTAssertTrue(view.isRevealOpen && !view.isTrackingReveal)
    }
}
#endif
