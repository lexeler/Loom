import LoomCompiler
import LoomCore
@_spi(LoomTools) @testable import LoomUI
import AppKit
import XCTest

final class DrawerMotionTests: XCTestCase {
    private final class Monitor: LoomEventMonitor {
        let kinds: Set<LoomEventKind>
        let consumes: (LoomInputEvent) -> Bool
        private(set) var isCancelled = false

        init(_ kinds: Set<LoomEventKind>, _ consumes: @escaping (LoomInputEvent) -> Bool) { (self.kinds, self.consumes) = (kinds, consumes) }
        func cancel() { isCancelled = true }
    }

    private final class Input: LoomInputHost {
        private let system = LoomAppKitInput()
        private(set) var monitors: [Monitor] = []
        var modifiers: LoomModifierFlags { [] }
        var isActive: Bool { true }
        var reducesMotion: Bool { true }
        var reducesTransparency: Bool { false }

        func onAccessibilityChange(_ action: @escaping () -> Void) -> LoomEventMonitor { system.onAccessibilityChange(action) }
        func hasModal(over window: LoomHostWindow) -> Bool { false }
        func capturePointer(in window: LoomHostWindow, lost: @escaping () -> Void) -> LoomEventMonitor { system.capturePointer(in: window, lost: lost) }
        func onDeactivation(_ action: @escaping () -> Void) -> LoomEventMonitor { system.onDeactivation(action) }
        func onKeyLoss(of window: LoomHostWindow, _ action: @escaping () -> Void) -> LoomEventMonitor { system.onKeyLoss(of: window, action) }
        func monitor(_ kinds: Set<LoomEventKind>, _ consumes: @escaping (LoomInputEvent) -> Bool) -> LoomEventMonitor {
            let monitor = Monitor(kinds, consumes)
            monitors.append(monitor)
            return monitor
        }
    }

    private var savedReduce: (() -> Bool)?

    override func setUp() {
        super.setUp()
        savedReduce = LoomDrawer.reducesMotion
    }

    override func tearDown() {
        if let savedReduce { LoomDrawer.reducesMotion = savedReduce }
        super.tearDown()
    }

    private func recorded(_ curve: String?, _ milliseconds: Double?, rightToLeft: Bool = false, reduces: Bool = false) throws -> [String] {
        LoomDrawer.reducesMotion = { reduces }
        let parent = LoomHostView(frame: CGRect(x: 0, y: 0, width: 800, height: 500))
        let page = LoomView(document: try LoomCompiler.compile("VStack { Text(\"Menu\") }"), frame: .zero, trust: .user, rendersInitially: false)
        let drawer = LoomDrawer(content: page, motion: .named(curve, milliseconds: milliseconds))
        drawer.rightToLeft = rightToLeft
        drawer.present(in: parent)
        XCTAssertNil(drawer.view.window)
        var lines = try describe(drawer)
        drawer.dismiss()
        lines += try describe(drawer)
        drawer.removeImmediately()
        return lines
    }

    private func describe(_ drawer: LoomDrawer) throws -> [String] {
        try [(drawer.content.layer, LoomDrawer.slideKey), (drawer.view.layer, LoomDrawer.scrimKey)].map { layer, key in
            guard let animation = try XCTUnwrap(layer).animation(forKey: key) else { return "none" }
            let basic = try XCTUnwrap(animation as? CABasicAnimation)
            XCTAssertTrue(type(of: basic) == CABasicAnimation.self)
            XCTAssertFalse(basic.isAdditive)
            XCTAssertTrue(basic.isRemovedOnCompletion)
            XCTAssertEqual(basic.speed, 1)
            XCTAssertEqual(basic.timeOffset, 0)
            XCTAssertEqual(basic.fillMode, .removed)
            var points: [String] = []
            for index in 1...2 {
                var point: [Float] = [0, 0]
                try XCTUnwrap(basic.timingFunction).getControlPoint(at: index, values: &point)
                points += point.map { String(format: "%.2f", $0) }
            }
            return "\(basic.keyPath ?? "") \(String(format: "%.3f", basic.duration)) \(points.joined(separator: ",")) \(number(basic.fromValue))>\(number(basic.toValue))"
        }
    }

