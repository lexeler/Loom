import Foundation
import LoomCore

struct TextAction {
    weak var element: Element?
    let index: Int
    let action: HostedText.Action
    let frame: CGRect

    func isSame(as other: TextAction?) -> Bool { other.map { element != nil && $0.element === element && $0.index == index && $0.action.id == action.id } == true }
}

extension Screen {
    private func handler(of e: Element) -> (owner: Element, action: Int32)? {
        sequence(first: e, next: \.parent).lazy.compactMap { x in x.style.onTextAction.map { (x, $0) } }.first
    }

    func textActionHit(at p: CGPoint) -> TextAction? {
        guard runtime.document.uses(.onTextAction), let (e, local) = hit(p, { $0.kind == .text && !$0.style.disabled }), let hosted = type.hosted(e), !hosted.actions.isEmpty, handler(of: e) != nil else { return nil }
        let origin = hosted.origin(in: e)
        guard let (index, frame) = hosted.action(at: CGPoint(x: local.x - origin.x, y: local.y - origin.y)) else { return nil }
        return TextAction(element: e, index: index, action: hosted.actions[index], frame: frame.offsetBy(dx: origin.x, dy: origin.y))
    }

    func perform(_ phase: String, _ hit: TextAction) {
        guard let e = hit.element, let (owner, action) = handler(of: e) else { return }
        let sides = [hit.frame.minX, hit.frame.minY, hit.frame.width, hit.frame.height].map { Value.double(Double($0)) }
        runtime.perform(action: action, on: owner, arguments: [.string(phase), .string(hit.action.id), hit.action.payload] + sides, directInput: phase == "tap")
    }

    func hoverTextAction(at p: CGPoint?) {
        let now = p.flatMap(textActionHit), old = hoveredTextAction
        if let old, old.isSame(as: now) { return }
        hoveredTextAction = now
        if let old { perform("exit", old) }
        if let now { perform("enter", now) }
    }
}
