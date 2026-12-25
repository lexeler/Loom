import Foundation

public final class LoomHoverHandler {
    public enum Cause {
        case move
        case content
    }

    private var hovered: HoveredElement
    private var lastPoint = CGPoint.zero

    public init(keepsElement: Bool = false) { hovered = HoveredElement(isKept: keepsElement) }

    public private(set) var element: Element? {
        get { hovered.element }
        set { hovered.element = newValue }
    }

    @discardableResult
    public func update(_ found: (element: Element, local: CGPoint)?, cause: Cause, leavingAt leave: (Element) -> CGPoint?,
                       perform: (Int32, Element, [Value]) -> Void, searchAgain: () -> Void) -> Bool {
        let next = found?.element
        var acted = false
        func send(_ hovering: Bool, to e: Element, at local: CGPoint?) {
            guard let action = e.style.onHover else { return }
            acted = true
            guard e.style.hoverPoint else { return perform(action, e, [.bool(hovering)]) }
            if let local { lastPoint = local }
            perform(action, e, [.bool(hovering), .double(Double(lastPoint.x)), .double(Double(lastPoint.y))])
        }
        guard element !== next else {
            if let found, found.element.style.hoverPoint, cause == .move || found.local != lastPoint { send(true, to: found.element, at: found.local) }
            return acted
        }
        guard let old = element, old.style.onHover != nil else {
            element = next
            if let found { send(true, to: found.element, at: found.local) }
            return acted
        }
        element = cause == .move ? next : nil
        send(false, to: old, at: leave(old))
        if cause == .content {
            if element == nil { searchAgain() }
        } else if let found {
            send(true, to: found.element, at: found.local)
        }
        return acted
    }
}
