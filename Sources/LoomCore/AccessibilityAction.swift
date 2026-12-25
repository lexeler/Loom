package struct LoomAccessibilityAction {
    package let name: String
    package let handler: () -> Bool

    package init(name: String, handler: @escaping () -> Bool) {
        self.name = name
        self.handler = handler
    }
}

public struct LoomNamedAction: Equatable {
    public let name: String
    public let index: Int
    public let action: Int32

    public init(name: String, index: Int, action: Int32) {
        self.name = name
        self.index = index
        self.action = action
    }

    public static func offered(by e: Element) -> [LoomNamedAction] {
        guard let action = e.style.onAccessibilityAction, !e.style.disabled else { return [] }
        return names(of: e).enumerated().compactMap { index, name in
            name.isEmpty ? nil : LoomNamedAction(name: name, index: index, action: action)
        }
    }

    public func isOffered(by e: Element) -> Bool {
        guard !e.style.disabled, !e.style.hidden, e.style.onAccessibilityAction == action else { return false }
        let names = Self.names(of: e)
        return names.indices.contains(index) && names[index] == name
    }

    private static func names(of e: Element) -> [String] {
        let names = e.style.accessibilityActions
        return names.isEmpty ? [e.style.accessibilityAction] : names
    }
}

public extension Element {
    var takesSliderSteps: Bool { kind == .slider && !style.disabled && isInteractive }
    func takesAccessibilityActions(interactive: Bool, trust: LoomTrust, link: Bool, hasAdjustables: Bool) -> (press: Bool, adjust: Bool, edit: Bool) {
        let steps = takesSliderSteps || kind == .stepSlider && interactive
        return ((trust == .app && style.onAccessibilityPress != nil || link) ? !style.disabled : interactive, steps || hasAdjustables && style.onAccessibilityAdjust != nil && !style.disabled, steps)
    }
}

public enum LoomSwipeAction {
    public static func offered(to e: Element) -> (row: Element, options: [LoomSwipeOptionFields])? {
        var row: Element? = e
        while let x = row, x.style.onReveal == nil { row = x.parent }
        guard let row, !row.style.disabled else { return nil }
        let named = LoomNamedAction.offered(by: e).map(\.name)
        return (row, options(of: row).filter { !$0.title.isEmpty && !named.contains($0.title) })
    }

    public static func action(for id: String, of row: Element) -> Int32? {
        guard !row.style.disabled, let action = row.style.onReveal, options(of: row).contains(where: { $0.id == id }) else { return nil }
        return action
    }

    private static func options(of row: Element) -> [LoomSwipeOptionFields] {
        guard case let .record(fields) = row.style.reveal, !LoomSwipeOptionLists.drags(fields) else { return [] }
        let lists = LoomSwipeOptionLists(fields)
        return LoomSwipeOptionFields.list(lists.leading) + LoomSwipeOptionFields.list(lists.trailing)
    }
}
