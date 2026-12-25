import LoomCore

extension Codegen {
    mutating func warnAtNodeSites(_ found: [(node: Int32, message: String)]) {
        guard !found.isEmpty else { return }
        let sites = Dictionary(recorder.nodeSites.map { ($0.node, $0.site) }, uniquingKeysWith: { $1 })
        var warned: Set<String> = []
        for (index, message) in found {
            var site = sites[index]
            var call = recorder.nodeCalls[Int(index)]
            var component = ""
            while site.map({ $0.file == "prelude" || $0.file?.hasPrefix("prelude/") == true }) ?? true, call >= 0 {
                let symbol = recorder.symbols.calls[Int(call)]
                (site, call, component) = (symbol.site, symbol.parent, symbol.name + " has ")
            }
            guard let site, warned.insert("\(site.description) \(component)\(message)").inserted else { continue }
            var warning = error(component + message, Location(line: site.line, column: site.column))
            warning.file = site.file == sourceID ? nil : site.file
            warnings.append(warning)
        }
    }

    func knownOperands(_ code: ArraySlice<Instr>) -> [Value?]? {
        var stack: [Value?] = []
        var joins: Set<Int> = []
        for (index, instruction) in code.enumerated() {
            if joins.contains(index), !stack.isEmpty { stack[stack.count - 1] = nil }
            let taken: Int
            switch instruction {
            case let .push(value):
                stack.append(value)
                continue
            case .slot, .local, .localField, .localIndex: taken = 0
            case .field, .unary: taken = 1
            case .index, .binary: taken = 2
            case let .call(_, count), let .host(_, count), let .apply(_, count): taken = Int(count)
            case let .concat(count), let .makeList(count): taken = Int(count)
            case let .makeRecord(literal): taken = literal.keys.count
            case let .jump(target), let .shortCircuit(_, target):
                guard stack.popLast() != nil else { return nil }
                joins.insert(Int(target))
                continue
            case .jumpIfFalse:
                guard stack.popLast() != nil else { return nil }
                continue
            case .each, .frame, .store: return nil
            }
            guard stack.count >= taken else { return nil }
            stack.removeLast(taken)
            stack.append(nil)
        }
        if joins.contains(code.count), !stack.isEmpty { stack[stack.count - 1] = nil }
        return stack
    }
}
