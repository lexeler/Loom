import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class DocumentEventsTests: VisibleWindowTestCase {
    private var clock = 1000.0

    private let source = """
    state phases = []
    state inputs = []
    on liveScroll(phase, y, id, t) { phases = phases + [[phase, y, id, t > 0]] }
    on windowInput(kind, dx, dy, phase, precise, over, momentum) { inputs = inputs + [[kind, dy, phase, precise, over]] }
    ScrollView {
        VStack(spacing: 0) {
            for i in range(60) { Text("Row \\(i)").frame(height: 40).fillWidth() }
        }
    }.id("feed")
    """

    private func make(_ source: String, trust: LoomTrust = .app) throws -> (LoomView, NSWindow) {
        let window = makeWindow(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        let view = try loomView(source, width: 300, height: 400)
        view.runtime.trust = trust
        window.contentView = view
        view.updateNow()
        view.layerScrollMotion.glide.now = { [unowned self] in self.clock }
        return (view, window)
    }

    private func gesture(_ dy: Int32, phase: Int64 = 2) throws -> NSEvent { try event(CGFloat(dy), phase: phase) }

    private func list(_ view: LoomView, _ name: String) -> [[Value]] {
        (view.runtime.value(of: name)?.asList ?? []).map { $0.asList ?? [] }
    }

    func testLiveScrollReportsTheUsersGestureWithItsOffset() throws {
        let (view, _) = try make(source)
        let p = CGPoint(x: 100, y: 100)
        view.scrollWheel(with: try gesture(0, phase: 1), at: p)
        view.scrollWheel(with: try gesture(-30), at: p)
        view.layerScrollMotion.flush()
        view.scrollWheel(with: try gesture(0, phase: 4), at: p)
        view.layerScrollMotion.flush()
        let phases = list(view, "phases")
        XCTAssertEqual(phases.first?.first?.asString, "began")
        XCTAssertEqual(phases.first?[2].asString, "feed")
        XCTAssertEqual(phases.first?.last, .bool(true))
        let changed = phases.filter { $0.first?.asString == "changed" }
        XCTAssertFalse(changed.isEmpty)
        XCTAssertEqual(changed.last?[1].asDouble ?? 0, 30, accuracy: 0.5)
    }

    func testAPullPastTheTopReportsNegativeOffsetsAndEndsAfterTheSpringBack() throws {
        let (view, _) = try make(source)
        let p = CGPoint(x: 100, y: 100)
        view.scrollWheel(with: try gesture(0, phase: 1), at: p)
        view.scrollWheel(with: try gesture(60), at: p)
        view.layerScrollMotion.flush()
        let pulled = list(view, "phases").filter { $0.first?.asString == "changed" }
        XCTAssertLessThan(pulled.last?[1].asDouble ?? 0, -2)
        view.scrollWheel(with: try gesture(0, phase: 4), at: p)
        view.layerScrollMotion.flush()
        for _ in 0..<240 {
            clock += 1.0 / 120
            view.layerScrollMotion.tick(1.0 / 120)
        }
        let phases = list(view, "phases")
        XCTAssertEqual(phases.last?.first?.asString, "ended")
        XCTAssertEqual(phases.last?[1].asDouble ?? -1, 0, accuracy: 0.5)
    }

    func testLiveScrollOffsetStartsAtZeroUnderATopContentInset() throws {
        let (view, _) = try make(source.replacingOccurrences(of: "}.id(", with: "}.contentInsets(top: 100).id("))
        let p = CGPoint(x: 100, y: 200)
        view.scrollWheel(with: try gesture(0, phase: 1), at: p)
        view.scrollWheel(with: try gesture(-30), at: p)
        view.layerScrollMotion.flush()
        let phases = list(view, "phases")
        XCTAssertEqual(phases.first?[1].asDouble ?? -1, 0, accuracy: 0.5)
        XCTAssertEqual(phases.last?.first?.asString, "changed")
        XCTAssertEqual(phases.last?[1].asDouble ?? 0, 30, accuracy: 0.5)
        view.scrollWheel(with: try gesture(0, phase: 4), at: p)
        view.layerScrollMotion.flush()
    }

    func testProgrammaticScrollsDoNotRunLiveScroll() throws {
        let (view, _) = try make(source)
        view.scroll(try XCTUnwrap(view.firstScroll()), toOffset: 120, animated: false)
        XCTAssertTrue(list(view, "phases").isEmpty)
    }

    func testWindowInputMonitorFollowsTheHandlerAndTheWindow() throws {
        let (view, window) = try make(source)
        XCTAssertNotNil(view.windowInputMonitor)
        window.contentView = nil
        XCTAssertNil(view.windowInputMonitor)
        let (plain, _) = try make("Text(\"x\")")
        XCTAssertNil(plain.windowInputMonitor)
        let (untrusted, _) = try make(source, trust: .user)
        XCTAssertNil(untrusted.windowInputMonitor)
        untrusted.trust = .app
        XCTAssertNotNil(untrusted.windowInputMonitor)
    }

    func testWindowInputReportsScrollsOverTheViewWithoutConsumingThem() throws {
        let (view, window) = try make(source)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 50, y: 50), modifierFlags: [], timestamp: 0,
                                                     windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        view.reportWindowInput(event, in: window)
        let inputs = list(view, "inputs")
        XCTAssertEqual(inputs.count, 1)
        XCTAssertEqual(inputs.first?.first?.asString, "press")
        XCTAssertEqual(inputs.first?.last, .bool(true))
    }

    func testCompilerRejectsExtraParameters() {
        XCTAssertThrowsError(try LoomCompiler.compile("on liveScroll(phase, y, id, t, extra) {}\nText(\"x\")"))
        XCTAssertThrowsError(try LoomCompiler.compile("on windowInput(a, b, c, d, e, f, g, h) {}\nText(\"x\")"))
        XCTAssertNoThrow(try LoomCompiler.compile("on liveScroll(phase) {}\nText(\"x\")"))
    }

    private func turnWheel(_ view: LoomView, _ lines: Int32, at p: CGPoint = CGPoint(x: 100, y: 100)) throws {
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0))
        view.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: cg)), at: p)
        view.layerScrollMotion.flush()
    }

    func testAMouseWheelRunsLiveScrollFromItsFirstStepUntilItRests() throws {
        let (view, _) = try make(source)
        var works: [DispatchWorkItem] = []
        view.layerScrollMotion.scheduleLiveEndWork = { _, work in works.append(work) }
        var observed: [Bool] = []
        view.addLiveScrollObserver { _, started in observed.append(started) }
        try turnWheel(view, 1)
        XCTAssertTrue(list(view, "phases").isEmpty, "a wheel turned at the top scrolls nothing")
        try turnWheel(view, -1)
        try turnWheel(view, -2)
        XCTAssertEqual(list(view, "phases").map { $0.first?.asString }, ["began", "changed", "changed"])
        XCTAssertEqual(list(view, "phases").map { $0[1].asDouble }, [0, 24, 72])
        works.filter { !$0.isCancelled }.forEach { $0.perform() }
        XCTAssertEqual(list(view, "phases").map { $0.first?.asString }, ["began", "changed", "changed", "ended"])
        XCTAssertTrue(observed.isEmpty, "hosts observe gestures only")
    }

    func testAWheelThatMovesToAnotherScrollViewEndsTheFirstLiveScroll() throws {
        let (view, _) = try make("""
        state phases = []
        on liveScroll(phase, y, id) { phases = phases + [[phase, id]] }
        HStack(spacing: 0) {
            for name in ["left", "right"] key name {
                ScrollView { Rect().frame(height: 2000).fillWidth() }.frame(width: 150).fillHeight().id(name)
            }
        }
        """)
        try turnWheel(view, -1, at: CGPoint(x: 50, y: 100))
        try turnWheel(view, -1, at: CGPoint(x: 200, y: 100))
        XCTAssertEqual(list(view, "phases").map { $0.compactMap(\.asString) }, [["began", "left"], ["changed", "left"], ["ended", "left"], ["began", "right"], ["changed", "right"]])
    }
}
