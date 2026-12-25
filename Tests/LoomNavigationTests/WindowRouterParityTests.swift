import Foundation
import LoomCore
@testable import LoomNavigation
import XCTest

private final class ParityEvent: LoomInputEvent {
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

private final class ParityOwner {}
private final class ParityTarget: LoomFocusTarget {}
private final class ParityCounter { var value = 0 }

private final class ReferenceWindowRouter {
    private struct Handler<Action> {
        weak var owner: AnyObject?
        let priority: HandlerPriority
        let order: Int
        let modifiers: LoomModifierFlags?
        let action: Action

        static func runsBefore(_ a: Self, _ b: Self) -> Bool {
            a.priority == b.priority ? a.order > b.order : a.priority > b.priority
        }
    }

    private struct Swipe {
        weak var owner: AnyObject?
        let update: (LoomInputEvent?) -> Void
        var isEnding = false
    }

    static let anyKey = UInt16.max
    private static let enter = UInt16(36), keypadEnter = UInt16(76)
    private var keys: [UInt16: [Handler<(LoomInputEvent) -> KeyHandlerResult>]] = [:]
    private var shortcuts: [String: [Handler<(LoomInputEvent?) -> KeyHandlerResult>]] = [:]
    private var pointers: [LoomEventKind: [Handler<(LoomInputEvent) -> KeyHandlerResult>]] = [:]
    private var responders: [Handler<(ignored: Set<UInt16>, target: () -> LoomFocusTarget?)>] = []
    private var copies: [Handler<() -> Void>] = []
    private var order = 0
    private var swipe: Swipe?
    private let endsSwipeWithOwner: Bool
    var isSwipeBlocked = false
    var isSwiping: Bool { swipe?.owner != nil }
    var commands: (LoomInputEvent) -> [String] = { _ in [] }

    init(endsSwipeWithOwner: Bool = false) {
        self.endsSwipeWithOwner = endsSwipeWithOwner
    }

    private func handler<Action>(_ owner: AnyObject, _ priority: HandlerPriority, _ modifiers: LoomModifierFlags? = nil, _ action: Action) -> Handler<Action> {
        order += 1
        return Handler(owner: owner, priority: priority, order: order, modifiers: modifiers, action: action)
    }

    private static func codes(_ code: UInt16) -> [UInt16] { code == enter ? [enter, keypadEnter] : [code] }

    func setKey(_ code: UInt16, with owner: AnyObject, priority: HandlerPriority, modifiers: LoomModifierFlags? = nil, _ action: @escaping (LoomInputEvent) -> KeyHandlerResult) {
        for code in Self.codes(code) { keys[code, default: []].append(handler(owner, priority, modifiers, action)) }
    }

    func removeKey(_ code: UInt16, of owner: AnyObject, modifiers: LoomModifierFlags? = nil) {
        for code in Self.codes(code) { keys[code]?.removeAll { ($0.owner == nil || $0.owner === owner) && $0.modifiers == modifiers } }
    }

    func setShortcut(_ command: String, with owner: AnyObject, priority: HandlerPriority, _ action: @escaping (LoomInputEvent?) -> KeyHandlerResult) {
        shortcuts[command, default: []].append(handler(owner, priority, nil, action))
    }

    func removeShortcut(_ command: String, of owner: AnyObject) {
        shortcuts[command]?.removeAll { $0.owner == nil || $0.owner === owner }
    }

    func perform(shortcut command: String, event: LoomInputEvent? = nil) -> KeyHandlerResult {
        for handler in (shortcuts[command] ?? []).filter({ $0.owner != nil }).sorted(by: Handler.runsBefore) {
            let result = handler.action(event)
            if result != .rejected { return result }
        }
        return .rejected
    }

    func setPointer(_ kind: LoomEventKind, with owner: AnyObject, priority: HandlerPriority, _ action: @escaping (LoomInputEvent) -> KeyHandlerResult) {
        if priority == .gesture { pointers[kind]?.removeAll { $0.priority == priority && $0.owner === owner } }
        pointers[kind, default: []].append(handler(owner, priority, nil, action))
    }

    func removePointer(_ kind: LoomEventKind, of owner: AnyObject) {
        pointers[kind]?.removeAll { $0.owner == nil || $0.owner === owner }
    }

