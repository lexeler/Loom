#if LOOM_PORTABLE
import Foundation
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class EnclosingScrollTests: XCTestCase {
    private final class Seen: @unchecked Sendable {
        var rects: [CGRect] = []
    }

    private let scroll = ScrollView(frame: CGRect(x: 0, y: 0, width: 100, height: 50))
    private let document = LoomHostView(frame: CGRect(x: 0, y: 0, width: 300, height: 400))
    private let row = LoomHostView(frame: CGRect(x: 10, y: 200, width: 40, height: 20))

    override func setUp() {
        scroll.documentView = document
        document.addSubview(row)
    }

    private func show(y: CGFloat, height: CGFloat, from offset: CGFloat) -> CGFloat {
        scroll.offset = CGPoint(x: 0, y: offset)
        document.scrollToVisible(CGRect(x: 0, y: y, width: 100, height: height))
        return scroll.offset.y
    }

    func testAViewFindsTheScrollViewAroundItAndNotItself() {
        XCTAssertTrue(row.enclosingScrollView === scroll)
        XCTAssertTrue(document.enclosingScrollView === scroll)
        XCTAssertNil(scroll.enclosingScrollView)
        XCTAssertNil(LoomHostView().enclosingScrollView)
    }

    func testTheNearestScrollViewAnswers() {
        let inner = ScrollView(frame: CGRect(x: 0, y: 0, width: 40, height: 20))
        let content = LoomHostView(frame: CGRect(x: 0, y: 0, width: 40, height: 90))
        inner.documentView = content
        row.addSubview(inner)
        XCTAssertTrue(content.enclosingScrollView === inner)
        XCTAssertTrue(inner.enclosingScrollView === scroll)
    }

    func testAViewIsScrolledIntoSightOnce() {
        XCTAssertTrue(row.scrollToVisible(row.bounds))
        XCTAssertEqual(scroll.offset, CGPoint(x: 0, y: 170))
        XCTAssertFalse(row.scrollToVisible(row.bounds))
        XCTAssertEqual(scroll.offset, CGPoint(x: 0, y: 170))
    }

    func testARectIsShownByTheShortestWay() {
        XCTAssertEqual(show(y: 200, height: 20, from: 300), 200)
        XCTAssertEqual(show(y: 110, height: 90, from: 100), 110)
        XCTAssertEqual(show(y: 40, height: 90, from: 100), 80)
        XCTAssertEqual(show(y: 80, height: 90, from: 100), 100)
        XCTAssertEqual(show(y: 110, height: 20, from: 100), 100)
        XCTAssertEqual(show(y: 390, height: 40, from: 0), 350)
    }

    func testBothDirectionsAreShownWhereverTheDocumentLies() {
        document.setFrameOrigin(CGPoint(x: 5, y: 7))
        scroll.offset = .zero
        XCTAssertTrue(document.scrollToVisible(CGRect(x: 250, y: 100, width: 20, height: 10)))
        XCTAssertEqual(scroll.documentVisibleRect, CGRect(x: 170, y: 60, width: 100, height: 50))
    }

    func testAViewOutsideTheDocumentScrollsNothing() {
        let overlay = LoomHostView(frame: CGRect(x: 0, y: 500, width: 10, height: 10))
        scroll.addSubview(overlay)
        XCTAssertFalse(overlay.scrollToVisible(overlay.bounds))
        XCTAssertFalse(LoomHostView().scrollToVisible(CGRect(x: 0, y: 500, width: 10, height: 10)))
        XCTAssertEqual(scroll.offset, .zero)
    }

    func testTheClipViewTellsWhenTheVisiblePartChanges() {
        let seen = Seen()
        let observer = NotificationCenter.default.addObserver(forName: Notification.Name("NSViewBoundsDidChangeNotification"),
                                                              object: scroll.contentView, queue: nil) { [weak scroll] _ in
            seen.rects.append(scroll?.documentVisibleRect ?? .zero)
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        scroll.offset = CGPoint(x: 0, y: 120)
        XCTAssertEqual(seen.rects, [CGRect(x: 0, y: 120, width: 100, height: 50)])
        scroll.offset = CGPoint(x: 0, y: 120)
        XCTAssertEqual(seen.rects.count, 1)
        scroll.frame.size.height = 80
        XCTAssertEqual(seen.rects.last, CGRect(x: 0, y: 120, width: 100, height: 80))
        let count = seen.rects.count
        scroll.contentView.postsBoundsChangedNotifications = false
        scroll.offset = .zero
        XCTAssertEqual(seen.rects.count, count)
    }
}
#endif
