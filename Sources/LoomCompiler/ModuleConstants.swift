import LoomCore

extension Codegen {
    mutating func evaluateConstantsBeforeFunctions() -> Bool {
        guard let modules, !modules.orderedConstants.isEmpty else { return false }
        for key in modules.orderedConstants {
            if let (expression, _) = modules.constants[key], namesFunction(expression, module: modules.origins[key] ?? 0, of: modules) { return false }
        }
        let before = self, unitsBefore = work.units
        do {
            for key in modules.orderedConstants { try evaluateConstant(key, of: modules) }
        } catch {
            self = before
            work.reset(to: unitsBefore)
            return false
        }
        discardExpressions()
        return true
    }

    mutating func evaluateConstantsAfterFunctions() throws -> Bool {
        guard let modules, !modules.orderedConstants.isEmpty else { return false }
        let functionsUseConstants = emittedModuleConstant
        var dataBudget = functionsUseConstants ? 0 : exprs.reduce(0) { $0 + $1.code.count }
        var changesFunctions = false
        for key in modules.orderedConstants {
            guard let expression = try evaluateConstant(key, of: modules), !changesFunctions else { continue }
            if case .literal = expression { continue }
            changesFunctions = functionsUseConstants || !Self.isLiteralData(expression, budget: &dataBudget)
        }
        return changesFunctions
    }

    @discardableResult
    private mutating func evaluateConstant(_ key: String, of modules: ModuleGraph) throws -> ExprAST? {
        guard let (expression, loc) = modules.constants[key] else { return nil }
        let module = modules.origins[key] ?? 0
        if let type = modules.constantTypes[key] {
            do {
                try validateType(type, loc)
                try requireType(expression, type, scope: Scope(parent: nil, module: module), loc: loc)
            } catch let error as CompileError {
                throw Self.located(error, in: module, of: modules)
            }
        }
        guard let value = try constant(expression, Scope(parent: nil, module: module)) else {
            throw Self.located(error(foldExceeded ? Codegen.foldBudgetMessage("module let \(key)") : "module let needs a constant initial value", loc), in: module, of: modules)
        }
        moduleValues[key] = value
        return expression
    }

    private func namesFunction(_ e: ExprAST, module: Int, of modules: ModuleGraph) -> Bool {
        switch e {
        case let .ident(name, _), let .binding(name, _), let .call(name, _, _):
            if isFunction(name) || isFunction(modules.symbol(name, module: module)) { return true }
        case .awaitCall:
            return true
        default:
            break
        }
        return e.parts.contains { namesFunction($0, module: module, of: modules) }
    }

    private func isFunction(_ name: String) -> Bool {
        pureDeclaration(name) != nil || file.actionFunctions[name] != nil || file.actionReadings[name] != nil
    }

    private static func isLiteralData(_ expression: ExprAST, budget: inout Int) -> Bool {
        switch expression {
        case .literal, .enumCase: return true
        case let .list(items):
            budget -= items.count
            return budget >= 0 && items.allSatisfy { isLiteralData($0, budget: &budget) }
        case let .record(fields):
            budget -= fields.count
            return budget >= 0 && fields.allSatisfy { isLiteralData($0.1, budget: &budget) }
        default: return false
        }
    }
}
