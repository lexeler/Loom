import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class AnimatedScrollUpdateTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
        super.tearDown()
    }

    private let sections = """
    import scroll
    state tick = 0
    state offset = 0
    state section = 0
    state seen = []
    state told = 0
    VStack(spacing: 0) {
        Text("tick \\(tick) section \\(section) told \\(told)").frame(height: 20).id("label")
        ScrollView(.horizontal) {
            HStack(spacing: 0) { for i in range(16) key i { Text("\\(i)").frame(width: 80, height: 30).id("tab_\\(i)") } }
        }.fillWidth().frame(height: 30).id("tabs")
        ScrollView(offset: $offset) {
            List(spacing: 0) {
                for i in range(400) key i { Text("Row \\(i)").frame(height: 40).fillWidth().id("row_\\(i)") }
            }.fillWidth()
        }.fillWidth().grow(1).onChange(of: floor(offset / 1000)) {
            section = newValue
            seen.append(newValue)
            emit("section", newValue)
            scroll.to("tab_\\(newValue)", "center", false)
        }.id("feed")
    }.fillWidth().fillHeight()
    """

    func testAHandlerThatFollowsTheOffsetDoesNotUpdateTheViewUntilTheScrollEnds() throws {
        let view = try host(sections)
        let scroll = try XCTUnwrap(view.element(id: "feed"))
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        layer.content.speed = 0
        for (jump, target) in [8000, 900, 5200].enumerated() {
            layer.content.timeOffset = Double(jump * 10)
            view.scroll(scroll, toOffset: CGFloat(target), animated: true, duration: 1)
            layer.content.timeOffset += 0.1
            let count = updates(of: view, during: layer) {
                view.runtime.set("tick", .int(jump + 1))
                turnMainQueue()
            }
            XCTAssertLessThan(count, 10, "one change during the scroll to \(target)")
            XCTAssertNotNil(layer.activeNavigation)
            XCTAssertEqual(scroll.scrollOffset.y, CGFloat(target), accuracy: 0.5)
            XCTAssertEqual(text(view, "label"), "tick \(jump + 1) section \(target / 1000) told \(target / 1000)")
        }
        XCTAssertEqual(view.runtime.value(of: "seen"), .list([.int(8), .int(0), .int(5)]))
    }

    func testChangesDuringAnimatedScrollsEndLikeInstantScrolls() throws {
        let animated = try host(sections), instant = try host(sections)
        let flying = try XCTUnwrap(animated.element(id: "feed")), still = try XCTUnwrap(instant.element(id: "feed"))
        let layer = try XCTUnwrap(flying.renderObject as? ScrollLayer)
        layer.content.speed = 0
        var rng = FuzzRNG(seed: 7)
        for jump in 0..<20 {
            let start = Double(jump * 10), target = CGFloat(rng.int(0...15_600))
            let moments = (0..<rng.int(1...3)).map { _ in rng.unit() }.sorted()
            layer.content.timeOffset = start
            animated.scroll(flying, toOffset: target, animated: true, duration: 1)
            for (change, moment) in moments.enumerated() {
                layer.content.timeOffset = start + moment
                let count = updates(of: animated, during: layer) {
                    animated.runtime.set("tick", .int(jump * 10 + change))
                    turnMainQueue()
                }
                XCTAssertLessThan(count, 10, "jump \(jump), change \(change)")
            }
            layer.content.timeOffset = start + 2
            XCTAssertNil(layer.activeNavigation)
            instant.scroll(still, toOffset: target, animated: false)
            instant.runtime.set("tick", .int(jump * 10 + moments.count - 1))
            turnMainQueue()
            XCTAssertEqual(state(animated), state(instant), "jump \(jump)")
            XCTAssertEqual(shown(animated), shown(instant), "jump \(jump)")
        }
        let moved = try XCTUnwrap(picture(animated)), jumped = try XCTUnwrap(picture(instant))
        XCTAssertEqual(moved.count, jumped.count)
        XCTAssertLessThanOrEqual(zip(moved, jumped).lazy.map { abs(Int($0) - Int($1)) }.max() ?? 0, 16, "only the edges of letters may differ")
    }

    func testTheDocumentKnowsWhereTheListIsAfterJumpsToRowsOfOtherHeights() throws {
        let view = try host("""
        state offset = 0
        state section = 0
        VStack(spacing: 0) {
            Text("section \\(section)").frame(height: 20).id("label")
            ScrollView(offset: $offset) {
                List(spacing: 0) {
                    for i in range(400) key i { Text("Row \\(i)").frame(height: 24 + (i % 4) * 8).fillWidth().id("row_\\(i)") }
                }.fillWidth()
            }.fillWidth().grow(1).onChange(of: floor(offset / 100)) { section = newValue }.id("feed")
        }.fillWidth().fillHeight()
        """)
        let scroll = try XCTUnwrap(view.element(id: "feed"))
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        layer.content.speed = 0
        var corrected = 0
        for (jump, target) in [1736, 4122, 9584, 6200].enumerated() {
            layer.content.timeOffset = Double(jump * 10)
            let count = updates(of: view, during: layer) {
                view.scroll(scroll, toOffset: CGFloat(target), animated: jump % 2 == 0, duration: 1)
                turnMainQueue()
            }
            XCTAssertLessThan(count, 10, "jump to \(target)")
            if scroll.scrollOffset.y != CGFloat(target) { corrected += 1 }
            XCTAssertEqual(view.runtime.value(of: "offset")?.asDouble ?? 0, Double(scroll.scrollOffset.y), accuracy: 0.01, "jump to \(target)")
            XCTAssertEqual(text(view, "label"), "section \(Int(scroll.scrollOffset.y / 100))")
        }
        XCTAssertGreaterThan(corrected, 0, "the rows have other heights than the list expected")
    }

    private func host(_ source: String) throws -> LoomView {
        let document = try Document(data: LoomCompiler.compile(source, trust: .app).encoded())
        let view = LoomView(document: document, frame: NSRect(x: 0, y: 0, width: 300, height: 400), trust: .app)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.shapesOffMain = false
        view.onEmit = { [weak view] _, values in DispatchQueue.main.async { view?.runtime.set("told", values[0]) } }
        view.updateNow()
        return view
    }

    private func turnMainQueue() {
        for _ in 0..<6 {
            let turned = expectation(description: "main queue")
            DispatchQueue.main.async { turned.fulfill() }
            wait(for: [turned], timeout: 5)
        }
    }

    private func updates(of view: LoomView, during flight: ScrollLayer, _ changes: () -> Void) -> Int {
        var count = 0
        view.onUpdate = { _ in
            count += 1
            if count == 50 { flight.content.timeOffset += 2 }
        }
        defer { view.onUpdate = nil }
        changes()
        return count
    }

    private func text(_ view: LoomView, _ id: String) -> String? { view.element(id: id)?.style.text }

    private func state(_ view: LoomView) -> [String] {
        view.runtime.document.state.map { "\($0.name) = \(view.runtime.value(of: $0.name) ?? .null)" }
    }

    private func shown(_ view: LoomView) -> [String] {
        var out: [String] = []
        func visit(_ element: Element) {
            let frame = view.layoutFrame(of: element)
            if !element.isLazy, frame.intersects(view.bounds) { out.append("\(element.kind) \(element.style.id) \(frame) \(element.scrollOffset) \(element.style.text)") }
            element.children.forEach(visit)
        }
        visit(view.runtime.root)
        return out.sorted()
    }

    private func picture(_ view: LoomView) -> Data? {
        view.window.flatMap { LoomHeadless.image(of: $0) }?.dataProvider?.data as Data?
    }
}
