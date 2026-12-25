import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ScrollPathTests: XCTestCase {
    private var window: NSWindow?

    override func tearDown() {
        window?.close()
        window = nil
        super.tearDown()
    }

    private func page(_ path: String) throws -> (view: LoomView, scroll: Element, title: CALayer) {
        let frame = NSRect(x: 0, y: 0, width: 200, height: 300)
        let view = LoomView(document: try LoomCompiler.compile("""
        state y = 0
        ZStack(alignment: .topLeading) {
            ScrollView(offset: $y) {
                List(spacing: 0) { for row in range(200) key row { Rect().frame(height: 50).fillWidth() }.rowHeight(50) }
            }.fillWidth().fillHeight()
            Rect().frame(width: 40, height: 20).anchor(.topLeading).scale(1 - clamp(y / 1000, 0, 1) * 0.5)
                .offset(x: 10, y: max(8, 1008 - y))\(path).id("title")
        }.fillWidth().fillHeight()
        """), frame: frame, trust: .app)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        self.window = window
        view.updateNow()
        let title = try XCTUnwrap(view.element(withId: "title")?.renderObject as? CALayer)
        return (view, try XCTUnwrap(view.firstScroll()), title)
    }

    private let path = ".scrollPath(offset: y, at: [-1000, 0, 1000], y: [2008, 1008, 8], scale: [1, 1, 0.5])"

    private func event(_ dy: CGFloat, phase: Int64, at time: Double) throws -> NSEvent {
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(dy.rounded()), wheel2: 0, wheel3: 0))
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        cg.timestamp = CGEventTimestamp(time * 1e9)
        return try XCTUnwrap(NSEvent(cgEvent: cg))
    }

    private func fling(_ view: LoomView, step: CGFloat) throws {
        let frame = 1.0 / 120
        var clock = CACurrentMediaTime()
        view.layerScrollMotion.glide.now = { clock }
        func send(_ dy: CGFloat, _ phase: Int64) throws {
            view.scrollWheel(with: try event(dy, phase: phase, at: clock), at: CGPoint(x: 100, y: 100))
            view.layerScrollMotion.tick(frame)
            clock += frame
        }
        try send(0, 128)
        try send(step, 1)
        for _ in 0 ..< 9 { try send(step, 2) }
        try send(0, 4)
        for _ in 0 ..< 3 {
            clock += frame
            view.layerScrollMotion.tick(frame)
        }
    }

    func testAViewPlacedFromTheOffsetFliesOnTheTrackOfTheRows() throws {
        let (view, scroll, title) = try page(path)
        view.scroll(scroll, by: 300)
        view.updateNow()
        try fling(view, step: -24)
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        let glide = try XCTUnwrap(view.glidePath(of: scroll))
        XCTAssertNotNil(layer.glideTrack)
        let moves = try XCTUnwrap(title.animation(forKey: "loom.scrollPath.position") as? CAKeyframeAnimation)
        let scales = try XCTUnwrap(title.animation(forKey: "loom.scrollPath.transform") as? CAKeyframeAnimation)
        let rows = try XCTUnwrap(layer.content.animation(forKey: LoomLayerScrolling.glideKey) as? CAKeyframeAnimation)
        XCTAssertEqual(moves.calculationMode, rows.calculationMode)
        XCTAssertEqual(moves.keyTimes, rows.keyTimes)
        XCTAssertEqual(moves.duration, rows.duration)
        let times = try XCTUnwrap(moves.keyTimes).map { moves.beginTime + $0.doubleValue * moves.duration }
        let points = try XCTUnwrap(moves.values as? [NSValue]).map(\.pointValue)
        let transforms = try XCTUnwrap(scales.values as? [NSValue]).map(\.caTransform3DValue)
        var compared = 0
        for (time, offset) in zip(glide.times, glide.offsets) {
            guard let index = times.firstIndex(where: { abs($0 - title.convertTime(time, from: glide.content)) < 0.00001 }) else { continue }
            let shown = scroll.scrollOffset.y + offset
            XCTAssertEqual(title.frame.minY + points[index].y, max(8, 1008 - shown), accuracy: 0.6)
            XCTAssertEqual(transforms[index].m11, 1 - min(max(shown / 1000, 0), 1) * 0.5, accuracy: 0.001)
            compared += 1
        }
        XCTAssertGreaterThan(compared, 10)
        XCTAssertGreaterThan(Set(points.map(\.y)).count, 10)
        view.layerScrollMotion.stopGlide(touching: true)
        view.updateNow()
        XCTAssertNil(title.animation(forKey: "loom.scrollPath.position"))
        XCTAssertNil(title.animation(forKey: "loom.scrollPath.transform"))
    }

    func testAPathThatDoesNotFitItsStopsMovesNothing() throws {
        XCTAssertNil(LoomScrollPath(.record(["offset": .int(0), "at": .list([.int(0), .int(0)])])))
        XCTAssertNil(LoomScrollPath(.record(["offset": .int(0), "at": .list([.int(0), .int(9)]), "y": .list([.int(1)])])))
        let path = try XCTUnwrap(LoomScrollPath(.record(["offset": .int(5), "at": .list([.int(0), .int(10)]), "y": .list([.int(20), .int(10)])])))
        XCTAssertEqual([-5, 0, 4, 10, 50].map { path.pose(at: $0).y }, [20, 20, 16, 10, 10])
        XCTAssertNil(path.track(times: [0, 1], offsets: [0, 0], origin: 5, stepped: false))
        XCTAssertThrowsError(try LoomCompiler.compile("Text(\"a\").scrollPath(at: [0])"))
    }
}
