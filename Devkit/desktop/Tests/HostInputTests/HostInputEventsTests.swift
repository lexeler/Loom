import Foundation
import HostInput
import PlatformServices
import XCTest

final class HostInputEventsTests: XCTestCase {
    private final class Window: PlatformWindow {
        var frame = CGRect.zero
        var isKeyWindow = true
        var canBecomeKey = true
        var windowNumber = 1
        var backingScaleFactor: CGFloat = 1
        var visibleScreenFrame: CGRect? { nil }
        var contentHost: PlatformHost? { nil }
        var pointerLocation = CGPoint.zero
        var isExposed = true
        func hasFocus(in host: PlatformHost) -> Bool { false }
        func orderFrontRegardless() {}
        func setCaptureExclusion(_ rect: CGRect?) -> Bool { false }
        func convertToScreen(_ rect: CGRect) -> CGRect { rect }
        func convertFromScreen(_ rect: CGRect) -> CGRect { rect }
        func host(at point: CGPoint) -> PlatformHost? { nil }
    }

    private let place = HostInputPlace(origin: CGPoint(x: 100, y: 50), size: CGSize(width: 400, height: 300))
    private let everything = UInt64.max
    private var seen: [DesktopInputEvent] = []
    private var watched: [PlatformObservation] = []

    private func makeEvents(top: CGFloat? = 1080, knowsPlaces: Bool = true) -> HostInputEvents {
        HostInputEvents(screenTop: { top }, knowsWindowPlaces: knowsPlaces)
    }

    private func watch(_ events: HostInputEvents) {
        seen = []
        watched.append(events.monitorLocal(mask: everything) { [unowned self] event in
            seen.append(event as! DesktopInputEvent)
            return event
        }!)
    }

    private func send(_ events: HostInputEvents, _ action: HostPointerAction, at point: CGPoint = CGPoint(x: 10, y: 20), clicks: Int = 1, modifiers: UInt32 = 0,
                      in window: AnyObject? = nil, place: HostInputPlace? = nil, handle: () -> Void = {}) {
        events.pointer(action, at: point, clicks: clicks, modifiers: modifiers, in: window, place: place ?? self.place, handle: handle)
    }

    private func kinds() -> [PlatformEventKind] { seen.map(\.kind) }

    func testTheCurrentEventExistsOnlyWhileItIsHandled() {
        let events = makeEvents()
        XCTAssertNil(events.currentEvent)
        var inside: PlatformEventKind?
        send(events, .pressed(button: 0)) { inside = events.currentEvent?.kind }
        XCTAssertEqual(inside, .mouseDown)
        XCTAssertNil(events.currentEvent)
    }

    func testANestedEventGivesBackTheOuterOne() {
        let events = makeEvents()
        var log: [PlatformEventKind?] = []
        send(events, .pressed(button: 0)) {
            send(events, .released(button: 0)) { log.append(events.currentEvent?.kind) }
            log.append(events.currentEvent?.kind)
        }
        XCTAssertEqual(log, [.mouseUp, .mouseDown])
        XCTAssertNil(events.currentEvent)
    }

    func testEveryButtonHasItsOwnKinds() {
        let events = makeEvents()
        watch(events)
        for button in 0...3 {
            send(events, .pressed(button: button))
            send(events, .moved(held: button))
            send(events, .released(button: button))
        }
        let expected: [PlatformEventKind] = [
            .mouseDown, .mouseDragged, .mouseUp, .rightMouseDown, .rightMouseDragged, .rightMouseUp,
            .otherMouseDown, .otherMouseDragged, .otherMouseUp, .otherMouseDown, .otherMouseDragged, .otherMouseUp,
        ]
        XCTAssertEqual(kinds(), expected)
        XCTAssertEqual(seen.map(\.buttonNumber), [0, 0, 0, 1, 1, 1, 2, 2, 2, 3, 3, 3])
    }

    func testTheButtonsAreHeldBeforeTheEventIsHandled() {
        let events = makeEvents()
        XCTAssertNil(events.pressedMouseButtons)
        var held: [Int?] = []
        send(events, .pressed(button: 0)) { held.append(events.pressedMouseButtons) }
        send(events, .pressed(button: 1)) { held.append(events.pressedMouseButtons) }
        send(events, .pressed(button: 2)) { held.append(events.pressedMouseButtons) }
        send(events, .released(button: 1)) { held.append(events.pressedMouseButtons) }
        send(events, .released(button: 0)) { held.append(events.pressedMouseButtons) }
        send(events, .pressed(button: 3)) { held.append(events.pressedMouseButtons) }
        XCTAssertEqual(held, [1, 3, 7, 5, 4, 12])
        XCTAssertEqual(events.pressedMouseButtons, 12)
    }

