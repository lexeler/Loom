struct LoomMenuKeepOpenToken<Owner: AnyObject> {
    private weak var owner: Owner?

    mutating func arm(from candidates: [Owner], matching: (Owner) -> Bool) {
        if let match = candidates.last(where: matching) {
            owner = match
        }
    }

    mutating func consume(for candidate: Owner) -> Bool {
        guard let owner, owner === candidate else { return false }
        self.owner = nil
        return true
    }
}

enum LoomMenuEventPolicy {
    enum AppearMode: Equatable {
        case click
        case hover
    }

    enum EventKind: Equatable {
        case keyDown(UInt16)
        case leftMouseDown
        case rightMouseDown
        case otherMouseDown
        case leftMouseUp
        case rightMouseUp
        case mouseMoved
        case mouseEntered
        case mouseExited
        case scrollWheel
        case other
    }

    struct OutsideClickMonitorDecision: Equatable {
        let swallows: Bool
        let removesMonitor: Bool
    }

    enum Action: Equatable {
        case passThrough
        case swallow
        case handleKeyDown(swallowIfUnhandled: Bool)
        case consumeOutsideDrag
        case closeAll(swallow: Bool)
        case closeAllAsync
        case closeUnanimated(swallow: Bool)
        case checkHover(swallow: Bool)
    }

    struct Context {
        var appearMode: AppearMode
        var consumeOutsideClick: Bool = false
        var blocksParentInput: Bool = false
        var usesWindowKeyboardRouting: Bool = false
        var inMenu: Bool = false
        var isSidePanel: Bool = false
        var isParentEvent: Bool = false
        var hasRoutedEvent: Bool = true
        var hasExpandedTopPanel: Bool = false
        var inExpandedTopPanel: Bool = false
        var isTopPanel: Bool = false
    }

    static func handsOffTopPanelInput(
        blocksParentInput: Bool,
        hasExpandedTopPanel: Bool,
        inExpandedTopPanel: Bool,
        fromParent: Bool,
        event: EventKind
    ) -> Bool {
        guard blocksParentInput, hasExpandedTopPanel else { return false }
        if inExpandedTopPanel { return true }
        guard fromParent else { return false }
        switch event {
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp:
            return true
        case let .keyDown(keyCode):
            return keyCode == 53
        default:
            return false
        }
    }

    static func outsideClickMonitor(
        sameButton: Bool,
        isDrag: Bool,
        isUp: Bool
    ) -> OutsideClickMonitorDecision {
        guard sameButton else { return .init(swallows: false, removesMonitor: false) }
        if isDrag { return .init(swallows: true, removesMonitor: false) }
        return .init(swallows: isUp, removesMonitor: true)
    }

    static func route(
        _ event: EventKind,
        context: Context,
        interacted: inout Bool,
        consumeKeepOpen: () -> Bool = { false }
    ) -> Action {
        if context.isSidePanel { return .passThrough }
        let blockedParentEvent = context.blocksParentInput && context.isParentEvent
        if context.hasRoutedEvent, handsOffTopPanelInput(
            blocksParentInput: context.blocksParentInput,
            hasExpandedTopPanel: context.hasExpandedTopPanel,
            inExpandedTopPanel: context.inExpandedTopPanel,
            fromParent: blockedParentEvent,
            event: event
        ) {
            return .passThrough
        }
        switch event {
        case .keyDown:
            guard (context.isParentEvent && !context.usesWindowKeyboardRouting) || context.inMenu else { return .passThrough }
            return .handleKeyDown(swallowIfUnhandled: blockedParentEvent)
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            if context.inMenu { return .passThrough }
            if context.consumeOutsideClick { return .consumeOutsideDrag }
            if context.appearMode == .click {
                if (event == .rightMouseDown && context.isParentEvent && !blockedParentEvent) || event == .otherMouseDown {
                    return .closeUnanimated(swallow: blockedParentEvent)
                }
                interacted = true
            } else {
                return .closeAll(swallow: blockedParentEvent)
            }
            return blockedParentEvent ? .swallow : .passThrough
        case .leftMouseUp, .rightMouseUp:
            if event == .leftMouseUp, context.hasRoutedEvent, context.isTopPanel {
                return consumeKeepOpen() ? .passThrough : .closeAllAsync
            }
            if event == .leftMouseUp { _ = consumeKeepOpen() }
            if context.inMenu { return .passThrough }
            guard context.appearMode == .click else { return blockedParentEvent ? .swallow : .passThrough }
            let was = interacted
            interacted = true
            if was { return .closeAll(swallow: blockedParentEvent) }
            return blockedParentEvent ? .swallow : .passThrough
        case .mouseMoved:
            if !context.inMenu, context.appearMode == .hover {
                return .checkHover(swallow: blockedParentEvent)
            }
            return blockedParentEvent ? .swallow : .passThrough
        case .mouseEntered, .mouseExited, .scrollWheel:
            return blockedParentEvent || event == .scrollWheel && context.isParentEvent && context.appearMode == .click ? .swallow : .passThrough
        case .other:
            return .passThrough
        }
    }
}
