import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class FlingTextTests: XCTestCase {
    private let frame = 1.0 / 120
    private var clock = 0.0
    private var windows: [NSWindow] = []
    private var ignoredOcclusion = false

    override func setUp() {
        super.setUp()
        ignoredOcclusion = LoomView.framesIgnoreOcclusion
        LoomView.framesIgnoreOcclusion = true
        clock = CACurrentMediaTime()
    }

    override func tearDown() {
        LoomView.framesIgnoreOcclusion = ignoredOcclusion
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeList() throws -> (LoomView, Element) {
        let document = try LoomCompiler.compile(#"""
        ScrollView {
            List(spacing: 0) {
                for i in range(2000) key i {
                    if i % 25 == 0 { Text("Section \(i)").font(size: 12).padding(6).fillWidth().background(.surface).sticky() }
                    else {
                        HStack(spacing: 8) {
                            VStack(spacing: 3, alignment: .leading) { Text("Title \(i)").font(size: 14, weight: "semibold"); Text("Details of the row \(i)").font(size: 13) }.grow()
                            Progress(0.5).frame(width: 40)
                        }.padding(9).fillWidth()
                    }
                }
            }
        }
        """#)
        let bounds = NSRect(x: 0, y: 0, width: 320, height: 600)
        let view = LoomView(document: document, frame: bounds)
        let window = NSWindow(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        view.layerScrollMotion.glide.now = { [unowned self] in self.clock }
        return (view, try XCTUnwrap(view.firstScroll()))
    }

    private func wheel(_ view: LoomView, _ dy: Int32, phase: Int64) throws {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0))
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        event.timestamp = CGEventTimestamp(clock * 1e9)
        view.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: event)), at: CGPoint(x: 100, y: 100))
        advance(view)
    }

    private func advance(_ view: LoomView) {
        clock += frame
        view.layerScrollMotion.tick(frame)
        CATransaction.flush()
        RunLoop.main.run(until: Date().addingTimeInterval(frame))
    }

    private func texts(_ view: LoomView, _ scroll: Element, from top: CGFloat, to bottom: CGFloat) -> (drawn: Int, blank: [String]) {
        var drawn = 0
        var blank: [String] = []
        view.runtime.root.forEachDescendant { e in
            guard e.kind == .text, let layer = e.renderObject as? TextLayer else { return }
            var y = e.frame.minY
            var parent = e.layoutParent
            while let p = parent, p !== scroll {
                y += p.frame.minY
                parent = p.layoutParent
            }
            guard y < bottom, y + e.frame.height > top else { return }
            let live = layer.sublayers?.lazy.compactMap { $0 as? LiveTextLayer }.first
            if layer.contents == nil, live?.contents == nil {
                blank.append(layer.box?.string as String? ?? "")
            } else {
                drawn += 1
            }
        }
        return (drawn, blank)
    }

    private func fling(_ view: LoomView, _ scroll: Element, each: (Int) -> Void) throws {
        try wheel(view, 0, phase: 128)
        try wheel(view, -120, phase: 1)
        for _ in 0..<6 { try wheel(view, -120, phase: 2) }
        try wheel(view, 0, phase: 4)
        for step in 0..<60 {
            advance(view)
            each(step)
        }
    }

    func testTextIsDrawnBeforeAFlingBringsItIntoView() throws {
        let (view, scroll) = try makeList()
        let start = scroll.scrollOffset.y
        try fling(view, scroll) { step in
            let found = self.texts(view, scroll, from: scroll.scrollOffset.y, to: scroll.scrollOffset.y + scroll.frame.height)
            XCTAssertGreaterThan(found.drawn, 10, "frame \(step)")
            XCTAssertEqual(found.blank, [], "frame \(step)")
        }
        XCTAssertGreaterThan(scroll.scrollOffset.y - start, 2000)
        XCTAssertEqual(texts(view, scroll, from: scroll.scrollOffset.y - 400, to: scroll.scrollOffset.y + 1000).blank, [])
    }

    func testAFrameWaitsOnlyForTheTextOfTheNearHalfOfAGlide() throws {
        let (view, scroll) = try makeList()
        view.scroll(scroll, toOffset: 3000, animated: false)
        for _ in 0..<30 { advance(view) }
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        let reach: CGFloat = 4000
        let bottom = scroll.scrollOffset.y + scroll.frame.height
        layer.glideReach = reach
        view.applyScroll(scroll)
        layer.glideReach = 0

        let near = texts(view, scroll, from: scroll.scrollOffset.y, to: bottom + reach / 2)
        XCTAssertGreaterThan(near.drawn, 80)
        XCTAssertEqual(near.blank, [])
        XCTAssertGreaterThan(texts(view, scroll, from: bottom + reach / 2 + 100, to: bottom + reach).blank.count, 40)

        advance(view)
        for _ in 0..<10 where !texts(view, scroll, from: 0, to: .infinity).blank.isEmpty { advance(view) }
        let far = texts(view, scroll, from: bottom + reach / 2, to: bottom + reach)
        XCTAssertEqual(far.blank, [])
    }

    func testWaitingForPicturesStartsTheOnesHeldUntilTheFrameEnds() {
        let queue = DispatchQueue(label: "test", attributes: .concurrent)
        let work = LoomAfterFrameWork(queue: queue)
        var drawn = 0
        work.add { drawn += 1 }
        queue.sync(flags: .barrier) {}
        XCTAssertEqual(drawn, 0)

        work.start()
        queue.sync(flags: .barrier) {}
        XCTAssertEqual(drawn, 1)

        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        queue.sync(flags: .barrier) {}
        XCTAssertEqual(drawn, 1)
    }
}
