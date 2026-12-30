import CLoomBridge
import LoomCore

struct LoomMenuKeepOpenToken<Owner: AnyObject> {
    private weak var owner: Owner?

    mutating func arm(from candidates: [Owner], matching: (Owner) -> Bool) {
        if let found = candidates.last(where: matching) { owner = found }
    }

    mutating func consume(for candidate: Owner) -> Bool {
        guard let owner, owner === candidate else { return false }
        self.owner = nil
        return true
    }
}

enum LoomMenuEventPolicy {
    struct EventKind: Equatable {
        let code: UInt32
        static func keyDown(_ key: UInt16) -> Self { Self(code: 65536 + UInt32(key)) }
        static let leftMouseDown = Self(code: 0), rightMouseDown = Self(code: 1), otherMouseDown = Self(code: 2)
        static let leftMouseUp = Self(code: 3), rightMouseUp = Self(code: 4)
        static let mouseMoved = Self(code: 5), mouseEntered = Self(code: 6), mouseExited = Self(code: 7)
        static let scrollWheel = Self(code: 8), other = Self(code: 9)
    }

    struct OutsideClickMonitorDecision: Equatable {
        let swallows: Bool, removesMonitor: Bool
    }

    enum Action: Equatable {
        case passThrough, swallow, pick, handleKeyDown(swallowIfUnhandled: Bool), consumeOutsideDrag
        case closeAll(swallow: Bool), closeAllAsync, closeUnanimated(swallow: Bool), checkHover(swallow: Bool)
    }

    typealias Context = LoomMenuContext

    static func outsideClickMonitor(sameButton: Bool, isDrag: Bool, isUp: Bool) -> OutsideClickMonitorDecision {
        let flags = loom_menu_monitor(sameButton, isDrag, isUp)
        return .init(swallows: flags & 1 != 0, removesMonitor: flags & 2 != 0)
    }

    static func route(_ event: EventKind, stack: UInt64 = 0, context: Context, interacted: inout Bool, wake: (Double) -> Void = { _ in }, consumeKeepOpen: () -> Bool = { false }) -> Action {
        let r = loom_menu_route(stack, event.code, context, interacted)
        wake(r.wake)
        interacted = r.interacted
        if r.consumeToken, consumeKeepOpen(), r.action == 5 { return .passThrough }
        switch r.action {
        case 1: return .swallow
        case 2: return .handleKeyDown(swallowIfUnhandled: r.swallow)
        case 3: return .consumeOutsideDrag
        case 4: return .closeAll(swallow: r.swallow)
        case 5: return .closeAllAsync
        case 6: return .closeUnanimated(swallow: r.swallow)
        case 7: return .checkHover(swallow: r.swallow)
        case 8: return .pick
        default: return .passThrough
        }
    }
}