    func setResponder(with owner: AnyObject, priority: HandlerPriority, ignoring: Set<UInt16> = [], _ target: @escaping () -> LoomFocusTarget?) {
        responders.append(handler(owner, priority, nil, (ignoring, target)))
    }

    func removeResponder(of owner: AnyObject) {
        responders.removeAll { $0.owner == nil || $0.owner === owner }
    }

    func responderTargets(for event: LoomInputEvent? = nil) -> [() -> LoomFocusTarget?] {
        if let event, !event.eventModifiers.isDisjoint(with: [.option, .command, .control]) { return [] }
        return responders.sorted(by: Handler.runsBefore).filter { handler in
            handler.owner != nil && event.map { !handler.action.ignored.contains($0.keyCode) } != false
        }.map(\.action.target)
    }

    func setCopy(with owner: AnyObject, _ action: @escaping () -> Void) {
        copies.removeAll { $0.owner == nil || $0.owner === owner }
        copies.append(handler(owner, .low, nil, action))
    }

    var copy: (() -> Void)? { copies.last { $0.owner != nil }?.action }

    func removeAll(of owner: AnyObject?) {
        func stays<Action>(_ handler: Handler<Action>) -> Bool { handler.owner != nil && handler.owner !== owner }
        if swipe?.owner == nil {
            swipe = nil
        } else if swipe?.owner === owner, swipe?.isEnding == false {
            endsSwipeWithOwner ? abortSwipe() : (swipe = nil)
        }
        keys = keys.mapValues { $0.filter(stays) }
        shortcuts = shortcuts.mapValues { $0.filter(stays) }
        pointers = pointers.mapValues { $0.filter(stays) }
        responders = responders.filter(stays)
        copies = copies.filter(stays)
    }

    func track(_ owner: AnyObject, _ update: @escaping (LoomInputEvent?) -> Void) {
        swipe = Swipe(owner: owner, update: update)
    }

    func abortSwipe() {
        let previous = swipe
        swipe = nil
        previous?.update(nil)
    }

    func key(_ event: LoomInputEvent, isKeyWindow: () -> Bool) -> KeyHandlerResult? {
        removeAll(of: nil)
        let own = (keys[event.keyCode] ?? []).sorted(by: Handler.runsBefore)
        let bound = commands(event).flatMap { shortcuts[$0] ?? [] }.filter { $0.owner != nil }.sorted(by: Handler.runsBefore)
        for handler in (keys[Self.anyKey] ?? []).sorted(by: Handler.runsBefore) where handler.owner != nil {
            if let first = own.first {
                if handler.priority < first.priority { continue }
                if let modifiers = first.modifiers, event.eventModifiers.isSuperset(of: modifiers), handler.priority != .supreme { continue }
            }
            if !bound.isEmpty, handler.priority != .supreme { continue }
            let result = handler.action(event)
            if result != .rejected { return result }
        }
        var plain = own[...], named = bound[...]
        while !plain.isEmpty || !named.isEmpty {
            if let next = named.first, plain.first.map({ next.priority >= $0.priority }) ?? true {
                named.removeFirst()
                guard isKeyWindow() else { continue }
                let result = next.action(event)
                if result != .rejected { return result }
            } else if let next = plain.popFirst() {
                if next.owner == nil { continue }
                if let modifiers = next.modifiers, !event.eventModifiers.isSuperset(of: modifiers) { continue }
                guard isKeyWindow() else { continue }
                let result = next.action(event)
                if result != .rejected { return result }
            }
        }
        return nil
    }

    private func takes(_ event: LoomInputEvent) -> Bool {
        for handler in (pointers[event.eventKind] ?? []).sorted(by: Handler.runsBefore) where handler.owner != nil {
            switch handler.action(event) {
            case .invoked: return true
            case .rejected: continue
            case .invokeNext: return false
            }
        }
        return false
    }

