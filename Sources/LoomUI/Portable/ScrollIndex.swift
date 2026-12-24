import LoomCore

struct LoomScrollIndex {
    private struct Found { weak var element: Element? }
    private var found: [String: Found] = [:]
    private var missing: Set<String> = []
    private var generation = -1

    mutating func reset() { generation = -1 }

    mutating func scroll(id: String, in runtime: LoomRuntime, committed: Bool) -> Element? {
        if generation != runtime.scrollTargetGeneration {
            found.removeAll(keepingCapacity: true)
            missing.removeAll(keepingCapacity: true)
            generation = runtime.scrollTargetGeneration
        } else if let known = found[id] {
            if let element = known.element, element.style.id == id { return element }
        } else if missing.contains(id) {
            return nil
        }
        var followsLayout = false
        func visit(_ element: Element) -> Element? {
            if element.kind == .scroll, element.style.id == id { return element }
            if element.kind == .fits { followsLayout = true }
            for child in element.children where element.hostsChosenAlternative(child) {
                if let scroll = visit(child) { return scroll }
            }
            return nil
        }
        let scroll = visit(runtime.root)
        if followsLayout { return scroll }
        if let scroll { found[id] = Found(element: scroll) } else if committed { missing.insert(id) }
        return scroll
    }
}
