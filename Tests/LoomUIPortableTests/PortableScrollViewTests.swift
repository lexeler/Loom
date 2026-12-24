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

    func testDustCoversOnlyTheWords() throws {
        let layer = SpoilerDust.make(), size = CGRect(x: 0, y: 0, width: 60, height: 20)
        SpoilerDust.update(layer, rect: size, color: .black, wordRects: [CGRect(x: 40, y: 0, width: 20, height: 20)], birthRate: 10)
        let picture = try XCTUnwrap(layer.picture), scale = Int(layer.contentsScale)
        XCTAssertEqual(picture.width, 60 * scale)
        let (row, pixels) = try XCTUnwrap(picture.bgraPixels(space: LoomRasterSpace.sRGB))
        let painted = pixels.indices.filter { $0 % 4 == 3 && pixels[$0] > 0 }.map { $0 % row / 4 }
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(painted.min()), 40 * scale)
        SpoilerDust.update(layer, rect: size, color: .black, wordRects: [size], birthRate: 0)
        XCTAssertNil(layer.contents)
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
