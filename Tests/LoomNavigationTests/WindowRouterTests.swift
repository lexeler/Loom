import Foundation
import LoomCore
@testable import LoomNavigation
import XCTest

final class WindowRouterTests: XCTestCase {
    private final class Event: LoomInputEvent {
        let eventKind: LoomEventKind, keyCode: UInt16, eventModifiers: LoomModifierFlags, eventPhase: LoomEventPhase
        let eventWindow: LoomHostWindow? = nil, eventMomentum: LoomEventPhase = [], rawScrollDelta = (x: 0.0, y: 0.0, count: 0)
        let timestamp = 0.0, locationInWindow = CGPoint.zero, eventNumber = 0, clickCount = 0
        let deltaX: CGFloat = 0, deltaY: CGFloat = 0, scrollingDeltaX: CGFloat = 0, scrollingDeltaY: CGFloat = 0
        let hasPreciseScrollingDeltas = true, isDirectionInvertedFromDevice = true, magnification: CGFloat = 0, rotation: Float = 0
        let isARepeat = false, characters: String? = nil, charactersIgnoringModifiers: String? = nil

        init(_ kind: LoomEventKind = .keyDown, key: UInt16 = 0, modifiers: LoomModifierFlags = [], phase: LoomEventPhase = []) {
            (eventKind, keyCode, eventModifiers, eventPhase) = (kind, key, modifiers, phase)
        }
    }

    private final class Target: LoomFocusTarget {}

    private let router = LoomWindowRouter(), owner = NSObject(), other = NSObject()
    private var log: [String] = []

    private func set(_ name: String, _ key: UInt16, _ priority: HandlerPriority, _ modifiers: LoomModifierFlags? = nil, owner: AnyObject? = nil, _ result: KeyHandlerResult = .rejected) {
        router.setKey(key, with: owner ?? self.owner, priority: priority, modifiers: modifiers) { [unowned self] _ in log.append(name); return result }
    }

    private func press(_ key: UInt16, _ modifiers: LoomModifierFlags = [], isKeyWindow: Bool = true) -> KeyHandlerResult? { router.key(Event(key: key, modifiers: modifiers), isKeyWindow: { isKeyWindow }) }

    func testHigherPrioritiesAndLaterHandlersComeFirstUntilOneTakesTheKey() {
        set("low", 53, .low)
        set("high", 53, .high)
        set("later", 53, .high)
        set("modal", 53, .modal, nil, .invoked)
        set("supreme", 53, .supreme)
        XCTAssertEqual(press(53), .invoked)
        XCTAssertEqual(log, ["supreme", "modal"])
        router.removeAll(of: owner)
        set("low", 53, .low, nil, .invokeNext)
        set("a", 53, .high)
        set("b", 53, .high)
        log = []
        XCTAssertEqual(press(53), .invokeNext)
        XCTAssertEqual(log, ["b", "a", "low"])
        XCTAssertNil(press(53, isKeyWindow: false))
        XCTAssertEqual(log.count, 3)
    }

    func testModifiersMustBePressedAndMayBeMore() {
        set("command", 13, .low, .command, .invoked)
        XCTAssertNil(press(13))
        XCTAssertEqual(press(13, [.command, .shift]), .invoked)
    }

    func testAnObjectThatGoesAwayWithItsHandlerMayCallTheRouter() {
        final class Leaving {
            let router: LoomWindowRouter, other: AnyObject
            init(_ router: LoomWindowRouter, _ other: AnyObject) { (self.router, self.other) = (router, other) }
            deinit { router.removeAll(of: other) }
            func keep() {}
        }
        func leaving() -> (LoomInputEvent?) -> KeyHandlerResult {
            let object = Leaving(router, other)
            return { _ in object.keep(); return .rejected }
        }
        router.setKey(53, with: owner, priority: .low, leaving())
        router.setShortcut("close", with: owner, priority: .low, leaving())
        router.setPointer(.moved, with: owner, priority: .low, leaving())
        let responder = leaving(), copy = leaving()
        router.setResponder(with: owner, priority: .low) { _ = responder(nil); return nil }
        router.setCopy(with: owner) { _ = copy(nil) }
        router.removeAll(of: owner)
        XCTAssertNil(press(53))
    }

    func testReturnAlsoMeansTheKeypad() {
        set("return", 36, .low, nil, .invoked)
        XCTAssertEqual(press(76), .invoked)
        router.removeKey(36, of: owner)
        XCTAssertNil(press(76))
    }

    func testAnyKeyYieldsToAStrongerOwnKeyAndToAShortcut() {
        set("any", LoomWindowRouter.anyKey, .medium)
        set("own", 36, .high)
        _ = press(36)
        XCTAssertEqual(log, ["own"])
        log = []
        router.commands = { $0.keyCode == 1 ? ["save"] : [] }
        router.setShortcut("save", with: owner, priority: .low) { [unowned self] _ in log.append("save"); return .invoked }
        XCTAssertEqual(press(1), .invoked)
        XCTAssertEqual(log, ["save"])
        log = []
        set("supreme", LoomWindowRouter.anyKey, .supreme)
        _ = press(1)
        XCTAssertEqual(log, ["supreme", "save"])
    }

