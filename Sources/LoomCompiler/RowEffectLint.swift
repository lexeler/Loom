import LoomCore

private enum RowEffect {
    case glass, backdrop, blur, contentShadow, animatedShader

    static func isPossible(_ key: PropKey) -> Bool {
        switch key {
        case .backdrop, .blur, .shadowStyle, .shader: return true
        default: return false
        }
    }

    init?(_ key: PropKey, _ value: Value) {
        switch key {
        case .backdrop:
            guard case let .record(fields) = value, fields["look"] != .string("baked") else { return nil }
            if fields["material"] == .string("glass") { self = .glass; return }
            guard fields["material"] == nil, let radius = fields["blur"]?.asFiniteDouble, radius > 0 else { return nil }
            self = .backdrop
        case .blur:
            guard let radius = value.asFiniteDouble, radius > 0 else { return nil }
            self = .blur
        case .shadowStyle:
            guard case let .record(fields) = value, fields["path"] == .bool(false) else { return nil }
            self = .contentShadow
        case .shader:
            guard case let .record(fields) = value, fields["animated"] == .bool(true) else { return nil }
            self = .animatedShader
        default: return nil
        }
    }

    var message: String {
        switch self {
        case .glass: return "glass in every row of a List: each visible row blurs what is behind it again on every frame of a scroll, so a long list can drop frames. Give the row a plain .background(.card), put one .glass around the list, or keep the look as a still picture with .glass(look: \"baked\")"
        case .backdrop: return "a backdrop in every row of a List: each visible row blurs what is behind it again on every frame of a scroll, so a long list can drop frames. Give the row a plain or half-transparent .background, or put one .backdrop behind the list"
        case .blur: return "blur in every row of a List: each visible row is blurred again on every frame of a scroll, so a long list can drop frames. .layerEffect(\"identity\", passes: [[\"blur\": 6]]) blurs a row once and keeps the picture, cut off at the edges of the row"
        case .contentShadow: return "shadow(path: false) in every row of a List: the shadow of each visible row is made from its picture again on every frame of a scroll, so a long list can drop frames. Without path: false the shadow follows the row's rounded rectangle and costs little"
        case .animatedShader: return "an animated shader in every row of a List: each visible row is drawn again on every frame, also while nothing scrolls, so the list can drop frames and uses the battery. Animate only the row that needs it, or leave out animated: true"
        }
    }
}

extension Codegen {
    func rowEffects(in rows: [Int32]) -> [(node: Int32, message: String)] {
        var found: [(node: Int32, message: String)] = [], pending = rows
        while let index = pending.popLast() {
            let node = nodes[Int(index)]
            guard isInEveryRow(node, at: index) else { continue }
            pending.append(contentsOf: node.children)
            for prop in node.props where RowEffect.isPossible(prop.key) {
                guard let value = knownValue(of: prop), let effect = RowEffect(prop.key, value) else { continue }
                found.append((index, effect.message))
            }
        }
        return found
    }

    mutating func warnAboutRowEffects(_ found: [(node: Int32, message: String)]) {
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

    private func isInEveryRow(_ node: Node, at index: Int32) -> Bool {
        if node.kind == .conditional || dynamicRepeatWarnings[index] != nil { return false }
        return !node.props.contains { prop in
            switch (prop.key, prop.value) {
            case let (.hidden, .constant(value)): return value.isTruthy
            case let (.opacity, .constant(value)): return value.asFiniteDouble == 0
            case (.hidden, _), (.opacity, _), (.sticky, _): return true
            default: return false
            }
        }
    }

    private func knownValue(of prop: Prop) -> Value? {
        switch prop.value {
        case let .constant(value): return value
        case let .expr(index):
            let code = exprs[Int(index)].code
            guard case let .makeRecord(literal)? = code.last, let values = knownOperands(code.dropLast()), values.count == literal.keys.count else { return nil }
            var known = LoomRecord()
            for (key, value) in zip(literal.keys, values) {
                if let value { known[key] = value } else if key == "look" || key == "material" { return nil }
            }
            return .record(known)
        default: return nil
        }
    }

    private func knownOperands(_ code: ArraySlice<Instr>) -> [Value?]? {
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
