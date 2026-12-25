import Foundation
import LoomCore

public struct TextAction {
    public weak var element: Element?
    let index: Int
    let action: HostedText.Action
    let frame: CGRect

    func isSame(as other: TextAction?) -> Bool {
        LoomTextActionRules.isSameHit(element: element, index: index, id: action.id, other: other.map { ($0.element, $0.index, $0.action.id) })
    }
}

extension Screen {
    func textActionHit(at p: CGPoint) -> TextAction? {
        guard runtime.document.uses(.onTextAction), let (e, local) = hit(p, { $0.kind == .text && !$0.style.disabled }), let hosted = type.hosted(e), !hosted.actions.isEmpty, LoomTextActionRules.handler(of: e) != nil else { return nil }
        let origin = hosted.origin(in: e)
        guard let (index, frame) = hosted.action(at: CGPoint(x: local.x - origin.x, y: local.y - origin.y)) else { return nil }
        return TextAction(element: e, index: index, action: hosted.actions[index], frame: frame.offsetBy(dx: origin.x, dy: origin.y))
    }

    public func perform(_ phase: String, _ hit: TextAction) {
        LoomTextActionRules.perform(phase, element: hit.element, id: hit.action.id, payload: hit.action.payload, frame: hit.frame, in: runtime, directInput: phase == "tap")
    }

    func hoverTextAction(at p: CGPoint?) {
        guard let change = LoomTextActionRules.hoverTransition(from: hoveredTextAction, to: p.flatMap(textActionHit), isSame: { $0.isSame(as: $1) }) else { return }
        hoveredTextAction = change.enter
        if let old = change.exit { perform("exit", old) }
        if let now = change.enter { perform("enter", now) }
    }
}