    func pointer(_ event: LoomInputEvent, blocksSwipe: () -> Bool) -> Bool {
        let scrolls = event.eventKind == .scroll, began = scrolls && event.eventPhase == .began
        if began, isSwiping { abortSwipe() }
        isSwipeBlocked = began && blocksSwipe()
        if takes(event) { return true }
        guard isSwiping, event.eventKind == .secondaryDown || (scrolls && !began) else { return false }
        let ending = !scrolls || event.eventPhase == .ended || event.eventPhase == .cancelled
        if ending { swipe?.isEnding = true }
        swipe?.update(event)
        if ending, swipe?.isEnding == true { swipe = nil }
        return false
    }
}

private final class RouterParity {
    let router = LoomWindowRouter()
    let reference = ReferenceWindowRouter()
    var realLog: [String] = []
    var refLog: [String] = []
    var realCommands = ParityCounter()
    var refCommands = ParityCounter()
    var realKeyWindow = ParityCounter()
    var refKeyWindow = ParityCounter()
    var realBlocks = ParityCounter()
    var refBlocks = ParityCounter()
    var currentCommands: [String] = []
    var keyWindowResult = true
    var blocksSwipeResult = false
    var nextId = 0

    init() {
        router.commands = { [weak self] event in
            guard let self else { return [] }
            self.realCommands.value += 1
            return self.currentCommands
        }
        reference.commands = { [weak self] event in
            guard let self else { return [] }
            self.refCommands.value += 1
            return self.currentCommands
        }
    }

    func id() -> Int {
        nextId += 1
        return nextId
    }

    func setKey(_ code: UInt16, owner: AnyObject, priority: HandlerPriority, modifiers: LoomModifierFlags? = nil, result: KeyHandlerResult) {
        let id = id()
        router.setKey(code, with: owner, priority: priority, modifiers: modifiers) { [weak self] _ in
            self?.realLog.append("k\(id)")
            return result
        }
        reference.setKey(code, with: owner, priority: priority, modifiers: modifiers) { [weak self] _ in
            self?.refLog.append("k\(id)")
            return result
        }
    }

    func removeKey(_ code: UInt16, owner: AnyObject, modifiers: LoomModifierFlags?) {
        router.removeKey(code, of: owner, modifiers: modifiers)
        reference.removeKey(code, of: owner, modifiers: modifiers)
    }

    func setShortcut(_ command: String, owner: AnyObject, priority: HandlerPriority, result: KeyHandlerResult) {
        let id = id()
        router.setShortcut(command, with: owner, priority: priority) { [weak self] _ in
            self?.realLog.append("s\(id)")
            return result
        }
        reference.setShortcut(command, with: owner, priority: priority) { [weak self] _ in
            self?.refLog.append("s\(id)")
            return result
        }
    }

    func removeShortcut(_ command: String, owner: AnyObject) {
        router.removeShortcut(command, of: owner)
        reference.removeShortcut(command, of: owner)
    }

    func setPointer(_ kind: LoomEventKind, owner: AnyObject, priority: HandlerPriority, result: KeyHandlerResult) {
        let id = id()
        router.setPointer(kind, with: owner, priority: priority) { [weak self] _ in
            self?.realLog.append("p\(id)")
            return result
        }
        reference.setPointer(kind, with: owner, priority: priority) { [weak self] _ in
            self?.refLog.append("p\(id)")
            return result
        }
    }

    func removePointer(_ kind: LoomEventKind, owner: AnyObject) {
        router.removePointer(kind, of: owner)
        reference.removePointer(kind, of: owner)
    }

    func setResponder(owner: AnyObject, priority: HandlerPriority, ignoring: Set<UInt16>, target: ParityTarget) {
        router.setResponder(with: owner, priority: priority, ignoring: ignoring) { target }
        reference.setResponder(with: owner, priority: priority, ignoring: ignoring) { target }
    }

    func removeResponder(owner: AnyObject) {
        router.removeResponder(of: owner)
        reference.removeResponder(of: owner)
    }

    func setCopy(owner: AnyObject) {
        let id = id()
        router.setCopy(with: owner) { [weak self] in self?.realLog.append("c\(id)") }
        reference.setCopy(with: owner) { [weak self] in self?.refLog.append("c\(id)") }
    }

    func removeAll(owner: AnyObject?) {
        router.removeAll(of: owner)
        reference.removeAll(of: owner)
    }