    private func number(_ value: Any?) -> String {
        if let value = value as? NSNumber { return String(format: "%.2f", value.doubleValue) }
        guard let value, CFGetTypeID(value as AnyObject) == CGColor.typeID else { return "nil" }
        return String(format: "a%.2f", (value as! CGColor).alpha)
    }

    private func expected(from slide: CGFloat = -304, _ duration: String, _ curves: [String]) -> [String] {
        let away = String(format: "%.2f", slide)
        return ["transform.translation.x \(duration) \(curves[0]) \(away)>0.00", "backgroundColor \(duration) \(curves[1]) a0.00>a0.32",
                "transform.translation.x \(duration) \(curves[2]) 0.00>\(away)", "backgroundColor \(duration) \(curves[3]) a0.32>a0.00"]
    }

    func testEveryCurveSlidesAndDimsWithItsOwnTiming() throws {
        let linear = "0.00,0.00,1.00,1.00", easeIn = "0.42,0.00,1.00,1.00", easeOut = "0.00,0.00,0.58,1.00", both = "0.42,0.00,0.58,1.00", circ = "0.00,0.55,0.45,1.00"
        XCTAssertEqual(try recorded(nil, nil), expected("0.230", [easeOut, easeOut, easeIn, easeIn]))
        XCTAssertEqual(try recorded("easeOut", 200), expected("0.200", [easeOut, easeOut, easeOut, easeOut]))
        XCTAssertEqual(try recorded("easeInOut", 300), expected("0.300", [both, both, both, both]))
        XCTAssertEqual(try recorded("easeOutCirc", 200), expected("0.200", [circ, circ, circ, linear]))
    }

    func testTheDesktopCurveInBothDirections() throws {
        let enter = "0.16,0.72,0.24,1.00", exit = "0.40,0.00,0.80,0.40"
        XCTAssertEqual(try recorded("desktop", 250), expected("0.250", [enter, enter, exit, exit]))
        XCTAssertEqual(try recorded("desktop", 250, rightToLeft: true), expected(from: 304, "0.250", [enter, enter, exit, exit]))
    }

    func testReducedMotionAndNoDurationPlayNothing() throws {
        XCTAssertEqual(try recorded("desktop", 250, reduces: true), ["none", "none", "none", "none"])
        XCTAssertEqual(try recorded("desktop", 0), ["none", "none", "none", "none"])
    }

    func testKeysAreWatchedWhileTheDrawerIsOpen() throws {
        let saved = LoomView.input, input = Input()
        LoomView.input = input
        defer { LoomView.input = saved }
        LoomDrawer.reducesMotion = { true }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 500), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        window.contentView = root
        let page = LoomView(document: try LoomCompiler.compile("VStack { Text(\"Menu\") }"), frame: .zero, trust: .user, rendersInitially: false)
        let drawer = LoomDrawer(content: page)
        var dismissed = 0
        drawer.onDismiss = { dismissed += 1 }
        XCTAssertTrue(input.monitors.isEmpty)
        drawer.present(in: root)
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(input.monitors.map(\.kinds), [[.keyDown]])
        let monitor = try XCTUnwrap(input.monitors.first)
        func key(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = [], in number: Int? = nil) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: number ?? window.windowNumber, context: nil,
                                           characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        }
        XCTAssertTrue(monitor.consumes(try key(0, "a")))
        XCTAssertFalse(monitor.consumes(try key(40, "k", .command)))
        XCTAssertFalse(monitor.consumes(try key(0, "a", in: 0)))
        XCTAssertFalse(monitor.isCancelled)
        XCTAssertTrue(monitor.consumes(try key(53, "\u{1b}")))
        XCTAssertTrue(monitor.isCancelled)
        XCTAssertEqual(dismissed, 1)
        XCTAssertNil(drawer.view.superview)
        XCTAssertEqual(input.monitors.count, 1)
    }
}
