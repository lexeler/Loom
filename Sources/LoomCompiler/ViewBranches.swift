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
    var names: Set<String> = []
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
        if !hidden.isEmpty, needsCheck(hidden, branch, scope) { _ = try branchViews(hidden, branch, scope) }
        return shown
    }

    private mutating func branchViews(_ body: [ViewAST], _ branch: ViewBranch, _ scope: Scope) throws -> [Int32] {
        guard !body.isEmpty, branchParameters[branch] == nil else { return try views(body, scope) }
        branchParameters[branch] = []
        let reads = ParameterReads()
        let out = try views(body, Scope(parent: scope, reads: reads))
        branchParameters[branch] = reads.names
        return out
    }

    private mutating func needsCheck(_ body: [ViewAST], _ branch: ViewBranch, _ scope: Scope) -> Bool {
        guard let parameters = branchParameters[branch] else { return true }
        var isNeeded = scope.slotsInScope?.hasUnexpandedSlot(in: body) == true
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
        var isFound = e.nameLocation.map { checkedNames.insert(SourcePlace(module: scope.module, offset: $0.offset)).inserted } ?? false
        for part in e.parts where readsUncheckedName(part, scope, &budget) { isFound = true }
        return isFound
    }
}