    func track(owner: AnyObject) {
        let id = id()
        router.track(owner) { [weak self] event in self?.realLog.append("t\(id):\(Self.phase(event))") }
        reference.track(owner) { [weak self] event in self?.refLog.append("t\(id):\(Self.phase(event))") }
    }

    func abortSwipe() {
        router.abortSwipe()
        reference.abortSwipe()
    }

    private static func phase(_ event: LoomInputEvent?) -> String {
        guard let event else { return "nil" }
        return "\(event.eventKind):\(event.eventPhase.rawValue):\(event.keyCode)"
    }

    private func result(_ value: KeyHandlerResult?) -> String {
        switch value {
        case .none: return "nil"
        case .some(.invoked): return "invoked"
        case .some(.rejected): return "rejected"
        case .some(.invokeNext): return "invokeNext"
        }
    }

    private func callKeyWindow(_ isReal: Bool) -> Bool {
        if isReal { realKeyWindow.value += 1 } else { refKeyWindow.value += 1 }
        return keyWindowResult
    }

    private func callBlocks(_ isReal: Bool) -> Bool {
        if isReal { realBlocks.value += 1 } else { refBlocks.value += 1 }
        return blocksSwipeResult
    }

    func queryKey(_ event: LoomInputEvent, file: StaticString = #filePath, line: UInt = #line) {
        realLog.removeAll()
        refLog.removeAll()
        let rc = realCommands.value, fc = refCommands.value
        let rk = realKeyWindow.value, fk = refKeyWindow.value
        let real = router.key(event, isKeyWindow: { self.callKeyWindow(true) })
        let ref = reference.key(event, isKeyWindow: { self.callKeyWindow(false) })
        XCTAssertEqual(result(real), result(ref), file: file, line: line)
        XCTAssertEqual(realLog, refLog, file: file, line: line)
        XCTAssertEqual(realCommands.value - rc, refCommands.value - fc, file: file, line: line)
        XCTAssertEqual(realKeyWindow.value - rk, refKeyWindow.value - fk, file: file, line: line)
        XCTAssertEqual(router.isSwiping, reference.isSwiping, file: file, line: line)
        XCTAssertEqual(router.isSwipeBlocked, reference.isSwipeBlocked, file: file, line: line)
    }

    func queryPointer(_ event: LoomInputEvent, file: StaticString = #filePath, line: UInt = #line) {
        realLog.removeAll()
        refLog.removeAll()
        let rb = realBlocks.value, fb = refBlocks.value
        let real = router.pointer(event, blocksSwipe: { self.callBlocks(true) })
        let ref = reference.pointer(event, blocksSwipe: { self.callBlocks(false) })
        XCTAssertEqual(real, ref, file: file, line: line)
        XCTAssertEqual(realLog, refLog, file: file, line: line)
        XCTAssertEqual(realBlocks.value - rb, refBlocks.value - fb, file: file, line: line)
        XCTAssertEqual(router.isSwiping, reference.isSwiping, file: file, line: line)
        XCTAssertEqual(router.isSwipeBlocked, reference.isSwipeBlocked, file: file, line: line)
    }

    func queryPerform(_ command: String, event: LoomInputEvent?, file: StaticString = #filePath, line: UInt = #line) {
        realLog.removeAll()
        refLog.removeAll()
        let real = router.perform(shortcut: command, event: event)
        let ref = reference.perform(shortcut: command, event: event)
        XCTAssertEqual(result(real), result(ref), file: file, line: line)
        XCTAssertEqual(realLog, refLog, file: file, line: line)
    }

    func queryResponders(_ event: LoomInputEvent?, file: StaticString = #filePath, line: UInt = #line) {
        let real = router.responderTargets(for: event).map { $0().map(ObjectIdentifier.init) }
        let ref = reference.responderTargets(for: event).map { $0().map(ObjectIdentifier.init) }
        XCTAssertEqual(real, ref, file: file, line: line)
    }

    func queryCopy(file: StaticString = #filePath, line: UInt = #line) {
        realLog.removeAll()
        refLog.removeAll()
        let real = router.copy
        let ref = reference.copy
        XCTAssertEqual(real == nil, ref == nil, file: file, line: line)
        real?()
        ref?()
        XCTAssertEqual(realLog, refLog, file: file, line: line)
    }