    func testAMoveThatSaysNoButtonIsHeldClearsAReleaseThatWasLost() {
        let events = makeEvents()
        send(events, .pressed(button: 0))
        send(events, .moved(held: 0))
        XCTAssertEqual(events.pressedMouseButtons, 1)
        send(events, .moved(held: nil))
        XCTAssertEqual(events.pressedMouseButtons, 0)
    }

    func testLosingTheFocusWhileAButtonIsHeldReleasesIt() {
        let events = makeEvents()
        send(events, .pressed(button: 0))
        send(events, .pressed(button: 1))
        events.focusLost()
        XCTAssertEqual(events.pressedMouseButtons, 0)
    }

    func testACancelledPressAndAClosedWindowReleaseTheButtons() {
        let events = makeEvents(), window = Window()
        send(events, .pressed(button: 0), in: window)
        events.pressCancelled()
        XCTAssertEqual(events.pressedMouseButtons, 0)
        send(events, .pressed(button: 2), in: window)
        events.windowClosed(Window())
        XCTAssertEqual(events.pressedMouseButtons, 4)
        events.windowClosed(window)
        XCTAssertEqual(events.pressedMouseButtons, 0)
    }

    func testClicksAndModifiersTravelWithThePress() {
        let events = makeEvents()
        watch(events)
        send(events, .pressed(button: 0), clicks: 2, modifiers: 1 | 4)
        send(events, .released(button: 0), clicks: 3, modifiers: 2 | 8 | 16)
        send(events, .moved(held: nil), clicks: 0, modifiers: 0)
        XCTAssertEqual(seen.filter { $0.kind != .mouseEntered }.map(\.clickCount), [2, 3, 0])
        XCTAssertEqual(seen.filter { $0.kind != .mouseEntered }.map(\.modifiers), [[.shift, .option], [.control, .command], []])
    }

    func testAPlaceInTheWindowStartsAtTheBottomLeftAsOnTheMac() {
        let events = makeEvents()
        watch(events)
        send(events, .pressed(button: 0), at: CGPoint(x: 10, y: 20))
        XCTAssertEqual(seen[0].locationInWindow, CGPoint(x: 10, y: 280))
    }

    func testThePlaceOnTheScreenAddsTheOriginOfTheWindowAndFlipsToTheMainScreen() {
        let events = makeEvents(top: 1080)
        XCTAssertNil(events.mouseLocation)
        send(events, .moved(held: nil), at: CGPoint(x: 10, y: 20))
        XCTAssertEqual(events.mouseLocation, CGPoint(x: 110, y: 1010))
    }

    func testTwoWindowsHaveTheirOwnOrigins() {
        let events = makeEvents(), first = Window(), second = Window()
        let other = HostInputPlace(origin: CGPoint(x: 700, y: 80), size: CGSize(width: 200, height: 100))
        watch(events)
        send(events, .pressed(button: 0), at: CGPoint(x: 5, y: 5), in: first)
        XCTAssertEqual(events.mouseLocation, CGPoint(x: 105, y: 1025))
        send(events, .pressed(button: 0), at: CGPoint(x: 5, y: 5), in: second, place: other)
        XCTAssertEqual(events.mouseLocation, CGPoint(x: 705, y: 995))
        let downs = seen.filter { $0.kind == .mouseDown }
        XCTAssertTrue(downs[0].hostWindow === first)
        XCTAssertTrue(downs[1].hostWindow === second)
        XCTAssertEqual(downs.map(\.locationInWindow), [CGPoint(x: 5, y: 295), CGPoint(x: 5, y: 95)])
    }

    func testWithoutAPlaceOnTheScreenTheWindowSitsAtTheTopLeftOfTheMainScreen() {
        let events = makeEvents(top: 1080, knowsPlaces: false)
        XCTAssertFalse(events.isPlaceKnown)
        send(events, .moved(held: nil), at: CGPoint(x: 10, y: 20))
        XCTAssertEqual(events.mouseLocation, CGPoint(x: 10, y: 1060))
        send(events, .left, at: CGPoint(x: 400, y: 20))
        XCTAssertEqual(events.mouseLocation, CGPoint(x: 400, y: 1060))
    }

