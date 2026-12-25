#if LOOM_PORTABLE
import Foundation
import LoomCore
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class PortableScrollViewTests: XCTestCase {
    private let window = LoomViewWindow(size: CGSize(width: 200, height: 200))
    private let scroll = ScrollView(frame: CGRect(x: 20, y: 30, width: 100, height: 50))
    private let document = LoomHostView(frame: CGRect(x: 0, y: 0, width: 100, height: 120))

    override func setUp() {
        window.root.addSubview(scroll)
        scroll.documentView = document
    }

    private func wheel(_ y: CGFloat, at point: CGPoint) -> Bool {
        let event = InputEventStub(dy: y)
        event.locationInWindow = point
        return window.router.pointer(event, blocksSwipe: { false })
    }

    func testTheOffsetStaysInsideTheDocument() {
        var changes = 0
        scroll.onScroll = { changes += 1 }
        scroll.contentView.scroll(to: CGPoint(x: 10, y: 40))
        XCTAssertEqual(scroll.documentVisibleRect, CGRect(x: 0, y: 40, width: 100, height: 50))
        scroll.offset.y = 500
        scroll.offset.y = 500
        XCTAssertEqual(scroll.offset, CGPoint(x: 0, y: 70))
        scroll.offset.y = .nan
        XCTAssertEqual(scroll.offset, .zero)
        XCTAssertEqual(changes, 2)
        XCTAssertEqual(scroll.contentView.documentRect, document.frame)
    }

    func testTheOffsetFollowsNewSizes() {
        scroll.offset.y = 70
        document.setFrameSize(CGSize(width: 100, height: 80))
        XCTAssertEqual(scroll.offset.y, 30)
        scroll.setFrameSize(CGSize(width: 100, height: 60))
        XCTAssertEqual(scroll.offset.y, 20)
        document.setFrameSize(CGSize(width: 100, height: 10))
        XCTAssertEqual(scroll.offset.y, 0)
        XCTAssertEqual(scroll.contentView.documentRect.height, 60)
        scroll.documentView = nil
        XCTAssertNil(document.superview)
        XCTAssertEqual(scroll.documentVisibleRect, .zero)
    }

    func testTheWheelScrollsOnlyUnderThePointer() {
        XCTAssertFalse(wheel(-10, at: CGPoint(x: 5, y: 5)))
        XCTAssertTrue(wheel(-10, at: CGPoint(x: 40, y: 40)))
        XCTAssertEqual(scroll.offset.y, 10)
        XCTAssertFalse(wheel(0, at: CGPoint(x: 40, y: 40)))
        scroll.applyExternalScroll = { _ in true }
        XCTAssertTrue(wheel(-10, at: CGPoint(x: 40, y: 40)))
        XCTAssertEqual(scroll.offset.y, 10)
        scroll.applyExternalScroll = nil
        scroll.removeFromSuperview()
        XCTAssertFalse(wheel(-10, at: CGPoint(x: 40, y: 40)))
    }

    func testHitsReachTheScrolledDocument() {
        let row = LoomHostView(frame: CGRect(x: 0, y: 100, width: 100, height: 20)), other = LoomHostView()
        document.addSubview(row)
        XCTAssertTrue(scroll.hitTest(CGPoint(x: 40, y: 60)) === document)
        scroll.offset.y = 70
        XCTAssertTrue(scroll.hitTest(CGPoint(x: 40, y: 70)) === row)
        XCTAssertNil(scroll.hitTest(CGPoint(x: 40, y: 90)))
        scroll.hitTestRedirect = { hit, _ in hit === row ? other : nil }
        XCTAssertTrue(scroll.hitTest(CGPoint(x: 40, y: 70)) === other)
    }

    func testEditorRevealsTheCaretInDocumentCoordinates() {
        document.setFrameSize(CGSize(width: 200, height: 150))
        let wrapper = LoomHostView(frame: CGRect(x: 8, y: 17, width: 180, height: 130))
        let editor = LoomHostView(frame: CGRect(x: 12, y: 13, width: 160, height: 115))
        document.addSubview(wrapper)
        wrapper.addSubview(editor)
        XCTAssertTrue(editor.enclosingScrollView === scroll)
        var changes = 0
        scroll.onScroll = { changes += 1 }
        let atEdge = CGRect(x: 8, y: 10, width: 1, height: 10)
        XCTAssertFalse(editor.scrollToVisible(atEdge))
        XCTAssertTrue(editor.scrollToVisible(atEdge.offsetBy(dx: 0, dy: 1)))
        XCTAssertEqual(scroll.offset, CGPoint(x: 0, y: 1))
        let last = CGRect(x: 100, y: 95, width: 2, height: 18)
        XCTAssertTrue(editor.scrollToVisible(last))
        XCTAssertEqual(scroll.offset, CGPoint(x: 22, y: 93))
        XCTAssertFalse(editor.scrollToVisible(last))
        XCTAssertTrue(editor.scrollToVisible(CGRect(x: 0, y: 0, width: 0, height: 12)))
        XCTAssertEqual(scroll.offset, CGPoint(x: 20, y: 30))
        XCTAssertEqual(changes, 3)
    }

    func testASelectionLargerThanTheClipDoesNotJumpBetweenItsEdges() {
        scroll.offset.y = 30
        XCTAssertFalse(document.scrollToVisible(CGRect(x: 0, y: 15, width: 90, height: 90)))
        XCTAssertTrue(document.scrollToVisible(CGRect(x: 0, y: 45, width: 90, height: 65)))
        XCTAssertEqual(scroll.offset.y, 45)
        XCTAssertTrue(document.scrollToVisible(CGRect(x: 0, y: 0, width: 90, height: 70)))
        XCTAssertEqual(scroll.offset.y, 20)
    }

    func testOnlyTheNearestDocumentScrollsAndOnlyWhileAttached() {
        let inner = ScrollView(frame: CGRect(x: 10, y: 20, width: 80, height: 30))
        let editor = LoomHostView(frame: CGRect(x: 0, y: 0, width: 80, height: 90))
        document.addSubview(inner)
        inner.documentView = editor
        XCTAssertTrue(inner.enclosingScrollView === scroll)
        XCTAssertTrue(editor.enclosingScrollView === inner)
        let tail = CGRect(x: 0, y: 87, width: 1, height: 12)
        XCTAssertTrue(editor.scrollToVisible(tail))
        XCTAssertEqual(inner.offset.y, 60)
        XCTAssertFalse(editor.scrollToVisible(tail))
        XCTAssertEqual(scroll.offset, .zero)
        editor.removeFromSuperview()
        XCTAssertNil(editor.enclosingScrollView)
        XCTAssertFalse(editor.scrollToVisible(tail))
    }

    func testRevealKeepsTheTargetInsideTheInsets() {
        document.setFrameSize(CGSize(width: 200, height: 150))
        scroll.contentInsets = NSEdgeInsets(top: 10, left: 8, bottom: 6, right: 12)
        scroll.offset = CGPoint(x: 20, y: 30)
        let leading = CGRect(x: 24, y: 35, width: 4, height: 4)
        XCTAssertTrue(document.scrollToVisible(leading))
        XCTAssertEqual(scroll.offset, CGPoint(x: 16, y: 25))
        XCTAssertFalse(document.scrollToVisible(leading))

        let trailing = CGRect(x: 106, y: 72, width: 4, height: 4)
        XCTAssertTrue(document.scrollToVisible(trailing))
        XCTAssertEqual(scroll.offset, CGPoint(x: 22, y: 32))
        XCTAssertFalse(document.scrollToVisible(trailing))
    }

    func testReplacingTheDocumentKeepsTheLeadingInsetsVisible() {
        scroll.contentInsets = NSEdgeInsets(top: 10, left: 8, bottom: 0, right: 0)
        XCTAssertEqual(scroll.offset, CGPoint(x: -8, y: -10))
        scroll.offset.y = 25
        scroll.documentView = LoomHostView(frame: document.frame)
        XCTAssertEqual(scroll.offset, CGPoint(x: -8, y: -10))
    }

    func testInvalidGeometryLeavesTheScrollPositionAlone() {
        scroll.offset.y = 40
        for rect in [CGRect.null, .infinite, CGRect(x: CGFloat.nan, y: 96, width: 1, height: 8)] {
            XCTAssertFalse(document.scrollToVisible(rect))
            XCTAssertEqual(scroll.offset.y, 40)
        }
    }

    func testRemovingAnAnimationLeavesTheLayerInPlace() {
        let layer = SimpleLayer(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        var ends: [Bool] = []
        layer.animatePosition(from: CGPoint(x: 30, y: 0), to: .zero, duration: 5) { ends.append($0) }
        layer.animateAlpha(from: 0, to: 1, duration: 5) { ends.append($0) }
        layer.removeAnimation(forKey: "position")
        XCTAssertEqual(layer.shownFrame.origin, .zero)
        XCTAssertLessThan(layer.shownOpacity, 1)
        layer.removeAnimation(forKey: "opacity")
        XCTAssertEqual(layer.shownOpacity, 1)
        XCTAssertEqual(ends, [false, false])
    }
}
#endif