    func compareState(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(router.isSwiping, reference.isSwiping, file: file, line: line)
        XCTAssertEqual(router.isSwipeBlocked, reference.isSwipeBlocked, file: file, line: line)
        queryCopy(file: file, line: line)
        queryResponders(nil, file: file, line: line)
    }
}

final class WindowRouterParityTests: XCTestCase {
    private let priorities: [HandlerPriority] = [.gesture, .low, .medium, .high, .modal, .supreme]
    private let results: [KeyHandlerResult] = [.invoked, .rejected, .invokeNext]
    private let keyCodes: [UInt16] = [0, 1, 2, 3, 8, 13, 36, 49, 53, 76, 99]
    private let modifiers: [LoomModifierFlags?] = [nil, [], [.shift], [.command], [.command, .shift], [.option], [.control]]
    private let eventModifiers: [LoomModifierFlags] = [[], [.shift], [.command], [.command, .shift], [.option], [.control], [.capsLock]]
    private let pointerKinds: [LoomEventKind] = [.moved, .primaryDown, .primaryDragged, .primaryUp, .secondaryDown, .scroll, .other]
    private let phases: [LoomEventPhase] = [[], .began, .changed, .ended, .cancelled, [.began, .changed]]

    func testRandomOperationsAndEventsMatchTheReferenceRule() {
        var seed: UInt64 = 0x5EED_1234_5678_9ABC
        func random(_ bound: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 32) % UInt64(bound))
        }
        let parity = RouterParity()
        let owners: [ParityOwner] = (0..<10).map { _ in ParityOwner() }
        let targets: [ParityTarget] = (0..<4).map { _ in ParityTarget() }
        let commands = ["cmd0", "cmd1", "cmd2", "", "z"]
        for step in 0..<6000 {
            if step % 5 == 0 {
                switch random(6) {
                case 0: parity.currentCommands = []
                case 1: parity.currentCommands = [commands[random(commands.count)]]
                case 2: parity.currentCommands = [commands[random(3)], commands[random(3)]]
                case 3: parity.currentCommands = [commands[random(3)], commands[random(3)], commands[random(3)]]
                case 4: parity.currentCommands = ["cmd0", "cmd0"]
                default: parity.currentCommands = [""]
                }
                parity.keyWindowResult = random(2) == 0
                parity.blocksSwipeResult = random(2) == 0
            }
            let owner = owners[random(owners.count)]
            switch random(15) {
            case 0, 1, 2:
                parity.setKey(keyCodes[random(keyCodes.count)], owner: owner, priority: priorities[random(priorities.count)],
                              modifiers: modifiers[random(modifiers.count)], result: results[random(results.count)])
            case 3:
                parity.removeKey(keyCodes[random(keyCodes.count)], owner: owner, modifiers: modifiers[random(modifiers.count)])
            case 4, 5:
                parity.setShortcut(commands[random(commands.count)], owner: owner, priority: priorities[random(priorities.count)],
                                   result: results[random(results.count)])
            case 6:
                parity.removeShortcut(commands[random(commands.count)], owner: owner)
            case 7, 8:
                parity.setPointer(pointerKinds[random(pointerKinds.count)], owner: owner, priority: priorities[random(priorities.count)],
                                  result: results[random(results.count)])
            case 9:
                parity.removePointer(pointerKinds[random(pointerKinds.count)], owner: owner)
            case 10:
                let ignored: Set<UInt16> = random(2) == 0 ? [] : Set([keyCodes[random(keyCodes.count)], keyCodes[random(keyCodes.count)]])
                parity.setResponder(owner: owner, priority: priorities[random(priorities.count)], ignoring: ignored,
                                    target: targets[random(targets.count)])
            case 11:
                parity.removeResponder(owner: owner)
            case 12:
                parity.setCopy(owner: owner)
            case 13:
                parity.removeAll(owner: random(3) == 0 ? nil : owner)
            default:
                if random(3) == 0 {
                    parity.abortSwipe()
                } else {
                    var temporary: ParityOwner? = ParityOwner()
                    let newOwner = temporary!
                    parity.track(owner: newOwner)
                    temporary = nil
                    _ = newOwner
                }
            }
            if random(7) == 0 {
                var temporary: ParityOwner? = ParityOwner()
                let newOwner = temporary!
                switch random(4) {
                case 0: parity.setKey(keyCodes[random(keyCodes.count)], owner: newOwner, priority: priorities[random(priorities.count)], modifiers: modifiers[random(modifiers.count)], result: results[random(results.count)])
                case 1: parity.setShortcut(commands[random(commands.count)], owner: newOwner, priority: priorities[random(priorities.count)], result: results[random(results.count)])
                case 2: parity.setPointer(pointerKinds[random(pointerKinds.count)], owner: newOwner, priority: priorities[random(priorities.count)], result: results[random(results.count)])
                default: parity.setCopy(owner: newOwner)
                }
                temporary = nil
                _ = newOwner
            }
            switch random(9) {
            case 0, 1, 2:
                let event = ParityEvent(random(3) == 0 ? .keyUp : .keyDown, key: keyCodes[random(keyCodes.count)],
                                        modifiers: eventModifiers[random(eventModifiers.count)])
                parity.queryKey(event)
            case 3:
                if random(2) == 0 { parity.track(owner: owner) } else { parity.abortSwipe() }
                parity.compareState()
            case 4, 5:
                let event = ParityEvent(pointerKinds[random(pointerKinds.count)], key: keyCodes[random(keyCodes.count)],
                                        modifiers: eventModifiers[random(eventModifiers.count)], phase: phases[random(phases.count)])
                parity.queryPointer(event)
            case 6:
                parity.queryPerform(commands[random(commands.count)], event: random(2) == 0 ? nil : ParityEvent(key: keyCodes[random(keyCodes.count)]))
            case 7:
                parity.queryResponders(random(2) == 0 ? nil : ParityEvent(key: keyCodes[random(keyCodes.count)], modifiers: eventModifiers[random(eventModifiers.count)]))
            default:
                parity.compareState()
            }
        }
    }

    func testEdgeCasesMatchTheReferenceRule() {
        let parity = RouterParity()
        let owner = ParityOwner(), other = ParityOwner(), target = ParityTarget()
        parity.queryKey(ParityEvent(key: 53))
        parity.queryPointer(ParityEvent(.moved))
        parity.queryPerform("save", event: nil)
        parity.queryResponders(nil)
        parity.queryCopy()
        parity.currentCommands = ["save", "save"]
        parity.keyWindowResult = true
        parity.blocksSwipeResult = true
        parity.setShortcut("save", owner: owner, priority: .low, result: .rejected)
        parity.setShortcut("save", owner: other, priority: .medium, result: .invoked)
        parity.setKey(36, owner: owner, priority: .high, modifiers: [.command], result: .invokeNext)
        parity.setKey(LoomWindowRouter.anyKey, owner: other, priority: .supreme, result: .rejected)
        parity.setResponder(owner: owner, priority: .high, ignoring: [36], target: target)
        parity.setPointer(.scroll, owner: owner, priority: .gesture, result: .rejected)
        parity.track(owner: owner)
        for key in [UInt16(36), 76, 53] {
            parity.queryKey(ParityEvent(key: key, modifiers: [.command]))
        }
        parity.queryPointer(ParityEvent(.scroll, phase: .began))
        parity.queryPointer(ParityEvent(.scroll, phase: .changed))
        parity.queryPointer(ParityEvent(.scroll, phase: .ended))
        parity.queryPerform("save", event: nil)
        parity.queryResponders(ParityEvent(key: 125, modifiers: .command))
        parity.queryCopy()
        func addTemporaryHandlers() {
            let temporary = ParityOwner()
            parity.setKey(1, owner: temporary, priority: .supreme, result: .invoked)
            parity.setCopy(owner: temporary)
        }
        addTemporaryHandlers()
        parity.compareState()
        parity.queryKey(ParityEvent(key: 1))
        parity.removeKey(36, owner: owner, modifiers: [.command])
        parity.removeShortcut("save", owner: owner)
        parity.removePointer(.scroll, owner: owner)
        parity.removeResponder(owner: owner)
        parity.removeAll(owner: other)
        parity.compareState()
    }
}
