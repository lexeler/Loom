#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
import LoomNavigation
@testable import LoomUI
import XCTest

final class VisibleRectHookPortableTests: XCTestCase {
    private func document(_ height: Int) throws -> Document { try LoomCompiler.compile("VStack { Rect().frame(width: 200, height: \(height)) }") }

    func testAViewReportsItsVisibleRectOnScrollsAndResizes() throws {
        let window = LoomViewWindow(size: CGSize(width: 200, height: 100)), scroll = ScrollView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        let view = LoomView(document: try document(1000), frame: CGRect(x: 0, y: 0, width: 200, height: 1000))
        var reported: [CGRect] = []
        view.onVisibleRectChange = { reported.append($0) }
        scroll.documentView = view
        XCTAssertEqual(reported, [])
        window.root.addSubview(scroll)
        XCTAssertEqual(reported, [CGRect(x: 0, y: 0, width: 200, height: 100)])

        scroll.offset = CGPoint(x: 0, y: 300)
        scroll.offset = CGPoint(x: 0, y: 300)
        XCTAssertEqual(reported.dropFirst(), [CGRect(x: 0, y: 300, width: 200, height: 100)])

        scroll.setFrameSize(CGSize(width: 200, height: 60))
        XCTAssertEqual(reported.last, CGRect(x: 0, y: 300, width: 200, height: 60))
        view.setFrameSize(CGSize(width: 200, height: 330))
        XCTAssertEqual(reported.last, view.visibleRect)
        view.setFrameSize(CGSize(width: 200, height: 1000))

        view.onVisibleRectChange = nil
        let count = reported.count
        scroll.offset = CGPoint(x: 0, y: 500)
        XCTAssertEqual(reported.count, count)

        var again: [CGRect] = []
        view.onVisibleRectChange = { again.append($0) }
        XCTAssertEqual(again, [CGRect(x: 0, y: 500, width: 200, height: 60)])
        view.removeFromSuperview()
        scroll.offset = .zero
        XCTAssertEqual(again.count, 1)
    }

    func testAViewReportsWhenAnAncestorMovesAndAfterItMovedToAnother() throws {
        let window = LoomViewWindow(size: CGSize(width: 200, height: 100)), list = LoomHostView(frame: window.root.bounds)
        let rows = [0, 70].map { LoomHostView(frame: CGRect(x: 0, y: $0, width: 200, height: 60)) }
        rows.forEach { list.addSubview($0) }
        window.root.addSubview(list)
        let view = LoomView(document: try document(60), frame: CGRect(x: 0, y: 0, width: 200, height: 60))
        rows[0].addSubview(view)
        var reported: [CGFloat] = []
        view.onVisibleRectChange = { reported.append($0.height) }
        rows[0].setFrameOrigin(CGPoint(x: 0, y: 70))
        rows[0].setFrameOrigin(CGPoint(x: 0, y: 10))
        XCTAssertEqual(reported, [60, 30, 60])
        rows[1].addSubview(view)
        XCTAssertEqual(reported, [60, 30, 60, 30])
        rows[0].setFrameOrigin(CGPoint(x: 0, y: 90))
        XCTAssertEqual(reported.count, 4)
        rows[1].setFrameOrigin(CGPoint(x: 0, y: 80))
        XCTAssertEqual(reported, [60, 30, 60, 30, 20])
    }
}
#endif
