#if (os(Linux) || os(Windows)) && LOOM_PLATFORM_SERVICES
@testable import LoomDesktop
import CLoomHost
import HostInput
import LoomCompiler
import LoomNavigation
import PlatformServices
import XCTest

final class InputEventsTests: XCTestCase {
    private final class MacLikeWindow: PlatformWindow {
        var frame: CGRect
        var isKeyWindow = true
        var canBecomeKey = true
        var windowNumber = 7
        var backingScaleFactor: CGFloat = 1
        var visibleScreenFrame: CGRect? { nil }
        var contentHost: PlatformHost? { nil }
        var pointerLocation = CGPoint.zero
        var isExposed = true

        init(frame: CGRect) { self.frame = frame }

        func hasFocus(in host: PlatformHost) -> Bool { false }
        func orderFrontRegardless() {}
        func setCaptureExclusion(_ rect: CGRect?) -> Bool { false }
        func convertToScreen(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: frame.minX, dy: frame.minY) }
        func convertFromScreen(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: -frame.minX, dy: -frame.minY) }
        func host(at point: CGPoint) -> PlatformHost? { nil }
    }

    private final class StageWindow: LoomViewWindow, PlatformWindow {
        var canBecomeKey: Bool { true }
        var visibleScreenFrame: CGRect? { nil }
        var contentHost: PlatformHost? { nil }
        var pointerLocation: CGPoint { .zero }
        var isExposed: Bool { true }

        func hasFocus(in host: PlatformHost) -> Bool { false }
        func orderFrontRegardless() {}
        func setCaptureExclusion(_ rect: CGRect?) -> Bool { false }
        func convertToScreen(_ rect: CGRect) -> CGRect { rect }
        func convertFromScreen(_ rect: CGRect) -> CGRect { rect }
        func host(at point: CGPoint) -> PlatformHost? { nil }
    }

    private struct Seen: Equatable {
        var kind: PlatformEventKind?
        var buttons: Int
        var clicks: Int?
        var location: CGPoint?
        var modifiers: UInt?
    }

    private let size = CGSize(width: 200, height: 100)
    private var previous: PlatformServicing!
    private var events: HostInputEvents!
    private var watched: [PlatformObservation] = []
    private var taps: [Seen] = []
    private var keys: [String] = []

    override func setUp() {
        previous = Platform.current
        events = HostInputEvents(screenTop: { 1000 })
        Platform.install(Platform.headless(input: HostInput(base: previous.input, idle: { 0 }, events: events)))
    }

    override func tearDown() {
        watched = []
        Desktop.windows = [0: Desktop.main]
        (Desktop.window, Desktop.main.place, Desktop.main.stage) = (Desktop.main, nil, nil)
        (Desktop.layers, Desktop.screen, Desktop.back) = ([], nil, nil)
        Platform.install(previous)
    }

    private func now() -> Seen {
        let input = Platform.current.input, current = input.currentEvent
        return Seen(kind: current?.kind, buttons: input.pressedMouseButtons, clicks: current?.clickCount, location: current?.locationInWindow, modifiers: current?.modifiers.rawValue)
    }

    private func open(_ source: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.clock.uptime = { 0 }
        screen.emitted = { [unowned self] name, args in
            if name == "key" { keys.append(args.map(\.text).joined()) } else { taps.append(now()) }
            return true
        }
        Desktop.screen = screen
        frame(Float(size.width), Float(size.height), 1, 0)
        return screen
    }

    private static let tap = "Rect().fill(\"#336699\").frame(width: 200, height: 100).onTap { emit(\"tap\") }"
    private static let press = "Rect().fill(\"#336699\").frame(width: 200, height: 100).onTap { emit(\"tap\") }.tapOnPress()"
    private static let listening = "on key(name) { emit(\"key\", name) }\nRect().fill(\"#336699\").frame(width: 200, height: 100)"

    private func collect(_ kinds: Set<PlatformEventKind>, swallowing swallowed: @escaping (PlatformInputEvent) -> Bool = { _ in false }, into log: @escaping (PlatformInputEvent) -> Void) {
        watched.append(Platform.current.input.monitorLocal(kinds) { event in
            log(event)
            return swallowed(event) ? nil : event
        }!)
    }

    func testAClickIsTheCurrentEventWhileTheScreenHandlesIt() throws {
        let screen = try open(Self.tap)
        XCTAssertNil(Platform.current.input.currentEvent)
        mouse(1, 30, 40, 0, 1, 0)
        mouse(2, 30, 40, 0, 1, 0)
        XCTAssertEqual(taps, [Seen(kind: .mouseUp, buttons: 0, clicks: 1, location: CGPoint(x: 30, y: 60), modifiers: 0)])
        XCTAssertNil(Platform.current.input.currentEvent)
        withExtendedLifetime(screen) {}
    }

    func testAPressKnowsItsButtonItsClicksAndItsModifiers() throws {
        let screen = try open(Self.press)
        mouse(1, 30, 40, 0, 2, 1 | 8)
        XCTAssertEqual(taps, [Seen(kind: .mouseDown, buttons: 1, clicks: 2, location: CGPoint(x: 30, y: 60), modifiers: PlatformModifierFlags([.shift, .command]).rawValue)])
        mouse(2, 30, 40, 0, 2, 0)
        XCTAssertEqual(Platform.current.input.pressedMouseButtons, 0)
        withExtendedLifetime(screen) {}
    }

    func testAMonitorThatSwallowsAPressKeepsItFromTheScreen() throws {
        let screen = try open(Self.press)
        var heard: [PlatformEventKind] = []
        collect([.mouseDown], swallowing: { _ in true }) { heard.append($0.kind) }
        mouse(1, 30, 40, 0, 1, 0)
        XCTAssertEqual(taps, [])
        XCTAssertEqual(heard, [.mouseDown])
        XCTAssertEqual(Platform.current.input.pressedMouseButtons, 1)
        watched = []
        mouse(1, 30, 40, 0, 1, 0)
        XCTAssertEqual(taps.count, 1)
        withExtendedLifetime(screen) {}
    }

    func testTheMouseIsOnTheScreenWhereTheWindowIs() throws {
        _ = try open(Self.tap)
        Desktop.main.place = WindowPlace(frame: CGRect(x: 100, y: 50, width: 200, height: 100))
        mouse(0, 30, 40, 0, 0, 0)
        XCTAssertEqual(Platform.current.input.mouseLocation, CGPoint(x: 130, y: 910))
        let second = HostWindow(id: 1)
        second.size = CGSize(width: 300, height: 150)
        second.place = WindowPlace(frame: CGRect(x: 700, y: 80, width: 300, height: 150))
        Desktop.windows[1] = second
        Desktop.window = second
        mouse(0, 30, 40, 0, 0, 0)
        XCTAssertEqual(Platform.current.input.mouseLocation, CGPoint(x: 730, y: 880))
        Desktop.window = Desktop.main
    }

    func testTheEventKnowsTheWindowOfTheStage() throws {
        let window = StageWindow(size: size)
        Desktop.main.stage = try DesktopStage(window, title: "Stage")
        var seen: [PlatformWindow?] = []
        collect([.mouseMoved, .scroll]) { seen.append($0.hostWindow) }
        mouse(0, 5, 5, 0, 0, 0)
        scroll(5, 5, 0, -3, false)
        XCTAssertEqual(seen.count, 2)
        XCTAssertTrue(seen.allSatisfy { $0 === window })
    }

    func testAScrollIsAnEventWithItsDeltas() throws {
        _ = try open(Self.tap)
        var deltas: [CGFloat] = []
        var precise: [Bool] = []
        collect([.scroll]) {
            deltas.append($0.scrollingDeltaY)
            precise.append($0.hasPreciseScrollingDeltas)
        }
        scroll(10, 20, 0, -4, true)
        scroll(10, 20, 0, 2, false)
        XCTAssertEqual(deltas, [-4, 2])
        XCTAssertEqual(precise, [true, false])
    }

    func testKeysReachMonitorsFromTheHostWithTheCodesAndCharactersOfTheMac() throws {
        let screen = try open(Self.listening)
        var log: [String] = []
        collect([.keyDown, .keyUp]) { event in
            log.append("\(event.kind == .keyDown ? "down" : "up") \(event.keyPress.map(String.init) ?? "-") \(event.characters.map { $0.unicodeScalars.map(\.value).description } ?? "-") \(event.modifiers.rawValue)")
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        let steps = ["--key", "left", "--key", "shift-right", "--type", "a", "--key", "enter"]
        XCTAssertTrue(try Desktop.run(screen, Options(["keys.loom", "--shot", file.path] + steps)))
        let shift = PlatformModifierFlags.shift.rawValue
        XCTAssertEqual(log, ["down 123 [63234] 0", "up 123 [63234] 0", "down 124 [63235] \(shift)", "up 124 [63235] \(shift)", "down 0 [97] 0", "up 0 [97] 0", "down 36 [13] 0", "up 36 [13] 0"])
    }

    func testAMonitorThatSwallowsAKeyKeepsItFromTheScreen() throws {
        let screen = try open(Self.listening)
        var heard = 0
        collect([.keyDown], swallowing: { $0.keyPress == 124 }) { _ in heard += 1 }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["keys.loom", "--shot", file.path, "--key", "left", "--key", "right", "--key", "left"])))
        XCTAssertEqual(heard, 3)
        XCTAssertEqual(keys, ["left", "left"])
    }

    func testTheKeyIsTheCurrentEventWhileTheScreenHandlesIt() throws {
        let screen = try open(Self.listening)
        var during: [String] = []
        screen.emitted = { name, _ in
            during.append(Platform.current.input.currentEvent.map { "\($0.kind) \($0.keyPress ?? 0)" } ?? "none")
            return true
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["keys.loom", "--shot", file.path, "--key", "left"])))
        XCTAssertEqual(during, ["keyDown 123"])
        XCTAssertNil(Platform.current.input.currentEvent)
    }

    func testThePointerOfTheHostMakesTheEventsOfTheMac() throws {
        let screen = try open(Self.tap)
        var log: [String] = []
        collect([.mouseMoved, .mouseEntered, .mouseDown, .mouseUp, .mouseDragged, .rightMouseDown, .rightMouseUp]) { event in
            log.append("\(event.kind) \(Int(event.locationInWindow.x)),\(Int(event.locationInWindow.y))")
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        let steps = ["--click", "30,40", "--menu", "60,70", "--mouse-down", "5,5", "--mouse-drag", "6,6", "--mouse-up", "6,6"]
        XCTAssertTrue(try Desktop.run(screen, Options(["pointer.loom", "--shot", file.path] + steps)))
        XCTAssertEqual(log, [
            "mouseEntered 30,60", "mouseMoved 30,60", "mouseDown 30,60", "mouseUp 30,60", "mouseMoved 60,30", "rightMouseDown 60,30", "rightMouseUp 60,30",
            "mouseMoved 5,95", "mouseDown 5,95", "mouseDragged 6,94", "mouseUp 6,94",
        ])
        XCTAssertEqual(taps.map(\.kind), [.mouseUp, .mouseUp])
    }

    func testAPopoverClosesWhenTheButtonIsUpLikeInLoomPopovers() throws {
        _ = try open(Self.tap)
        var closed = 0
        func closeUnlessHeld() {
            if Platform.current.input.pressedMouseButtons & 1 == 0 { closed += 1 }
        }
        mouse(1, 30, 40, 0, 1, 0)
        closeUnlessHeld()
        XCTAssertEqual(closed, 0)
        mouse(2, 30, 40, 0, 1, 0)
        closeUnlessHeld()
        XCTAssertEqual(closed, 1)
    }

    func testADragTrackerReadsTheButtonAndThePointerInItsWindowLikeNewsReadingChannel() throws {
        _ = try open(Self.tap)
        Desktop.main.place = WindowPlace(frame: CGRect(x: 100, y: 50, width: 200, height: 100))
        let window = MacLikeWindow(frame: CGRect(x: 100, y: 850, width: 200, height: 100))
        let area = CGRect(x: 20, y: 20, width: 40, height: 40)
        func isDragging() -> Bool {
            guard Platform.current.input.pressedMouseButtons & 1 != 0 else { return false }
            let local = window.convertFromScreen(CGRect(origin: Platform.current.input.mouseLocation, size: .zero)).origin
            return area.contains(local)
        }
        mouse(1, 30, 70, 0, 1, 0)
        XCTAssertTrue(isDragging())
        mouse(0, 150, 70, 1, 0, 0)
        XCTAssertFalse(isDragging())
        mouse(0, 40, 70, 1, 0, 0)
        XCTAssertTrue(isDragging())
        mouse(2, 40, 70, 0, 1, 0)
        XCTAssertFalse(isDragging())
        XCTAssertEqual(window.convertFromScreen(CGRect(origin: Platform.current.input.mouseLocation, size: .zero)).origin, CGPoint(x: 40, y: 30))
    }

    func testAssistantMonitorsOfTheAppSeeAndSwallowEventsLikeAIFloatingAssistant() throws {
        _ = try open(Self.press)
        var log: [String] = []
        let input = Platform.current.input
        let move = input.monitorLocal([.mouseMoved]) { event in log.append("move"); return event }
        let hold = input.monitorLocal([.mouseDown, .mouseDragged, .mouseUp, .keyDown]) { event in
            log.append("\(event.kind)")
            return event.kind == .mouseDragged ? nil : event
        }
        let outside = input.monitorGlobal([.mouseDown]) { _ in log.append("global") }
        XCTAssertNil(outside)
        mouse(0, 30, 40, 0, 0, 0)
        mouse(1, 30, 40, 0, 1, 0)
        mouse(0, 31, 41, 1, 0, 0)
        mouse(2, 31, 41, 0, 1, 0)
        XCTAssertEqual(log, ["move", "mouseDown", "mouseDragged", "mouseUp"])
        XCTAssertEqual(taps.count, 1)
        hold?.cancel()
        move?.cancel()
        mouse(0, 40, 40, 0, 0, 0)
        XCTAssertEqual(log.count, 4)
    }

    func testLosingTheFocusWhileAButtonIsHeldReleasesIt() throws {
        _ = try open(Self.tap)
        mouse(1, 30, 40, 0, 1, 0)
        XCTAssertEqual(Platform.current.input.pressedMouseButtons, 1)
        Desktop.focusLost()
        XCTAssertEqual(Platform.current.input.pressedMouseButtons, 0)
    }

    func testClosingTheWindowWhileAButtonIsHeldReleasesIt() throws {
        let second = HostWindow(id: 1)
        second.size = size
        Desktop.windows[1] = second
        Desktop.window = second
        mouse(1, 30, 40, 2, 1, 0)
        XCTAssertEqual(Platform.current.input.pressedMouseButtons, 4)
        second.ended()
        XCTAssertEqual(Platform.current.input.pressedMouseButtons, 0)
        Desktop.window = Desktop.main
    }

    func testAMoveWithoutAHeldButtonReleasesAButtonWhoseReleaseWasLost() throws {
        _ = try open(Self.tap)
        mouse(1, 30, 40, 0, 1, 0)
        mouse(0, 31, 41, 1, 0, 0)
        XCTAssertEqual(Platform.current.input.pressedMouseButtons, 1)
        mouse(0, 32, 42, 0, 0, 0)
        XCTAssertEqual(Platform.current.input.pressedMouseButtons, 0)
    }

    func testADragOutOfTheWindowCancelsThePress() throws {
        _ = try open(Self.tap)
        mouse(1, 30, 40, 0, 1, 0)
        mouse(4, 0, 0, 0, 0, 0)
        XCTAssertEqual(Platform.current.input.pressedMouseButtons, 0)
        XCTAssertNil(Platform.current.input.currentEvent)
    }

    func testAMenuTriggerIsMadeAtAPointOfTheWindowLikeHostedRows() throws {
        let window = MacLikeWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        let trigger = Platform.current.input.pointerEvent(.rightMouseDown, at: CGPoint(x: 12, y: 34), in: window)
        XCTAssertEqual(trigger?.kind, .rightMouseDown)
        XCTAssertTrue(trigger?.hostWindow === window)
        XCTAssertEqual(trigger?.locationInWindow, CGPoint(x: 12, y: 34))
        XCTAssertEqual(trigger?.hostWindow?.convertToScreen(CGRect(origin: trigger?.locationInWindow ?? .zero, size: .zero)).origin, CGPoint(x: 12, y: 34))
        XCTAssertNil(Platform.current.input.pointerEvent(.other, at: .zero, in: window))
    }

    func testAReturnKeyIsRecognisedWhileItIsPressedLikeInTheSendShortcuts() throws {
        let screen = try open(Self.listening)
        var recognised: [Bool] = []
        screen.emitted = { _, _ in
            recognised.append(Platform.current.input.currentEvent?.isReturn(withCommand: false) == true)
            return true
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["keys.loom", "--shot", file.path, "--key", "enter", "--key", "shift-enter", "--key", "left"])))
        XCTAssertEqual(recognised, [true, false, false])
    }

    func testTwoWindowsGiveEachEventTheirOwnWindowAndTheirOwnPlaceOnTheScreen() throws {
        let one = StageWindow(size: size), other = StageWindow(size: size)
        Desktop.main.stage = try DesktopStage(one, title: "One")
        Desktop.main.place = WindowPlace(frame: CGRect(x: 100, y: 50, width: 200, height: 100))
        let second = HostWindow(id: 1)
        second.size = size
        second.place = WindowPlace(frame: CGRect(x: 700, y: 80, width: 200, height: 100))
        Desktop.windows[1] = second
        Desktop.window = second
        second.stage = try DesktopStage(other, title: "Two")
        var log: [(PlatformEventKind, PlatformWindow?)] = []
        collect([.mouseMoved, .mouseEntered, .mouseDown, .mouseUp]) { log.append(($0.kind, $0.hostWindow)) }
        mouse(0, 5, 5, 0, 0, 0)
        XCTAssertEqual(Platform.current.input.mouseLocation, CGPoint(x: 705, y: 915))
        Desktop.window = Desktop.main
        mouse(0, 5, 5, 0, 0, 0)
        mouse(1, 5, 5, 0, 1, 0)
        XCTAssertEqual(Platform.current.input.mouseLocation, CGPoint(x: 105, y: 945))
        mouse(2, 5, 5, 0, 1, 0)
        XCTAssertEqual(log.map(\.0), [.mouseEntered, .mouseMoved, .mouseEntered, .mouseMoved, .mouseDown, .mouseUp])
        XCTAssertEqual(log.count, 6)
        XCTAssertTrue(log[0].1 === other && log[1].1 === other)
        XCTAssertTrue(log[2...].allSatisfy { $0.1 === one })
    }

    func testAButtonHeldInTheFirstWindowSurvivesTheClosingOfAnotherWindow() throws {
        _ = try open(Self.tap)
        let second = HostWindow(id: 1)
        second.size = size
        Desktop.windows[1] = second
        mouse(1, 30, 40, 0, 1, 0)
        second.ended()
        XCTAssertEqual(Platform.current.input.pressedMouseButtons, 1)
        Desktop.windows[1] = nil
    }

    func testADragAfterTheFocusWasLostHoldsTheButtonAgain() throws {
        _ = try open(Self.tap)
        mouse(1, 30, 40, 0, 1, 0)
        Desktop.focusLost()
        XCTAssertEqual(Platform.current.input.pressedMouseButtons, 0)
        mouse(0, 31, 40, 1, 0, 0)
        XCTAssertEqual(Platform.current.input.pressedMouseButtons, 1)
        mouse(2, 31, 40, 0, 1, 0)
        XCTAssertEqual(Platform.current.input.pressedMouseButtons, 0)
    }

    func testAWindowOnAScreenOfAnotherScaleIsPlacedByThePhysicalPlaceOfTheScreen() throws {
        let screens = HostInputEvents(screenTop: { 1000 }, frameOnScreen: { $0.scale == 2 ? CGRect(x: 1920, y: 400, width: 200, height: 100) : nil })
        Platform.install(Platform.headless(input: HostInput(base: previous.input, idle: { 0 }, events: screens)))
        _ = try open(Self.tap)
        Desktop.main.place = WindowPlace(frame: CGRect(x: 960, y: 100, width: 200, height: 100))
        Desktop.main.scale = 2
        mouse(0, 30, 40, 0, 0, 0)
        XCTAssertEqual(Platform.current.input.mouseLocation, CGPoint(x: 1950, y: 460))
    }
}
#endif