    func testWithoutScreensTheBottomOfTheWindowIsTheBottomOfTheScreen() {
        let events = makeEvents(top: nil)
        send(events, .moved(held: nil), at: CGPoint(x: 10, y: 20))
        XCTAssertEqual(events.mouseLocation, CGPoint(x: 110, y: 280))
    }

    func testTheMainScreenIsAskedAgainAfterTheScreensChange() {
        var top: CGFloat = 1080
        let events = HostInputEvents(screenTop: { top })
        send(events, .moved(held: nil), at: CGPoint(x: 0, y: 0))
        XCTAssertEqual(events.mouseLocation?.y, 1030)
        top = 720
        send(events, .moved(held: nil), at: CGPoint(x: 0, y: 0))
        XCTAssertEqual(events.mouseLocation?.y, 1030)
        events.screensChanged()
        send(events, .moved(held: nil), at: CGPoint(x: 0, y: 0))
        XCTAssertEqual(events.mouseLocation?.y, 670)
    }

    func testThePointerEntersOnTheFirstMoveAndAgainAfterItLeft() {
        let events = makeEvents(), window = Window()
        watch(events)
        send(events, .moved(held: nil), in: window)
        send(events, .moved(held: nil), in: window)
        send(events, .left, in: window)
        send(events, .moved(held: nil), in: window)
        XCTAssertEqual(kinds(), [.mouseEntered, .mouseMoved, .mouseMoved, .mouseExited, .mouseEntered, .mouseMoved])
    }

    func testAMoveIntoAnotherWindowEntersIt() {
        let events = makeEvents(), first = Window(), second = Window()
        watch(events)
        send(events, .moved(held: nil), in: first)
        send(events, .moved(held: nil), in: second)
        XCTAssertEqual(kinds(), [.mouseEntered, .mouseMoved, .mouseEntered, .mouseMoved])
    }

    func testAScrollKeepsThePhasesOfATrackpadAndNoneOfAWheel() {
        let events = makeEvents()
        watch(events)
        func scroll(_ dy: Double, precise: Bool) {
            events.scroll(at: CGPoint(x: 1, y: 2), deltaX: 0, deltaY: dy, isPrecise: precise, modifiers: 4, in: nil, place: place) {}
        }
        events.scrollStarted()
        scroll(3, precise: true)
        scroll(4, precise: true)
        events.scrollEnded(cancelled: false)
        scroll(1, precise: false)
        events.scrollStarted()
        scroll(2, precise: true)
        events.scrollEnded(cancelled: true)
        XCTAssertEqual(kinds(), Array(repeating: .scroll, count: 6))
        XCTAssertEqual(seen.map(\.scrollPhase), [.began, .active, .ended, .none, .began, .cancelled])
        XCTAssertEqual(seen.map(\.scrollingDeltaY), [3, 4, 0, 1, 2, 0])
        XCTAssertEqual(seen.map(\.hasPreciseScrollingDeltas), [true, true, true, false, true, true])
        XCTAssertEqual(seen[0].modifiers, [.option])
        XCTAssertEqual(seen[0].locationInWindow, CGPoint(x: 1, y: 298))
    }

    func testAKeyHasTheCodeAndTheCharactersOfTheMac() {
        let events = makeEvents(), window = Window()
        func press(_ key: String, text: String = "", modifiers: UInt32 = 0, isRepeat: Bool = false) -> DesktopInputEvent {
            XCTAssertFalse(events.beginKey(.down(isRepeat: isRepeat), key: key, text: text, modifiers: modifiers, in: window))
            defer { events.end() }
            return events.currentEvent!
        }
        let letter = press("a", text: "A", modifiers: 1)
        XCTAssertEqual(letter.kind, .keyDown)
        XCTAssertEqual(letter.keyPress, 0)
        XCTAssertEqual(letter.characters, "A")
        XCTAssertEqual(letter.charactersIgnoringModifiers, "a")
        XCTAssertEqual(letter.modifiers, [.shift])
        XCTAssertTrue(letter.hostWindow === window)
        let enter = press("enter", text: "\n")
        XCTAssertEqual(enter.keyPress, 36)
        XCTAssertEqual(enter.characters, "\r")
        let left = press("left", modifiers: 8)
        XCTAssertEqual(left.keyPress, 123)
        XCTAssertEqual(left.characters, "\u{F702}")
        XCTAssertEqual(left.modifiers, [.command])
        let held = press("down", isRepeat: true)
        XCTAssertEqual(held.keyPress, 125)
        XCTAssertTrue(held.isARepeat)
        XCTAssertNil(press("unknown-key").keyPress)
        XCTAssertEqual(press("1").keyPress, 18)
        XCTAssertEqual(press("f5").keyPress, 96)
    }

