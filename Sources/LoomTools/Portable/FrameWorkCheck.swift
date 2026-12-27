import LoomCore

enum FrameWorkCheck {
    static let name = "frame-work"
    static let message = "This sorts, filters or joins a list on every frame of a scroll, drag or animation, so frames drop once the list is long. Compute it once, in a state slot or a let that depends only on the data and not on the offset, or in a func of the data only, and use the result here (loom docs lists)"

    private static let builtins: Set<Builtin> = [.sort, .filterEq, .unique, .join]
    private static let eachOps: Set<EachOp> = [.filter, .sortBy, .groupBy]

    private struct Culprit { var site: LoomSourceSite? }

    static func sites(_ document: Document, source: String? = nil) -> [LoomSourceSite] {
        let exprs = document.exprs, symbols = document.symbols
        var scrolled = Set<Int32>()
        func mark(_ index: Int32, inside: Bool) {
            guard document.nodes.indices.contains(Int(index)), inside ? scrolled.insert(index).inserted : true else { return }
            let scrolls = [NodeKind.scroll, .list, .grid, .hscroll, .hlist].contains(document.nodes[Int(index)].kind)
            for child in document.nodes[Int(index)].children { mark(child, inside: inside || scrolls) }
        }
        mark(document.root, inside: false)
        var perFrame = SlotSet(), geometry: [Int] = [], handlerActions: [(action: Int32, node: Int32?)] = []
        for (index, node) in document.nodes.enumerated() {
            for prop in node.props {
                switch (prop.key, prop.value) {
                case let (.scrollBinding, .constant(value)): if case let .int(slot) = value { perFrame.insert(Int(slot)) }
                case let (.geometryBinding, .constant(value)): if case let .int(slot) = value, scrolled.contains(Int32(index)) { geometry.append(Int(slot)) }
                case let (.onScroll, .action(action)), let (.onDrag, .action(action)): handlerActions.append((action, Int32(index)))
                default: break
                }
            }
        }
        for handler in document.handlers where handler.name == "tick" { handlerActions.append((handler.action, nil)) }
        guard !handlerActions.isEmpty || !perFrame.isEmpty || !geometry.isEmpty else { return [] }
        for (action, _) in handlerActions {
            for op in topLevel(action, document) {
                if case let .set(slot, expr) = op, exprs.indices.contains(Int(expr)), exprs[Int(expr)].code.contains(where: isLocal) { perFrame.insert(Int(slot)) }
            }
        }

        var frameWritten = Set<Int32>()
        for (action, _) in handlerActions {
            for op in topLevel(action, document) { op.visit { if let slot = $0.writtenSlot { frameWritten.insert(slot) } } }
        }

        var memo: [Int32: Culprit?] = [:]
        func culprit(_ index: Int32, _ active: inout Set<Int32>) -> Culprit? {
            guard exprs.indices.contains(Int(index)) else { return nil }
            if let known = memo[index] { return known }
            guard active.insert(index).inserted else { return nil }
            defer { active.remove(index) }
            var found: Culprit?
            for instruction in exprs[Int(index)].code where found == nil {
                switch instruction {
                case let .call(builtin, _) where builtins.contains(builtin): found = Culprit(site: symbols?.exprs[index]?.site)
                case let .each(op, function, _):
                    if eachOps.contains(op) { found = Culprit(site: symbols?.exprs[function]?.site ?? symbols?.exprs[index]?.site) } else { found = culprit(function, &active) }
                case let .apply(function, _): found = culprit(function, &active)
                default: break
                }
            }
            memo[index] = .some(found)
            return found
        }
        func heavy(_ index: Int32) -> Culprit? {
            var active = Set<Int32>()
            return culprit(index, &active)
        }
        func dataCulprit(_ index: Int32, data params: [Bool], _ active: inout Set<Int32>) -> Culprit? {
            guard exprs.indices.contains(Int(index)), active.insert(index).inserted else { return nil }
            defer { active.remove(index) }
            let code = exprs[Int(index)].code
            func isData(_ position: Int) -> Bool {
                guard code.indices.contains(position) else { return false }
                switch code[position] {
                case let .slot(slot): return !frameWritten.contains(slot)
                case let .local(local): return params.indices.contains(Int(local)) && params[Int(local)]
                default: return false
                }
            }
            func atomic(_ position: Int) -> Bool {
                guard code.indices.contains(position) else { return false }
                switch code[position] {
                case .slot, .local, .push: return true
                default: return false
                }
            }
            for (position, instruction) in code.enumerated() {
                switch instruction {
                case let .call(builtin, argc) where builtins.contains(builtin):
                    let first = position - Int(argc)
                    if (first..<position).allSatisfy(atomic), isData(first) { return Culprit(site: symbols?.exprs[index]?.site) }
                case let .each(op, function, _):
                    if eachOps.contains(op) {
                        if isData(position - 1) { return Culprit(site: symbols?.exprs[function]?.site ?? symbols?.exprs[index]?.site) }
                    } else if let found = dataCulprit(function, data: [], &active) { return found }
                case let .apply(function, argc):
                    let first = position - Int(argc)
                    let flags = (first..<position).allSatisfy(atomic) ? (first..<position).map(isData) : [Bool](repeating: false, count: Int(argc))
                    if let found = dataCulprit(function, data: flags, &active) { return found }
                default: break
                }
            }
            return nil
        }
        func reads(_ expr: Expr) -> Bool {
            if expr.deps.intersects(perFrame) { return true }
            return expr.fieldDeps.contains { geometry.contains($0.slot) && ($0.name == "rootX" || $0.name == "rootY") }
        }

        var found: [LoomSourceSite] = [], seen = Set<LoomSourceSite>()
        func report(_ culprit: Culprit, fallback: LoomSourceSite?) {
            let site = [culprit.site, fallback].compactMap { $0 }.first { $0.line > 0 && !isLibrary($0.file) }
            if let site, seen.insert(site).inserted { found.append(site) }
        }
        var owners: [Int32: Int32] = [:]
        for (index, node) in document.nodes.enumerated() {
            for prop in node.props {
                switch prop.value {
                case let .expr(e), let .binding(e): if owners[e] == nil { owners[e] = Int32(index) }
                default: break
                }
            }
        }
        for (index, expr) in exprs.enumerated() {
            let e = Int32(index)
            guard let owner = owners[e], reads(expr), let culprit = heavy(e) else { continue }
            report(culprit, fallback: symbols?.nodeSites[owner])
        }
        for (action, node) in handlerActions {
            let fallback = node.flatMap { symbols?.nodeSites[$0] } ?? tickSite(source)
            for op in topLevel(action, document) {
                for e in op.expressions { var active = Set<Int32>(); if let culprit = dataCulprit(e, data: [], &active) { report(culprit, fallback: fallback) } }
            }
        }
        return found
    }

    private static func topLevel(_ action: Int32, _ document: Document) -> [ActionOp] {
        var out: [ActionOp] = [], visited = Set<Int32>(), queue = [action]
        while let next = queue.popLast() {
            guard document.actions.indices.contains(Int(next)), visited.insert(next).inserted else { continue }
            for op in document.actions[Int(next)].ops {
                out.append(op)
                if case let .jump(target) = op { queue.append(target) }
            }
        }
        return out
    }

    private static func isLocal(_ instruction: Instr) -> Bool {
        if case .local = instruction { return true }
        return false
    }

    private static func tickSite(_ source: String?) -> LoomSourceSite? {
        guard let source else { return nil }
        for (offset, line) in source.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            guard trimmed.hasPrefix("on tick") else { continue }
            let next = trimmed.dropFirst(7).first
            if next == nil || next == "(" || next == " " || next == "{" {
                return LoomSourceSite(file: nil, line: offset + 1, column: line.count - trimmed.count + 1)
            }
        }
        return nil
    }

    private static func isLibrary(_ file: String?) -> Bool {
        guard let file else { return false }
        return file == "prelude" || file.hasPrefix("prelude/") || file.hasPrefix("loom:")
    }
}
