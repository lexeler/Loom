import Foundation
import LoomCompiler
import LoomCore
@testable import LoomUI
import XCTest

final class PluginCallOrderTests: XCTestCase {
    private final class Event: LoomInputEvent {
        var eventKind = LoomEventKind.keyDown
        weak var eventWindow: LoomHostWindow?
        var eventPhase: LoomEventPhase = []
        var eventMomentum: LoomEventPhase = []
        var eventModifiers: LoomModifierFlags = []
        var rawScrollDelta: (x: Double, y: Double, count: Int) = (0, 0, 0)
        let timestamp = 0.0
        var locationInWindow = CGPoint.zero
        let eventNumber = 0, clickCount = 0
        let deltaX: CGFloat = 0, deltaY: CGFloat = 0
        var scrollingDeltaX: CGFloat = 0, scrollingDeltaY: CGFloat = 0
        let hasPreciseScrollingDeltas = true, isDirectionInvertedFromDevice = true
        let magnification: CGFloat = 0, rotation: Float = 0
        let keyCode: UInt16 = 123
        let isARepeat = false
        let characters: String? = nil
        var charactersIgnoringModifiers: String? { nil }
    }

    private final class Recorder: LoomViewPlugin {
        let name: String
        let order: Int
        let takes: Set<String>
        let log: Log

        init(_ name: String, order: Int, takes: Set<String> = [], log: Log) { (self.name, self.order, self.takes, self.log) = (name, order, takes, log) }

        var renderOrder: Int { order }
        func didRender(_ view: LoomView) { log.add("\(name).render") }
        func mouseDown(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool { log.add("\(name).down", takes) }
        func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { log.add("\(name).drag", takes) }
        func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool { log.add("\(name).up", takes) }
        func scrollWheel(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool { log.add("\(name).wheel", takes) }
        func mouseMoved(_ view: LoomView, at point: CGPoint?) { log.add("\(name).moved \(point == nil ? "nil" : "point")") }
        func keyDown(_ view: LoomView, event: LoomInputEvent) -> Bool { log.add("\(name).keyDown", takes) }
        func keyUp(_ view: LoomView, event: LoomInputEvent) -> Bool { log.add("\(name).keyUp", takes) }
        func didScroll(_ view: LoomView, _ scroll: Element) { log.add("\(name).scrolled") }
        func windowChanged(_ view: LoomView) { log.add("\(name).window") }
        func detach(_ view: LoomView) { log.add("\(name).detach") }
    }

    private final class Log {
        var lines: [String] = []

        @discardableResult
        func add(_ line: String, _ takes: Set<String> = []) -> Bool {
            lines.append(line)
            return takes.contains(String(line.split(separator: ".").last ?? ""))
        }
    }

    private func view() throws -> LoomView {
        LoomView(document: try LoomCompiler.compile("Rect()"), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 50, height: 50), trust: .app)
    }

    func testPluginsAreCalledInTheOrderTheMacWritesDown() throws {
        let log = Log(), view = try view(), event = Event()
        let late = Recorder("late", order: 300, takes: ["wheel", "keyUp"], log: log), early = Recorder("early", order: 100, takes: ["down", "keyDown"], log: log), middle = Recorder("middle", order: 200, log: log)
        let plugins = LoomPluginCalls.ordered([late, middle, early])

        XCTAssertEqual(plugins.map { ($0 as? Recorder)?.name }, ["early", "middle", "late"])

        XCTAssertTrue(LoomPluginCalls.takes(plugins) { $0.mouseDown(view, at: .zero, event: event) })
        XCTAssertTrue(LoomPluginCalls.takes(plugins) { $0.keyDown(view, event: event) })
        XCTAssertFalse(LoomPluginCalls.takes(plugins) { $0.mouseDragged(view, at: .zero) })
        XCTAssertFalse(LoomPluginCalls.takes(plugins) { $0.mouseUp(view, at: .zero) })
        XCTAssertTrue(LoomPluginCalls.takes(plugins) { $0.scrollWheel(view, at: .zero, event: event) })
        XCTAssertTrue(LoomPluginCalls.takes(plugins) { $0.keyUp(view, event: event) })
        LoomPluginCalls.tells(plugins) { $0.mouseMoved(view, at: .zero) }
        LoomPluginCalls.tells(plugins) { $0.mouseMoved(view, at: nil) }
        LoomPluginCalls.tells(plugins) { $0.windowChanged(view) }
        LoomPluginCalls.tells(plugins) { $0.detach(view) }

        XCTAssertEqual(log.lines, [
            "early.down",
            "early.keyDown",
            "early.drag", "middle.drag", "late.drag",
            "early.up", "middle.up", "late.up",
            "early.wheel", "middle.wheel", "late.wheel",
            "early.keyUp", "middle.keyUp", "late.keyUp",
            "early.moved point", "middle.moved point", "late.moved point",
            "early.moved nil", "middle.moved nil", "late.moved nil",
            "early.window", "middle.window", "late.window",
            "early.detach", "middle.detach", "late.detach",
        ])
    }

    func testPluginsWithTheSameRenderOrderKeepTheOrderTheyWereMadeIn() throws {
        let log = Log()
        let plugins = LoomPluginCalls.ordered([Recorder("a", order: 100, log: log), Recorder("b", order: 100, log: log), Recorder("c", order: 5, log: log)])
        XCTAssertEqual(plugins.map { ($0 as? Recorder)?.name }, ["c", "a", "b"])
    }
}
