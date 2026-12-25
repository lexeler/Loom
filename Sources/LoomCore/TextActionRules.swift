import Foundation

public enum LoomTextActionRules {
    public static func handler(of element: Element) -> (owner: Element, action: Int32)? {
        var current: Element? = element
        while let candidate = current {
            if let action = candidate.style.onTextAction { return (candidate, action) }
            current = candidate.parent
        }
        return nil
    }
    public static func isSameHit(element: Element?, index: Int, id: String, other: (element: Element?, index: Int, id: String)?) -> Bool {
        guard let other, let element, other.element === element else { return false }
        return other.index == index && other.id == id
    }
    public static func firstHit<Items: Collection>(in items: Items, isArea: (Items.Element) -> Bool, hitFrame: (Int, Items.Element) -> CGRect?) -> (index: Int, frame: CGRect)? {
        for wantArea in [true, false] {
            for (index, item) in items.enumerated() where isArea(item) == wantArea {
                if let frame = hitFrame(index, item) { return (index, frame) }
            }
        }
        return nil
    }
    public static func arguments(phase: String, id: String, payload: Value, frame: CGRect) -> [Value] {
        [.string(phase), .string(id), payload, .double(Double(frame.minX)), .double(Double(frame.minY)), .double(Double(frame.width)), .double(Double(frame.height))]
    }
    @discardableResult
    public static func perform(_ phase: String, element: Element?, id: String, payload: Value, frame: CGRect, in runtime: LoomRuntime, directInput: Bool) -> Bool {
        guard let element, let (owner, action) = handler(of: element) else { return false }
        runtime.perform(action: action, on: owner, arguments: arguments(phase: phase, id: id, payload: payload, frame: frame), directInput: directInput)
        return true
    }
    public static func hoverTransition<Hit>(from old: Hit?, to now: Hit?, isSame: (Hit, Hit?) -> Bool) -> (exit: Hit?, enter: Hit?)? {
        if let old, isSame(old, now) { return nil }
        return old == nil && now == nil ? nil : (old, now)
    }
}
