import LoomCore

enum AnimatedLayoutCheck {
    static let largeSubtree = 12

    static let name = "animated-layout"
    static let message = "An animated size, padding or spacing on a view with a large subtree: every frame lays out all of its views again and can drop frames. Animate .offset(x:y:), .scale(…) or .opacity(…) instead, they move the view without layout, or give the animated number to a small view (loom docs animation)"

    static func sites(_ document: Document) -> [LoomSourceSite] {
        guard let sites = document.symbols?.nodeSites, !document.nodes.isEmpty else { return [] }
        let animated = animatedSlots(document.actions)
        var found: [LoomSourceSite] = [], seen = Set<LoomSourceSite>()
        var sizes: [Int32: Int] = [:]
        for (index, node) in document.nodes.enumerated() {
            guard let site = sites[Int32(index)], site.line > 0, !isLibrary(site.file), animates(node, animated, document.exprs) else { continue }
            guard !node.kind.isTransparent, subtreeSize(Int32(index), document.nodes, &sizes) >= largeSubtree else { continue }
            guard node.prop(.clip) == nil, !changesContent(Int32(index), animated, document) else { continue }
            if seen.insert(site).inserted { found.append(site) }
        }
        return found
    }

    private static func isLibrary(_ file: String?) -> Bool {
        guard let file else { return false }
        return file == "prelude" || file.hasPrefix("prelude/") || file.hasPrefix("loom:")
    }

    private static func animatedSlots(_ actions: [Action]) -> SlotSet {
        var slots = SlotSet()
        func walk(_ ops: [ActionOp], _ inside: Bool) {
            for op in ops {
                if inside, let slot = op.writtenSlot { slots.insert(Int(slot)) }
                var nested = inside
                if case .animate = op { nested = true }
                for block in op.blocks { walk(block, nested) }
            }
        }
        for action in actions { walk(action.ops, false) }
        return slots
    }

    private static func isLayout(_ key: PropKey) -> Bool {
        switch key {
        case .spacing, .padding, .paddingH, .paddingV, .paddingTop, .paddingBottom, .paddingLeading, .paddingTrailing,
             .width, .height, .minWidth, .maxWidth, .minHeight, .maxHeight,
             .margin, .marginH, .marginV, .marginTop, .marginBottom, .marginLeading, .marginTrailing: return true
        default: return false
        }
    }

    private static func animates(_ node: Node, _ animated: SlotSet, _ exprs: [Expr]) -> Bool {
        if animated.isEmpty { return false }
        for prop in node.props where isLayout(prop.key) {
            guard case let .expr(index) = prop.value, exprs.indices.contains(Int(index)), exprs[Int(index)].deps.intersects(animated) else { continue }
            return true
        }
        return false
    }

    private static func subtreeSize(_ id: Int32, _ nodes: [Node], _ memo: inout [Int32: Int], depth: Int = 0) -> Int {
        guard depth < 128, nodes.indices.contains(Int(id)) else { return 0 }
        if let known = memo[id] { return known }
        var total = nodes[Int(id)].kind.isTransparent ? 0 : 1
        for child in nodes[Int(id)].children { total += subtreeSize(child, nodes, &memo, depth: depth + 1) }
        memo[id] = total
        return total
    }

    private static func changesContent(_ id: Int32, _ animated: SlotSet, _ document: Document, depth: Int = 0) -> Bool {
        guard depth < 128, document.nodes.indices.contains(Int(id)) else { return false }
        let node = document.nodes[Int(id)]
        if node.kind == .conditional || node.kind == .forEach {
            for prop in node.props {
                if case let .expr(index) = prop.value, document.exprs.indices.contains(Int(index)), document.exprs[Int(index)].deps.intersects(animated) { return true }
            }
        }
        for child in node.children where changesContent(child, animated, document, depth: depth + 1) { return true }
        return false
    }
}