    func testAReleasedKeyAndAChangeOfModifiersAreEvents() {
        let events = makeEvents()
        var got: [DesktopInputEvent] = []
        for action in [HostKeyAction.up, .modifiersChanged] {
            XCTAssertFalse(events.beginKey(action, key: "s", text: "", modifiers: 2, in: nil))
            got.append(events.currentEvent!)
            events.end()
        }
        XCTAssertEqual(got.map(\.kind), [.keyUp, .modifiersChanged])
        XCTAssertEqual(got.map(\.keyPress), [1, nil])
        XCTAssertEqual(got.map(\.modifiers), [[.control], [.control]])
        XCTAssertNil(got[1].characters)
        XCTAssertNil(events.currentEvent)
    }

    func testAKeyKeepsThePlaceOfThePointerInItsWindow() {
        let events = makeEvents(), window = Window()
        send(events, .moved(held: nil), at: CGPoint(x: 10, y: 20), in: window)
        _ = events.beginKey(.down(isRepeat: false), key: "a", text: "a", modifiers: 0, in: window)
        XCTAssertEqual(events.currentEvent?.locationInWindow, CGPoint(x: 10, y: 280))
        events.end()
        _ = events.beginKey(.down(isRepeat: false), key: "a", text: "a", modifiers: 0, in: Window())
        XCTAssertEqual(events.currentEvent?.locationInWindow, .zero)
        events.end()
    }

    func testAMonitorThatReturnsNothingSwallowsTheEvent() {
        let events = makeEvents()
        var order: [String] = []
        let first = events.monitorLocal(mask: PlatformEventKind.mouseDown.mask) { _ in order.append("first"); return nil }
        let second = events.monitorLocal(mask: PlatformEventKind.mouseDown.mask) { event in order.append("second"); return event }
        send(events, .pressed(button: 0)) { order.append("screen") }
        XCTAssertEqual(order, ["first"])
        XCTAssertNil(events.currentEvent)
        first?.cancel()
        send(events, .pressed(button: 0)) { order.append("screen") }
        XCTAssertEqual(order, ["first", "second", "screen"])
        withExtendedLifetime(second) {}
    }

    func testAnEventAMonitorSwallowedStillChangesTheButtons() {
        let events = makeEvents()
        let swallow = events.monitorLocal(mask: everything) { _ in nil }
        send(events, .pressed(button: 0))
        XCTAssertEqual(events.pressedMouseButtons, 1)
        send(events, .released(button: 0))
        XCTAssertEqual(events.pressedMouseButtons, 0)
        withExtendedLifetime(swallow) {}
    }

    func testAMonitorSeesOnlyTheKindsItAskedFor() {
        let events = makeEvents()
        var kinds: [PlatformEventKind] = []
        let monitor = events.monitorLocal(mask: PlatformEventKind.mouseUp.mask | PlatformEventKind.keyDown.mask) { kinds.append($0.kind); return $0 }
        send(events, .pressed(button: 0))
        send(events, .released(button: 0))
        _ = events.beginKey(.down(isRepeat: false), key: "a", text: "a", modifiers: 0, in: nil)
        events.end()
        _ = events.beginKey(.up, key: "a", text: "a", modifiers: 0, in: nil)
        events.end()
        XCTAssertEqual(kinds, [.mouseUp, .keyDown])
        XCTAssertNil(events.monitorLocal(mask: 0) { $0 })
        withExtendedLifetime(monitor) {}
    }

    func testAMonitorSeesTheEventAsTheCurrentOne() {
        let events = makeEvents()
        var same = false
        let monitor = events.monitorLocal(mask: everything) { same = events.currentEvent === $0; return $0 }
        send(events, .pressed(button: 0))
        XCTAssertTrue(same)
        withExtendedLifetime(monitor) {}
    }

    func testAMonitorTakenAwayByAnEarlierOneIsNotCalledAnyMore() {
        let events = makeEvents()
        var calls: [String] = []
        var later: PlatformObservation?
        let earlier = events.monitorLocal(mask: everything) { event in calls.append("earlier"); later?.cancel(); return event }
        later = events.monitorLocal(mask: everything) { event in calls.append("later"); return event }
        send(events, .pressed(button: 0))
        send(events, .released(button: 0))
        XCTAssertEqual(calls, ["earlier", "earlier"])
        XCTAssertEqual(events.monitorCount, 1)
        withExtendedLifetime(earlier) {}
    }

