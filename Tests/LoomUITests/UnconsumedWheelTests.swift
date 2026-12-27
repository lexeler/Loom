import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class UnconsumedWheelTests: VisibleWindowTestCase {
    private final class RecordingHost: NSView {
        var wheels = 0
        override func scrollWheel(with event: NSEvent) { wheels += 1 }
    }

    private func make(_ source: String) throws -> (LoomView, RecordingHost) {
        let frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        let window = makeWindow(frame: frame)
        let host = RecordingHost(frame: frame)
        let view = LoomView(document: try LoomCompiler.compile(source), frame: frame)
        host.addSubview(view)
        window.contentView = host
        self.window = window
        view.updateNow()
        return (view, host)
    }

    private let inside = CGPoint(x: 100, y: 100)

    private let plain = "Text(\"still\").fillWidth().fillHeight()"
    private let scrolling = "ScrollView { VStack(spacing: 0) { for i in range(40) { Text(\"r\\(i)\").frame(height: 40) } } }.fillWidth().fillHeight().id(\"list\")"

    func testAWheelNothingScrollsReachesTheFallbackInsteadOfTheSuperview() throws {
        let (view, host) = try make(plain)
        var heard: [NSEvent] = []
        view.onUnconsumedScrollWheel = { heard.append($0); return true }
        let event = wheel(dy: -1, lines: true)
        view.scrollWheel(with: event, at: inside)
        XCTAssertEqual(heard.count, 1)
        XCTAssertTrue(heard.first === event)
        XCTAssertEqual(host.wheels, 0)
    }

    func testADecliningFallbackPassesTheWheelOnAndNoFallbackKeepsTheResponderChain() throws {
        let (view, host) = try make(plain)
        var heard = 0
        view.onUnconsumedScrollWheel = { _ in heard += 1; return false }
        view.scrollWheel(with: wheel(dy: -1, lines: true), at: inside)
        XCTAssertEqual(heard, 1)
        XCTAssertEqual(host.wheels, 1)
        view.onUnconsumedScrollWheel = nil
        view.scrollWheel(with: wheel(dy: -1, lines: true), at: inside)
        XCTAssertEqual(host.wheels, 2)
    }

    func testAWheelAScrollConsumesNeverReachesTheFallback() throws {
        let (view, host) = try make(scrolling)
        var heard = 0
        view.onUnconsumedScrollWheel = { _ in heard += 1; return true }
        view.scrollWheel(with: wheel(dy: -1, lines: true), at: inside)
        XCTAssertEqual(heard, 0)
        XCTAssertEqual(host.wheels, 0)
    }

    func testAHostWheelHandlerStillRunsFirst() throws {
        let (view, _) = try make(plain)
        var order: [String] = []
        view.onHostScrollWheel = { _ in order.append("host"); return false }
        view.onUnconsumedScrollWheel = { _ in order.append("fallback"); return true }
        view.scrollWheel(with: wheel(dy: -1, lines: true))
        XCTAssertEqual(order, ["host", "fallback"])
    }
}
