import AppKit
import CoreText
import XCTest
@testable import LoomCompiler
import LoomCore
@testable import LoomUI
@testable import LoomTools

final class EngineLeakTests: XCTestCase {
    func testHorizontalStripsAndTheirGestureLatchAreFreedWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakStrip: Element?
        try autoreleasepool {
            let window = makeWindow(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
            let view = LoomView(document: try LoomCompiler.compile(HorizontalScrollViewTests.source(count: 20, reveal: "t9")), context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
            window.contentView = view
            view.updateNow()
            view.scrollWheel(with: wheel(dy: -20, phase: 1), at: CGPoint(x: 150, y: 330))
            view.runtime.root.forEachDescendant { if $0.kind == .hscroll { weakStrip = $0 } }
            XCTAssertNotEqual(weakStrip?.scrollOffset.x ?? 0, 0)
            weakView = view
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakStrip == nil }
        XCTAssertNil(weakView, "LoomView with a horizontal strip leaked")
        XCTAssertNil(weakStrip, "the latched strip element leaked")
    }

    func testPagerMidSettleAndItsPagesAreFreedWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakPager: Element?
        weak var weakPage: Element?
        try autoreleasepool {
            let window = makeWindow(frame: NSRect(x: 0, y: 0, width: 400, height: 330))
            let view = LoomView(document: try LoomCompiler.compile(PagerTests.source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 400, height: 330))
            view.hostedViewsFollowScroll = true
            window.contentView = view
            view.updateNow()
            if let p0 = view.element(id: "p0") { view.scroll(p0, toOffset: 100, animated: false) }
            for (finger, phase, ms) in [(CGFloat(-60), Int64(1), UInt64(0)), (-60, 2, 16), (-60, 2, 32), (-60, 2, 48), (0, 4, 600)] {
                view.scrollWheel(with: fingerWheel(finger, phase: phase, at: 1_000_000_000_000 + ms * 1_000_000), at: CGPoint(x: 200, y: 180))
            }
            XCTAssertEqual(view.runtime.value(of: "page"), .int(1))
            weakView = view
            weakPager = view.element(id: "pager")
            weakPage = view.element(id: "p0")
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakPager == nil && weakPage == nil }
        XCTAssertNil(weakView, "LoomView with a settling pager leaked")
        XCTAssertNil(weakPager, "the pager element leaked")
        XCTAssertNil(weakPage, "the leaving page leaked")
    }

    func drain(until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !done() && Date() < deadline {
            autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        }
    }
}