    func testAMonitorMayRemoveItselfWhileItRuns() {
        let events = makeEvents()
        var calls = 0
        var monitor: PlatformObservation?
        monitor = events.monitorLocal(mask: everything) { event in calls += 1; monitor?.cancel(); monitor?.cancel(); return event }
        send(events, .pressed(button: 0))
        send(events, .released(button: 0))
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(events.monitorCount, 0)
    }

    func testAMonitorAddedWhileAnEventRunsStartsWithTheNextOne() {
        let events = makeEvents()
        var calls: [String] = []
        var added: PlatformObservation?
        let first = events.monitorLocal(mask: everything) { event in
            calls.append("first")
            if added == nil { added = events.monitorLocal(mask: self.everything) { calls.append("added"); return $0 } }
            return event
        }
        send(events, .pressed(button: 0))
        send(events, .released(button: 0))
        XCTAssertEqual(calls, ["first", "first", "added"])
        withExtendedLifetime((first, added)) {}
    }

    func testADroppedObservationRemovesItsMonitor() {
        let events = makeEvents()
        var monitor = events.monitorLocal(mask: everything) { $0 }
        XCTAssertEqual(events.monitorCount, 1)
        monitor = nil
        XCTAssertEqual(events.monitorCount, 0)
        withExtendedLifetime(monitor) {}
    }

    func testAMonitorMayReplaceTheEventForTheScreen() {
        let events = makeEvents()
        var inside: PlatformInputEvent?
        let monitor = events.monitorLocal(mask: everything) { ($0 as! DesktopInputEvent).copy(modifiers: [.shift]) }
        send(events, .pressed(button: 0), modifiers: 0) { inside = events.currentEvent }
        XCTAssertEqual(inside?.modifiers, [.shift])
        XCTAssertNil(events.currentEvent)
        withExtendedLifetime(monitor) {}
    }

    func testMonitorsMayComeAndGoWhileEventsRun() {
        let events = makeEvents()
        let done = expectation(description: "the other thread is done")
        DispatchQueue.global().async {
            for _ in 0..<500 {
                let monitor = events.monitorLocal(mask: UInt64.max) { $0 }
                monitor?.cancel()
            }
            done.fulfill()
        }
        for _ in 0..<500 { send(events, .moved(held: nil)) }
        wait(for: [done], timeout: 30)
        XCTAssertEqual(events.monitorCount, 0)
    }

    func testAPointerEventIsMadeForTheKindsOfThePointer() {
        let events = makeEvents(), window = Window()
        let down = events.pointerEvent(.rightMouseDown, at: CGPoint(x: 9, y: 10), in: window)
        XCTAssertEqual(down?.kind, .rightMouseDown)
        XCTAssertEqual(down?.locationInWindow, CGPoint(x: 9, y: 10))
        XCTAssertEqual(down?.clickCount, 1)
        XCTAssertTrue(down?.hostWindow === window)
        XCTAssertEqual(down?.modifiers, PlatformModifierFlags())
        for kind in [PlatformEventKind.mouseDown, .mouseUp, .mouseMoved, .otherMouseDown, .mouseExited] {
            XCTAssertEqual(events.pointerEvent(kind, at: .zero, in: window)?.kind, kind)
        }
        for kind in [PlatformEventKind.keyDown, .keyUp, .scroll, .other, .modifiersChanged] {
            XCTAssertNil(events.pointerEvent(kind, at: .zero, in: window))
        }
    }

    func testTheMouseFollowsTheScreensWhenTheyChangeWithoutANewEvent() {
        var top: CGFloat = 1080
        let events = HostInputEvents(screenTop: { top })
        send(events, .moved(held: nil), at: CGPoint(x: 0, y: 0))
        XCTAssertEqual(events.mouseLocation?.y, 1030)
        top = 720
        events.screensChanged()
        XCTAssertEqual(events.mouseLocation?.y, 670)
    }

    func testTheScreensAreWatchedOnceAndAChangeIsHeardWhenAMonitorGoesAway() {
        var top: CGFloat = 1080
        var changed: (() -> Void)?
        var watches = 0
        let events = HostInputEvents(screenTop: { top }, observeScreens: { handler in
            watches += 1
            changed = handler
            return PlatformBlockObservation {}
        })
        XCTAssertEqual(watches, 0)
        send(events, .moved(held: nil), at: CGPoint(x: 0, y: 0))
        send(events, .moved(held: nil), at: CGPoint(x: 1, y: 1))
        XCTAssertEqual(watches, 1)
        XCTAssertEqual(events.mouseLocation?.y, 1029)
        top = 720
        changed?()
        XCTAssertEqual(events.mouseLocation, CGPoint(x: 101, y: 669))
    }

