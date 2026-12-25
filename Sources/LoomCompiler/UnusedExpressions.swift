import LoomCore

extension Document {
    package func withoutUnusedExpressions() -> Document {
        var usedExpressions = [Bool](repeating: false, count: exprs.count)
        var usedActions = [Bool](repeating: false, count: actions.count)
        var expressionQueue: [Int32] = [], actionQueue: [Int32] = []
        func use(_ index: Int32) -> Int32 {
            if index >= 0, !usedExpressions[Int(index)] {
                usedExpressions[Int(index)] = true
                expressionQueue.append(index)
            }
            return index
        }
        func useAction(_ index: Int32) -> Int32 {
            if index >= 0, !usedActions[Int(index)] {
                usedActions[Int(index)] = true
                actionQueue.append(index)
            }
            return index
        }
        for node in nodes { for prop in node.props { _ = prop.value.renumbered(use, useAction) } }
        for source in sources { for argument in source.args { _ = use(argument) } }
        for handler in handlers { _ = useAction(handler.action) }
        for index in actions.indices where actions[index].ops.contains(where: \.emits) { _ = useAction(Int32(index)) }
        while let index = actionQueue.popLast() { for op in actions[Int(index)].ops { _ = op.renumbered(use, useAction) } }
        while let index = expressionQueue.popLast() { for instruction in exprs[Int(index)].code { _ = instruction.renumbered(use) } }
        guard usedExpressions.contains(false) || usedActions.contains(false) else { return self }

        let expressionPlaces = Document.places(usedExpressions), actionPlaces = Document.places(usedActions)
        func place(_ index: Int32) -> Int32 { index < 0 ? index : expressionPlaces[Int(index)] }
        func actionPlace(_ index: Int32) -> Int32 { index < 0 ? index : actionPlaces[Int(index)] }
        var nodes = nodes, sources = sources, handlers = handlers
        for index in nodes.indices {
            for prop in nodes[index].props.indices {
                nodes[index].props[prop].value = nodes[index].props[prop].value.renumbered(place, actionPlace)
            }
        }
        for index in sources.indices { sources[index].args = sources[index].args.map(place) }
        for index in handlers.indices { handlers[index].action = actionPlace(handlers[index].action) }
        return Document(
            title: title, state: state,
            exprs: exprs.indices.filter { usedExpressions[$0] }.map { index in Expr(code: exprs[index].code.map { $0.renumbered(place) }) },
            actions: actions.indices.filter { usedActions[$0] }.map { index in
                Action(ops: actions[index].ops.map { $0.renumbered(place, actionPlace) }, exclusive: actions[index].exclusive)
            },
            nodes: nodes, root: root, functions: functions, handlers: handlers, sources: sources, meta: meta, vectors: vectors
        )
    }

    private static func places(_ used: [Bool]) -> [Int32] {
        var next: Int32 = 0
        return used.map { isUsed in
            defer { if isUsed { next += 1 } }
            return next
        }
    }
}

private extension PropValue {
    func renumbered(_ expression: (Int32) -> Int32, _ action: (Int32) -> Int32) -> PropValue {
        switch self {
        case let .expr(index): return .expr(expression(index))
        case let .action(index): return .action(action(index))
        case .constant, .binding: return self
        }
    }
}

private extension Instr {
    func renumbered(_ expression: (Int32) -> Int32) -> Instr {
        switch self {
        case let .apply(index, count): return .apply(expression(index), count)
        case let .each(op, index, base): return .each(op, expression(index), base)
        case .push, .slot, .local, .field, .index, .unary, .binary, .jump, .jumpIfFalse, .shortCircuit, .call, .concat,
             .makeList, .makeRecord, .host, .frame, .store, .localField, .localIndex: return self
        }
    }
}

private extension ActionOp {
    var emits: Bool {
        switch self {
        case .emit: return true
        case let .animate(_, ops), let .timer(_, _, _, _, ops): return ops.contains(where: \.emits)
        case let .ifElse(_, then, otherwise): return then.contains(where: \.emits) || otherwise.contains(where: \.emits)
        default: return false
        }
    }

    func renumbered(_ expression: (Int32) -> Int32, _ action: (Int32) -> Int32) -> ActionOp {
        func all(_ ops: [ActionOp]) -> [ActionOp] { ops.map { $0.renumbered(expression, action) } }
        switch self {
        case let .set(slot, expr): return .set(slot: slot, expr: expression(expr))
        case let .append(slot, expr): return .append(slot: slot, expr: expression(expr))
        case let .remove(slot, index): return .remove(slot: slot, index: expression(index))
        case .toggle: return self
        case let .emit(name, args): return .emit(name: name, args: args.map(expression))
        case let .setField(slot, index, field, expr):
            return .setField(slot: slot, index: expression(index), field: field, expr: expression(expr))
        case let .animate(duration, ops): return .animate(duration: duration, ops: all(ops))
        case let .timer(kind, key, delay, target, ops):
            return .timer(kind: kind, key: key.map(expression), delay: expression(delay), target: target, ops: all(ops))
        case let .cancelTimer(expr): return .cancelTimer(expr: expression(expr))
        case let .ifElse(cond, then, otherwise): return .ifElse(cond: expression(cond), then: all(then), otherwise: all(otherwise))
        case let .host(function, args): return .host(function: function, args: args.map(expression))
        case let .bind(expr): return .bind(expr: expression(expr))
        case let .setLocal(index, expr): return .setLocal(index: index, expr: expression(expr))
        case let .setIndex(slot, index, expr): return .setIndex(slot: slot, index: expression(index), expr: expression(expr))
        case let .awaitHost(function, args, timeout, resultLocal, resume, catchLocal, onError):
            return .awaitHost(function: function, args: args.map(expression), timeout: expression(timeout), resultLocal: resultLocal,
                              resume: action(resume), catchLocal: catchLocal, onError: action(onError))
        case let .awaitGroup(race, branches, timeout, resultLocal, resume, catchLocal, onError):
            let branches = branches.map { LoomAwaitBranch(function: $0.function, args: $0.args.map(expression)) }
            return .awaitGroup(race: race, branches: branches, timeout: expression(timeout), resultLocal: resultLocal,
                               resume: action(resume), catchLocal: catchLocal, onError: action(onError))
        case let .jump(index): return .jump(action: action(index))
        }
    }
}
