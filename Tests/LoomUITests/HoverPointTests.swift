import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI

final class HoverPointTests: LoomUITestCase {
    static let behaviors = [
        "1. An onHover block that reads x or y runs on every pointer move over the view, with x, y in the view",
        "2. Leaving the view runs it once with hovering false and the last point it saw",
        "3. An onHover block that reads neither keeps its plain bytecode and runs only on enter and leave",
        "4. A name the document defines keeps its meaning",
    ]

    private func makeView(_ source: String) throws -> LoomView {
        let frame = NSRect(x: 0, y: 0, width: 300, height: 400)
        let window = makeWindow(frame: frame)
        let view = LoomView(document: try Document(data: LoomCompiler.compile(source).encoded()), frame: frame)
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func move(_ view: LoomView, _ p: CGPoint) throws {
        let window = try XCTUnwrap(view.window)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: view.convert(p, to: nil), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: 0, pressure: 0))
        view.mouseMoved(with: event)
        view.updateNow()
    }

    private func slot(_ view: LoomView, _ name: String) -> Value { view.runtime.value(of: name) ?? .null }

    func testHoverReadsThePointerOnEveryMove() throws {
        let view = try makeView(Self.fixture("hover-point-move"))
        let pad = try XCTUnwrap(view.element(id: "pad"))
        XCTAssertTrue(pad.style.hoverPoint, Self.behaviors[0])
        let frame = view.absoluteFrame(pad)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: frame.minX + x, y: frame.minY + y) }
        try move(view, point(20, 30))
        XCTAssertEqual(slot(view, "at"), .list([.bool(true), .double(20), .double(30)]), Self.behaviors[0])
        try move(view, point(50, 60))
        XCTAssertEqual(slot(view, "at"), .list([.bool(true), .double(50), .double(60)]), Self.behaviors[0])
        XCTAssertEqual(slot(view, "moves").asInt, 2, Self.behaviors[0])
        try move(view, point(50, -40))
        XCTAssertEqual(slot(view, "at"), .list([.bool(false), .double(50), .double(-40)]), Self.behaviors[1])
        try move(view, point(60, -50))
        XCTAssertEqual(slot(view, "moves").asInt, 3, Self.behaviors[1])
    }

    func testPlainHoverRunsOnlyOnEnterAndLeave() throws {
        let view = try makeView(Self.fixture("hover-point-enter-leave"))
        let plain = try XCTUnwrap(view.element(id: "plain"))
        let named = try XCTUnwrap(view.element(id: "named"))
        XCTAssertFalse(plain.style.hoverPoint, Self.behaviors[2])
        XCTAssertFalse(named.style.hoverPoint, Self.behaviors[3])
        let frame = view.absoluteFrame(plain)
        try move(view, CGPoint(x: frame.minX + 10, y: frame.minY + 10))
        try move(view, CGPoint(x: frame.minX + 20, y: frame.minY + 20))
        try move(view, CGPoint(x: frame.minX + 30, y: frame.minY + 30))
        XCTAssertEqual(slot(view, "count").asInt, 1, Self.behaviors[2])
        let below = view.absoluteFrame(named)
        try move(view, CGPoint(x: below.minX + 30, y: below.minY + 30))
        XCTAssertEqual(slot(view, "count").asInt, 7, Self.behaviors[3])
    }

    func testPlainHoverKeepsItsBytecode() throws {
        let plain = try LoomCompiler.compile(Self.fixture("hover-point-bytecode-1"))
        let pointer = try LoomCompiler.compile(Self.fixture("hover-point-bytecode-2"))
        XCTAssertFalse(plain.nodes.contains { $0.prop(.hoverPoint) != nil }, Self.behaviors[2])
        XCTAssertTrue(pointer.nodes.contains { $0.prop(.hoverPoint) != nil }, Self.behaviors[0])
    }
}
