import LoomCore

extension LoomShaderProgram {
    public var estimatedWork: Double {
        var costs: [Double] = []
        for index in functions.indices {
            let counter = ShaderCounter(program: self, index: index, costs: costs)
            costs.append(counter.sum(functions[index].body))
        }
        return (costs.last ?? 0) / 16
    }
}

private struct ShaderCounter {
    static let hard = 16.0

    let program: LoomShaderProgram
    let index: Int
    let costs: [Double]

    private func type(_ e: LoomShaderExpr) -> LoomShaderType { (try? program.type(of: e, in: program.functions[index], function: index)) ?? .float4 }
    private func size(_ e: LoomShaderExpr) -> Double { Double(type(e).components) }

    func sum(_ body: [LoomShaderStmt]) -> Double { body.reduce(0) { $0 + cost($1) } }

    private func cost(_ s: LoomShaderStmt) -> Double {
        switch s {
        case let .assign(_, path, e):
            let steps = path.reduce(0.0) { sum, step in if case let .index(i) = step { sum + cost(i) + 4 } else { sum } }
            return size(e) + cost(e) + steps
        case let .branch(c, yes, no): return 1 + cost(c) + sum(yes) + sum(no)
        case let .loop(_, _, count, _, body): return Double(count) * sum(body)
        case let .result(e): return e.map { size($0) + cost($0) } ?? 0
        case .exit, .skip: return 0
        }
    }

    private func isSteady(_ e: LoomShaderExpr) -> Bool {
        switch e {
        case .float, .int, .uint, .bool, .global: true
        case let .input(input): [.size, .time, .scale, .targetSize].contains(input)
        case .local, .call, .sample: false
        case let .argument(a), let .unary(_, a), let .convert(_, a), let .swizzle(a, _): isSteady(a)
        case let .binary(_, a, b), let .index(a, b): isSteady(a) && isSteady(b)
        case let .select(a, b, c): isSteady(a) && isSteady(b) && isSteady(c)
        case let .intrinsic(_, list), let .construct(_, list): list.allSatisfy(isSteady)
        }
    }

    private func cost(_ e: LoomShaderExpr) -> Double {
        guard !isSteady(e) else { return 0 }
        switch e {
        case .float, .int, .uint, .bool, .local, .global, .input: return 0
        case let .argument(i): return cost(i) + 5
        case let .unary(_, a), let .convert(_, a): return cost(a) + size(e)
        case let .swizzle(a, lanes): return cost(a) + (zip(lanes, lanes.dropFirst()).allSatisfy { $0 + 1 == $1 } ? 0 : Double(lanes.count))
        case let .index(a, i): return cost(a) + cost(i) + (isSteady(i) ? 0 : 4 * size(e) + 1)
        case let .binary(op, a, b):
            let (x, y) = (type(a), type(b))
            if op == .multiply, x.isMatrix || y.isMatrix, !x.isScalar, !y.isScalar { return cost(a) + cost(b) + size(e) * Double(x.isMatrix ? x.columns : x.size) }
            return cost(a) + cost(b) + size(e) * (op == .remainder || op == .divide && type(e).isInteger ? 4 : 1)
        case let .select(c, a, b): return cost(c) + cost(a) + cost(b) + size(e)
        case let .call(f, list): return list.reduce(costs[f] + size(e)) { $0 + cost($1) + size($1) }
        case let .construct(_, list): return list.reduce(size(e)) { $0 + cost($1) }
        case let .sample(_, place, level): return cost(place) + (level.map(cost) ?? 0) + 24 * 4
        case let .intrinsic(f, list): return list.reduce(cost(f, size(list[0]))) { $0 + cost($1) }
        }
    }

    private func cost(_ f: LoomShaderIntrinsic, _ n: Double) -> Double {
        switch f {
        case .exp, .exp2, .log, .log2, .sin, .cos, .tan, .asin, .acos, .atan, .sinh, .cosh, .tanh, .pow, .atan2: Self.hard * n
        case .length: n + 1
        case .distance, .normalize: 2 * n + 2
        case .fract, .rsqrt, .radians, .degrees: 2 * n
        case .fmod, .mod, .fwidth: 4 * n
        case .cross: 9
        case .reflect, .faceforward: 3 * n + 1
        case .refract: 4 * n + 8
        case .determinant: 3 * n
        default: n
        }
    }
}