    func testShortcutsAndKeysShareOneOrderAndTheShortcutWinsATie() {
        router.commands = { _ in ["search"] }
        router.setShortcut("search", with: owner, priority: .medium) { [unowned self] _ in log.append("search"); return .rejected }
        set("low", 3, .low)
        set("medium", 3, .medium)
        set("high", 3, .high)
        _ = press(3)
        XCTAssertEqual(log, ["high", "search", "medium", "low"])
        XCTAssertEqual(router.perform(shortcut: "search"), .rejected)
        router.removeShortcut("search", of: owner)
        log = []
        _ = router.perform(shortcut: "search")
        XCTAssertTrue(log.isEmpty)
    }

    func testAShortcutWhoseOwnerGoesAwayDuringACommandLookupIsNotCalled() {
        var gone: NSObject? = NSObject()
        router.setShortcut("close", with: gone!, priority: .low) { [unowned self] _ in log.append("shortcut"); return .invoked }
        router.commands = { _ in gone = nil; return ["close"] }
        XCTAssertNil(press(1))
        XCTAssertTrue(log.isEmpty)
    }

    func testAnOwnerThatIsGoneTakesNothing() {
        var gone: NSObject? = NSObject()
        set("gone", 53, .supreme, nil, owner: gone, .invoked)
        gone = nil
        XCTAssertNil(press(53))
        XCTAssertTrue(log.isEmpty)
    }

    func testAKeyWhoseOwnerGoesAwayDuringAnEarlierHandlerIsNotCalled() {
        var gone: NSObject? = NSObject()
        router.setKey(53, with: owner, priority: .high) { [unowned self] _ in log.append("high"); gone = nil; return .rejected }
        router.setKey(53, with: gone!, priority: .low) { [unowned self] _ in log.append("low"); return .invoked }
        XCTAssertNil(press(53))
        XCTAssertEqual(log, ["high"])
    }

    func testRespondersSkipTheirIgnoredKeysAndShortcuts() {
        let first = Target(), second = Target()
        router.setResponder(with: owner, priority: .low) { first }
        router.setResponder(with: other, priority: .high, ignoring: LoomWindowRouter.movementKeys) { second }
        func targets(_ event: LoomInputEvent?) -> [LoomFocusTarget?] { router.responderTargets(for: event).map { $0() } }
        XCTAssertTrue(targets(nil).first! === second)
        XCTAssertEqual(targets(nil).count, 2)
        XCTAssertTrue(targets(Event(key: 125)).first! === first)
        XCTAssertTrue(targets(Event(key: 0, modifiers: .command)).isEmpty)
        router.removeResponder(of: other)
        XCTAssertEqual(targets(nil).count, 1)
    }

    func testAResponderWhoseOwnerIsGoneIsNotReturned() {
        var gone: NSObject? = NSObject()
        router.setResponder(with: gone!, priority: .low) { Target() }
        gone = nil
        XCTAssertTrue(router.responderTargets(for: nil).isEmpty)
    }

    func testAPointerHandlerStopsPassesOnOrEndsTheEvent() {
        func pointer(_ kind: LoomEventKind = .moved) -> Bool { router.pointer(Event(kind), blocksSwipe: { false }) }
        router.setPointer(.moved, with: owner, priority: .low) { [unowned self] _ in log.append("low"); return .invoked }
        XCTAssertTrue(pointer())
        router.setPointer(.moved, with: other, priority: .high) { [unowned self] _ in log.append("high"); return .invokeNext }
        XCTAssertFalse(pointer())
        XCTAssertEqual(log, ["low", "high"])
        XCTAssertFalse(pointer(.primaryDown))
        router.removePointer(.moved, of: other)
        XCTAssertTrue(pointer())
    }

    func testRegisteringAGestureHandlerAgainForTheSameOwnerReplacesTheFirst() {
        router.setPointer(.moved, with: owner, priority: .gesture) { [unowned self] _ in log.append("first"); return .invoked }
        router.setPointer(.moved, with: owner, priority: .gesture) { [unowned self] _ in log.append("second"); return .rejected }
        XCTAssertFalse(router.pointer(Event(.moved), blocksSwipe: { false }))
        XCTAssertEqual(log, ["second"])
    }

    func testASwipeFollowsTheWheelUntilItEndsAndANewOneAbortsIt() {
        var phases: [LoomEventPhase?] = []
        func scroll(_ phase: LoomEventPhase) { _ = router.pointer(Event(.scroll, phase: phase), blocksSwipe: { true }) }
        router.track(owner) { phases.append($0?.eventPhase) }
        scroll(.changed)
        scroll(.ended)
        XCTAssertFalse(router.isSwiping)
        XCTAssertEqual(phases, [.changed, .ended])
        router.track(owner) { phases.append($0?.eventPhase) }
        scroll(.began)
        XCTAssertEqual(phases.count, 3)
        XCTAssertNil(phases[2])
        XCTAssertTrue(router.isSwipeBlocked)
        scroll(.changed)
        XCTAssertFalse(router.isSwipeBlocked)
    }

    func testTheLastOwnerCopies() {
        router.setCopy(with: owner) { [unowned self] in log.append("first") }
        router.setCopy(with: other) { [unowned self] in log.append("second") }
        router.copy?()
        router.removeAll(of: other)
        router.copy?()
        XCTAssertEqual(log, ["second", "first"])
    }
}
