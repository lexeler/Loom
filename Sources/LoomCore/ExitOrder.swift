public enum LoomSinkOrder {
    public static func prefix(of id: String) -> String {
        guard let cut = id.lastIndex(where: { $0 == "_" || $0 == "-" }) else { return id }
        return String(id[..<cut])
    }

    public static func target(from current: Int, prefix: String, ownerID: (Int) -> String?) -> Int? {
        (0..<current).first { index in
            guard let id = ownerID(index) else { return false }
            return prefix.isEmpty || id.hasPrefix(prefix)
        }
    }
}

public extension LoomExitLifting {
    static func views(in block: Element, leavingBy side: LoomTransition.Side, isShown: (Element) -> Bool) -> [(element: Element, side: LoomTransition.Side)] {
        guard used, !side.isImmediate else { return [] }
        var found: [(element: Element, side: LoomTransition.Side)] = []
        func visit(_ parent: Element) {
            for child in parent.children {
                if let own = LoomTransition(child.style.transition).exit, own.lifts, own.blurRadius != nil, isShown(child) {
                    found.append((child, own))
                } else {
                    visit(child)
                }
            }
        }
        visit(block)
        return found
    }
}