    func testAFrameOfTheWindowOnTheScreenReplacesTheOriginOfTheWindow() {
        let frame = CGRect(x: 1500, y: 300, width: 400, height: 300)
        let events = HostInputEvents(screenTop: { 1080 }, frameOnScreen: { $0.scale == 2 ? frame : nil })
        send(events, .moved(held: nil), at: CGPoint(x: 10, y: 20), place: HostInputPlace(origin: CGPoint(x: 960, y: 40), size: CGSize(width: 400, height: 300), scale: 2))
        XCTAssertEqual(events.mouseLocation, CGPoint(x: 1510, y: 580))
        send(events, .moved(held: nil), at: CGPoint(x: 10, y: 20))
        XCTAssertEqual(events.mouseLocation, CGPoint(x: 110, y: 1010))
        let blind = HostInputEvents(screenTop: { 1080 }, knowsWindowPlaces: false, frameOnScreen: { _ in frame })
        send(blind, .moved(held: nil), at: CGPoint(x: 10, y: 20))
        XCTAssertEqual(blind.mouseLocation, CGPoint(x: 10, y: 1060))
    }

    func testAButtonStillHeldAfterTheFocusCameBackIsHeldAgainByTheNextDrag() {
        let events = makeEvents()
        send(events, .pressed(button: 0))
        events.focusLost()
        XCTAssertEqual(events.pressedMouseButtons, 0)
        send(events, .moved(held: 0))
        XCTAssertEqual(events.pressedMouseButtons, 1)
        send(events, .released(button: 0))
        XCTAssertEqual(events.pressedMouseButtons, 0)
    }

    func testAReleaseAfterTheFocusWasLostLeavesNoButtonHeld() {
        let events = makeEvents()
        send(events, .pressed(button: 1))
        send(events, .pressed(button: 0))
        events.focusLost()
        send(events, .released(button: 1))
        XCTAssertEqual(events.pressedMouseButtons, 0)
    }

    func testClosingAnotherWindowKeepsTheButtonsHeldInTheOneUnderThePointer() {
        let events = makeEvents(), first = Window(), second = Window()
        send(events, .pressed(button: 0), in: first)
        events.windowClosed(second)
        XCTAssertEqual(events.pressedMouseButtons, 1)
        events.windowClosed(first)
        XCTAssertEqual(events.pressedMouseButtons, 0)
        send(events, .moved(held: nil), in: second)
        XCTAssertEqual(events.mouseLocation, CGPoint(x: 110, y: 1010))
    }

    func testAMonitorThatRemovesEveryMonitorStillLetsTheScreenHandleTheEvent() {
        let events = makeEvents()
        var handled = 0, heard = 0
        var observations: [PlatformObservation] = []
        for _ in 0..<3 {
            observations.append(events.monitorLocal(mask: everything) { event in
                heard += 1
                observations.removeAll()
                return event
            }!)
        }
        send(events, .pressed(button: 0)) { handled += 1 }
        XCTAssertEqual(handled, 1)
        XCTAssertEqual(heard, 1)
        XCTAssertEqual(events.monitorCount, 0)
        send(events, .released(button: 0)) { handled += 1 }
        XCTAssertEqual(handled, 2)
        XCTAssertEqual(heard, 1)
    }

    func testADragOutsideTheWindowDoesNotEnterItAndTheNextMoveInsideDoes() {
        let events = makeEvents(), window = Window()
        watch(events)
        send(events, .moved(held: nil), in: window)
        send(events, .pressed(button: 0), in: window)
        send(events, .left, at: CGPoint(x: 900, y: 20), in: window)
        send(events, .moved(held: 0), at: CGPoint(x: 910, y: 20), in: window)
        send(events, .moved(held: 0), at: CGPoint(x: 920, y: 20), in: window)
        send(events, .released(button: 0), at: CGPoint(x: 920, y: 20), in: window)
        XCTAssertEqual(kinds(), [.mouseEntered, .mouseMoved, .mouseDown, .mouseExited, .mouseDragged, .mouseDragged, .mouseUp])
        send(events, .moved(held: nil), in: window)
        XCTAssertEqual(kinds().suffix(2), [.mouseEntered, .mouseMoved])
        XCTAssertEqual(events.pressedMouseButtons, 0)
    }
}
