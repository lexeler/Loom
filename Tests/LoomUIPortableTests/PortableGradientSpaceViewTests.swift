#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class PortableGradientSpaceViewTests: XCTestCase {
    private var asked: [CGFloat] = []
    private var frames = 0

    override func setUp() {
        super.setUp()
        LoomHostMotion.onNeedsFrame = { [unowned self] in self.frames += 1 }
    }

    override func tearDown() {
        LoomHostMotion.onNeedsFrame = nil
        LoomView.makeSurface = nil
        super.tearDown()
    }

    private func view(_ source: String = "Rect()") throws -> LoomView {
        LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 30, height: 20), trust: .app)
    }

    private func color(_ y: CGFloat) -> LoomColor {
        asked.append(y)
        return LoomColor(red: max(0, min(1, y / 100)), green: 0, blue: 0, alpha: 1)
    }

    private func reds(_ view: LoomView, _ element: Element, _ fields: [String: Value], top: CGFloat, height: CGFloat = 20) -> [CGFloat]? {
        let gradient = Value.record(LoomRecord(fields))
        let colors = view.gradientSpaces.colors(of: element, gradient: gradient, top: top, height: height)
        return colors?.map { (($0.components?.first ?? -1) * 100).rounded() }
    }

    func testColorsComeFromTheSpaceUnderTheElement() throws {
        let view = try view(), root = try XCTUnwrap(view.runtime.root)
        let card: [String: Value] = ["space": "card", "samples": 3]
        XCTAssertNil(reds(view, root, card, top: 10))
        view.setGradientSpace("card", offset: 5) { [unowned self] in self.color($0) }
        XCTAssertEqual(reds(view, root, card, top: 10), [15, 25, 35])
        XCTAssertEqual(reds(view, root, ["space": "card", "sampleAt": 7, "samples": 2], top: 10), [22, 22])
        XCTAssertNil(reds(view, root, ["space": "other"], top: 10))
        XCTAssertNil(reds(view, root, ["colors": .list([])], top: 10))
    }

    func testAScrollKeepsTheColorsAndAMovedSpaceTakesNewOnes() throws {
        let view = try view("state gap = 2\nVStack(spacing: 0) { Rect().frame(height: gap); Rect().frame(height: 6) }")
        view.layoutSubtreeIfNeeded()
        let root = try XCTUnwrap(view.runtime.root?.children.last)
        let card: [String: Value] = ["space": "card", "samples": 2]
        view.setGradientSpace("card", offset: 0) { [unowned self] in self.color($0) }
        XCTAssertEqual(reds(view, root, card, top: 10), [10, 30])
        asked = []
        XCTAssertEqual(reds(view, root, card, top: 40), [10, 30])
        XCTAssertEqual(asked, [])
        view.setGradientSpaceOffset("card", 20)
        XCTAssertEqual(reds(view, root, card, top: 40), [60, 80])
        view.runtime.set("gap", .double(9))
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(reds(view, root, card, top: 44), [64, 84])
        view.removeGradientSpace("card")
        XCTAssertNil(reds(view, root, card, top: 44))
    }

    func testAFrameIsAskedOnlyWhenASpaceChanges() throws {
        let view = try view()
        view.setGradientSpace("card", offset: 0) { [unowned self] in self.color($0) }
        frames = 0
        view.setGradientSpaceOffset("card", 0)
        view.setGradientSpaceOffset("other", 3)
        view.removeGradientSpace("other")
        XCTAssertEqual(frames, 0)
        view.setGradientSpaceOffset("card", 1)
        view.removeGradientSpace("card")
        XCTAssertEqual(frames, 2)
    }

    func testElementsThatAreGoneAreForgotten() throws {
        let view = try view()
        view.setGradientSpace("card", offset: 0) { [unowned self] in self.color($0) }
        for _ in 0..<200 {
            let other = try self.view()
            _ = reds(view, try XCTUnwrap(other.runtime.root), ["space": "card"], top: 0)
        }
        XCTAssertLessThanOrEqual(view.gradientSpaces.count, 64)
    }

    func testTheSurfaceGetsTheSpacesOfItsView() throws {
        var requested: [LoomSurfaceGradientSpaces] = []
        LoomView.makeSurface = { request in
            requested.append(request.gradientSpaces)
            return nil
        }
        let view = try view()
        XCTAssertEqual(requested.count, 1)
        XCTAssertTrue(requested.first === view.gradientSpaces)
    }
}
#endif
