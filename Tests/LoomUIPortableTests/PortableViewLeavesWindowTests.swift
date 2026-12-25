#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class PortableViewLeavesWindowTests: XCTestCase {
    private final class Surface: LoomViewSurface {
        let session: LoomLayoutSession
        var inputCaptureHint: String?
        var textSelection: LoomSurfaceSelection?
        var holdsSwipedRow = true

        init(_ request: LoomViewSurfaceRequest) { session = LoomPlainSurface(request).session }

        func wear(_ theme: LoomTheme) {}
        func closeSwipedRow() { holdsSwipedRow = false }
    }

    override func tearDown() {
        LoomView.makeSurface = nil
        super.tearDown()
    }

    private func held() throws -> (LoomViewWindow, LoomView, Surface) {
        LoomView.makeSurface = { Surface($0) }
        let view = LoomView(document: try LoomCompiler.compile("Text(\"Hello\").id(\"text\")"), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 100, height: 100), trust: .app)
        let window = LoomViewWindow(size: CGSize(width: 100, height: 100)), surface = try XCTUnwrap(view.surface as? Surface)
        window.root.addSubview(view)
        surface.textSelection = LoomSurfaceSelection(try XCTUnwrap(view.element(id: "text")), NSRange(location: 0, length: 3))
        surface.holdsSwipedRow = true
        return (window, view, surface)
    }

    func testAViewThatLeavesItsWindowForgetsTheSelectionAndClosesTheRow() throws {
        let (window, view, surface) = try held()
        view.removeFromSuperview()
        XCTAssertNil(surface.textSelection)
        XCTAssertFalse(surface.holdsSwipedRow)
        window.root.addSubview(view)
        XCTAssertNil(surface.textSelection)
    }

    func testAHiddenViewKeepsThem() throws {
        let (_, view, surface) = try held()
        view.isHidden = true
        view.isHidden = false
        XCTAssertNotNil(surface.textSelection)
        XCTAssertTrue(surface.holdsSwipedRow)
    }

    func testAViewThatMovesToAnotherWindowKeepsThem() throws {
        let (_, view, surface) = try held(), other = LoomViewWindow(size: CGSize(width: 100, height: 100))
        view.move(to: other)
        XCTAssertNotNil(surface.textSelection)
        XCTAssertTrue(surface.holdsSwipedRow)
    }
}
#endif
