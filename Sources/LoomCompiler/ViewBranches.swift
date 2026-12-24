import LoomCore

struct SourcePlace: Hashable {
    let module: Int
    let offset: Int
}

struct ViewBranch: Hashable {
    let condition: SourcePlace
    let isElse: Bool
}

final class ParameterReads {
    private(set) var names: Set<String> = []
    private(set) var viewNames: Set<String> = []
    var readsViewName = false

    func note(_ name: String) {
        names.insert(name)
        if readsViewName { viewNames.insert(name) }
    }

    func noteLocal(_ name: String) {
        if readsViewName { viewNames.insert(name) }
    }

    func noteUnknownViewName() { viewNames.formUnion(names) }
}

struct BuiltBranches {
    struct NameUse: Hashable {
        let branch: ViewBranch
        let values: [String]
    }

    var parameters: [ViewBranch: Set<String>] = [:]
    var checkedNames: Set<SourcePlace> = []
    var open: [ParameterReads] = []
    var viewNames: [ViewBranch: [String]] = [:]
    var nameUses: Set<NameUse> = []
    var viewNameCount = 0
}

extension ExprAST {
    fileprivate var parts: [ExprAST] {
        switch self {
        case .literal, .enumCase, .ident, .binding: return []
        case let .list(items), let .interpolation(items), let .call(_, items, _): return items
        case let .awaitCall(_, arguments, timeout, _): return arguments + (timeout.map { [$0] } ?? [])
        case let .record(fields): return fields.map(\.1)
        case let .unary(_, x), let .field(x, _, _), let .lambda(_, x, _): return [x]
        case let .binary(_, a, b), let .index(a, b): return [a, b]
        case let .ternary(a, b, c): return [a, b, c]
        }
    }

    fileprivate var nameLocation: Location? {
        switch self {
        case let .ident(_, loc), let .binding(_, loc), let .call(_, _, loc), let .lambda(_, _, loc), let .awaitCall(_, _, _, loc): return loc
        case let .field(_, _, loc): return loc
        default: return nil
        }
    }

    var containsLambda: Bool {
        switch self {
        case .lambda: return true
        case .literal, .enumCase, .ident, .binding: return false
        case let .unary(_, x), let .field(x, _, _): return x.containsLambda
        case let .binary(_, a, b), let .index(a, b): return a.containsLambda || b.containsLambda
        default: return parts.contains(where: \.containsLambda)
        }
    }
}

extension Codegen {
    private static let argumentWalkLimit = 1024

    mutating func shownViews(_ value: Value, _ cond: ExprAST, _ then: [ViewAST], _ otherwise: [ViewAST]?, _ scope: Scope) throws -> [Int32]? {
        guard let location = Self.location(of: cond) else { return nil }
        let place = SourcePlace(module: scope.module, offset: location.offset)
        let showsElse = !value.isTruthy
        let hidden = showsElse ? then : otherwise ?? []
        let shown = try branchViews(showsElse ? otherwise ?? [] : then, ViewBranch(condition: place, isElse: showsElse), scope)
        let branch = ViewBranch(condition: place, isElse: !showsElse)
        if !hidden.isEmpty, needsCheck(hidden, branch, scope) {
            _ = try branchViews(hidden, branch, scope)
            noteNames(of: branch, scope)
        }
        noteNames(of: ViewBranch(condition: place, isElse: showsElse), scope)
        return shown
    }

    private mutating func branchViews(_ body: [ViewAST], _ branch: ViewBranch, _ scope: Scope) throws -> [Int32] {
        guard !body.isEmpty, branches.parameters[branch] == nil else { return try views(body, scope) }
        branches.parameters[branch] = []
        let reads = ParameterReads()
        branches.open.append(reads)
        defer { branches.open.removeLast() }
        let out = try views(body, Scope(parent: scope, reads: reads))
        branches.parameters[branch] = reads.names
        if !reads.viewNames.isEmpty { branches.viewNames[branch] = reads.viewNames.sorted() }
        return out
    }

