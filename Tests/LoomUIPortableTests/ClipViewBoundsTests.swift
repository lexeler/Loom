#if LOOM_PORTABLE
import Foundation
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class ClipViewBoundsTests: XCTestCase {
    private final class Seen: @unchecked Sendable {
        var rects: [CGRect] = []
    }

    private let scroll = ScrollView(frame: CGRect(x: 0, y: 0, width: 100, height: 50))
    private let seen = Seen()
    private var observer: NSObjectProtocol?

    override func setUp() {
        scroll.documentView = LoomHostView(frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        observer = NotificationCenter.default.addObserver(forName: Notification.Name("NSViewBoundsDidChangeNotification"),
                                                          object: scroll.contentView, queue: nil) { [seen, weak scroll] _ in
            seen.rects.append(scroll?.documentVisibleRect ?? .zero)
        }
    }

    override func tearDown() { observer.map(NotificationCenter.default.removeObserver) }

    func testTheClipViewTellsWhenTheVisiblePartMovesOrResizes() {
        scroll.offset = CGPoint(x: 0, y: 120)
        XCTAssertEqual(seen.rects, [CGRect(x: 0, y: 120, width: 100, height: 50)])
        scroll.offset = CGPoint(x: 0, y: 120)
        XCTAssertEqual(seen.rects.count, 1)
        scroll.frame.size.height = 80
        XCTAssertEqual(seen.rects.last, CGRect(x: 0, y: 120, width: 100, height: 80))
    }

    func testAClipViewAskedToStayQuietSaysNothing() {
        scroll.contentView.postsBoundsChangedNotifications = false
        scroll.offset = CGPoint(x: 0, y: 120)
        scroll.frame.size.height = 80
        XCTAssertEqual(seen.rects, [])
    }
}
#endif