    private mutating func needsCheck(_ body: [ViewAST], _ branch: ViewBranch, _ scope: Scope) -> Bool {
        guard let parameters = branches.parameters[branch] else { return true }
        var isNeeded = scope.slotsInScope?.hasUnexpandedSlot(in: body, work) == true || hasNewName(branch, scope)
        var budget = Self.argumentWalkLimit
        for name in parameters {
            if let (argument, origin) = scope.lookupParam(name), readsUncheckedName(argument, origin, &budget) { isNeeded = true }
        }
        return isNeeded
    }

    private mutating func readsUncheckedName(_ e: ExprAST, _ scope: Scope, _ budget: inout Int) -> Bool {
        budget -= 1
        guard budget >= 0 else { return true }
        switch e {
        case let .ident(name, _), let .binding(name, _):
            if let (argument, origin) = scope.lookupParam(name) { return readsUncheckedName(argument, origin, &budget) }
        default:
            break
        }
        var isFound = e.nameLocation.map { branches.checkedNames.insert(SourcePlace(module: scope.module, offset: $0.offset)).inserted } ?? false
        for part in e.parts where readsUncheckedName(part, scope, &budget) { isFound = true }
        return isFound
    }

    mutating func noteViewName(_ m: Modifier, _ scope: Scope) {
        guard m.name == "id" || m.name == "accessibility" else { return }
        for argument in m.args where m.name == "id" || argument.label == "role" {
            if case let .expr(e) = argument.value { noteViewName(e, scope) }
        }
    }

    mutating func noteViewNames(ofCopied component: ComponentAST, _ scope: Scope) {
        for (name, _) in component.params { noteViewName(.ident(name, component.loc), scope) }
    }

    private mutating func noteViewName(_ e: ExprAST, _ scope: Scope) {
        branches.viewNameCount += 1
        followViewName(e, scope)
    }

    private func followViewName(_ e: ExprAST, _ scope: Scope) {
        guard !branches.open.isEmpty else { return }
        for reads in branches.open { reads.readsViewName = true }
        defer { for reads in branches.open { reads.readsViewName = false } }
        var budget = Self.argumentWalkLimit
        func follow(_ e: ExprAST, _ scope: Scope) {
            budget -= 1
            guard budget >= 0 else { return }
            if case let .ident(name, _) = e {
                let found = scope.lookupReference(name)
                if let (value, origin) = scope.lookupLet(name) {
                    follow(value, origin)
                } else if case let .parameter(argument, origin, _) = found {
                    follow(argument, origin)
                }
            }
            for part in e.parts { follow(part, scope) }
        }
        follow(e, scope)
        work.add(Self.argumentWalkLimit - max(0, budget) + branches.open.count)
        if budget < 0 { for reads in branches.open { reads.noteUnknownViewName() } }
    }

    private mutating func hasNewName(_ branch: ViewBranch, _ scope: Scope) -> Bool {
        guard let parameters = branches.viewNames[branch] else { return false }
        for name in parameters { noteViewName(.ident(name, Location(line: 0, column: 0)), scope) }
        guard let use = nameUse(of: branch, scope) else { return true }
        return !branches.nameUses.contains(use)
    }

    private mutating func noteNames(of branch: ViewBranch, _ scope: Scope) {
        if let use = nameUse(of: branch, scope) { branches.nameUses.insert(use) }
    }

    private func nameUse(of branch: ViewBranch, _ scope: Scope) -> BuiltBranches.NameUse? {
        guard let parameters = branches.viewNames[branch] else { return nil }
        var values: [String] = []
        for name in parameters {
            guard let value = Self.fixedName(.ident(name, Location(line: 0, column: 0)), scope) else { return nil }
            values.append(value)
        }
        return BuiltBranches.NameUse(branch: branch, values: values)
    }

    private static func fixedName(_ e: ExprAST, _ scope: Scope) -> String? {
        var e = e, scope = scope
        for _ in 0..<argumentWalkLimit {
            switch e {
            case let .ident(name, _):
                guard let (argument, origin) = scope.lookupParam(name) else { return "name \(name)" }
                (e, scope) = (argument, origin)
            case let .literal(value): return "value \(value)"
            case let .enumCase(name, _): return "case \(name)"
            case let .field(base, field, _):
                guard let base = fixedName(base, scope), base.hasPrefix("name ") else { return nil }
                return base + "." + field
            default: return nil
            }
        }
        return nil
    }
}
