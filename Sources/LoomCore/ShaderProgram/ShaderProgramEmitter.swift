struct LoomShaderSyntax {
    let prefix, position, color, instance, surface, intType, intSuffix, intMin: String
    let splitsSwizzle: Bool
}

protocol LoomShaderTarget {
    var syntax: LoomShaderSyntax { get }
    var prelude: String { get }
    var postlude: String { get }
    var extraCallArguments: [String] { get }
    static func type(_ t: LoomShaderType) -> String
    func global(_ index: Int, type: LoomShaderType, values: String) -> String
    func entryHeader() -> String
    func functionHeader(_ index: Int, _ f: LoomShaderFunction) -> String
    func locals(_ f: LoomShaderFunction) -> String
    func zero(_ t: LoomShaderType) -> String
    func emptyResult(_ f: LoomShaderFunction) -> String
    func ret(_ value: String, isEntry: Bool) -> String
    func loopVar(_ counter: String) -> String
    func binary(_ op: LoomShaderBinary, _ a: String, _ b: String, rhsType: () -> LoomShaderType) -> String?
    func select(_ c: String, _ a: String, _ b: String) -> String
    func construct(_ t: LoomShaderType, _ args: [String]) -> String
    func intrinsic(_ k: LoomShaderIntrinsic, _ a: [String]) -> String?
    func sample(_ tex: LoomShaderImage, _ uv: String, _ lod: String?) -> String
}

extension LoomShaderTarget {
    var extraCallArguments: [String] { [] }
    var prelude: String { "" }
    var postlude: String { "" }
    func emptyResult(_ f: LoomShaderFunction) -> String { zero(f.returns) }
    func construct(_ t: LoomShaderType, _ args: [String]) -> String { "\(Self.type(t))(\(args.joined(separator: ", ")))" }
}

struct LoomShaderEmitter<Target: LoomShaderTarget> {
    let program: LoomShaderProgram
    let target: Target
    var out = "", function: LoomShaderFunction?, functionIndex = 0, loopDepth = 0, temporaries = 0

    var isEntry: Bool { functionIndex == program.functions.count - 1 }

    static func float(_ v: Float) -> String {
        var s = "\(v)"
        if !s.contains(".") && !s.contains("e") { s += ".0" }
        return s + "f"
    }

    static func swizzle(_ c: [Int]) -> String { String(c.map { Array("xyzw")[$0] }) }
    static func count(of t: LoomShaderType) -> Int { t.isArray ? t.count : t.isMatrix ? t.columns : t.size }

    static func symbol(_ op: LoomShaderBinary) -> String {
        switch op {
        case .add: "+"; case .subtract: "-"; case .multiply: "*"; case .divide: "/"; case .remainder: "%"
        case .less: "<"; case .lessEqual: "<="; case .greater: ">"; case .greaterEqual: ">="; case .equal: "=="; case .notEqual: "!="
        case .and: "&&"; case .or: "||"; case .bitAnd: "&"; case .bitOr: "|"; case .bitXor: "^"; case .shiftLeft: "<<"; case .shiftRight: ">>"
        }
    }

    mutating func module() -> String {
        out = target.prelude
        for (i, t) in program.globals.enumerated() {
            out += target.global(i, type: t, values: program.globalValues[i].map { expr($0) }.joined(separator: ", "))
        }
        for (i, f) in program.functions.enumerated() {
            (function, functionIndex) = (f, i)
            out += (isEntry ? target.entryHeader() : target.functionHeader(i, f)) + target.locals(f)
            block(f.body, indent: 1)
            out += "    " + target.ret(target.zero(f.returns), isEntry: isEntry) + "\n}\n"
        }
        return out + target.postlude
    }

    mutating func block(_ body: [LoomShaderStmt], indent: Int) { for s in body { stmt(s, indent: indent) } }

    mutating func stmt(_ s: LoomShaderStmt, indent: Int) {
        let pad = String(repeating: "    ", count: indent), syn = target.syntax
        switch s {
        case let .assign(slot, path, e):
            var name = "v\(slot)", t = function!.locals[slot], lanes: [Int]?
            for step in path {
                switch step {
                case let .swizzle(c):
                    if syn.splitsSwizzle, c.count > 1 { lanes = c } else { name += "." + Self.swizzle(c) }
                case let .index(i):
                    name += "[\(index(i, count: Self.count(of: t)))]"
                    t = t.element
                }
            }
            if let lanes {
                temporaries += 1
                let tmp = "lt\(temporaries)"
                out += "\(pad){\n\(pad)    let \(tmp) = \(expr(e));\n"
                for (j, c) in lanes.enumerated() { out += "\(pad)    \(name).\(Self.swizzle([c])) = \(tmp).\(Self.swizzle([j]));\n" }
                out += "\(pad)}\n"
            } else {
                out += "\(pad)\(name) = \(expr(e));\n"
            }
        case let .branch(c, a, b):
            out += "\(pad)if (\(expr(c))) {\n"
            block(a, indent: indent + 1)
            if !b.isEmpty { out += "\(pad)} else {\n"; block(b, indent: indent + 1) }
            out += "\(pad)}\n"
        case let .loop(slot, start, count, step, body):
            let k = "lk\(loopDepth)", i = syn.intSuffix
            out += "\(pad)for (\(target.loopVar(k)); \(k) < \(count)\(i); \(k)++) {\n\(pad)    v\(slot) = \(Target.type(function!.locals[slot]))(\(start)\(i) + \(k) * \(step)\(i));\n"
            loopDepth += 1
            block(body, indent: indent + 1)
            loopDepth -= 1
            out += "\(pad)}\n"
        case let .result(e): out += pad + target.ret(e.map { expr($0) } ?? target.emptyResult(function!), isEntry: isEntry) + "\n"
        case .exit: out += "\(pad)break;\n"
        case .skip: out += "\(pad)continue;\n"
        }
    }

    func index(_ i: LoomShaderExpr, count: Int) -> String {
        switch i {
        case let .int(v) where v >= 0 && Int(v) < count: "\(v)"
        case let .uint(v) where Int(v) < count: "\(v)"
        default: "clamp(\(target.syntax.intType)(\(expr(i))), 0\(target.syntax.intSuffix), \(count - 1)\(target.syntax.intSuffix))"
        }
    }

    func typeOf(_ e: LoomShaderExpr) -> LoomShaderType {
        (try? program.type(of: e, in: function, function: functionIndex)) ?? .float
    }

    func input(_ i: LoomShaderInput) -> String {
        let s = target.syntax
        switch i {
        case .position: return s.position
        case .color: return s.color
        case .size: return "u.size"
        case .time: return "u.time"
        case .scale: return "u.scale"
        case .targetSize: return "u.targetSize"
        case .instanceUV: return "\(s.instance)uv"
        case .instanceCellUV: return "\(s.instance)cellUV"
        case .instanceOpacity: return "\(s.instance)opacity"
        case .instanceCell: return "\(s.instance)cell"
        case .instanceIndex: return "\(s.instance)index"
        case .instanceArgs: return "\(s.instance)args"
        case .instanceCellRect: return "\(s.instance)cellRect"
        case .instanceCellBox: return "\(s.instance)cellBox"
        case .surfaceWorld: return "\(s.surface)world"
        case .surfaceNormal: return "\(s.surface)normal"
        case .surfaceColor: return "\(s.surface)color"
        case .surfaceView: return "\(s.surface)view"
        case .surfaceScreen: return "\(s.surface)screen"
        case .surfaceLocal: return "\(s.surface)local"
        case .surfaceLocalNormal: return "\(s.surface)localNormal"
        case .surfaceLocalView: return "\(s.surface)localView"
        case .surfaceModel: return "\(s.surface)model"
        case .camera: return "u.camera"
        case .light: return "u.light"
        case .viewport: return "u.viewport"
        }
    }

    func expr(_ e: LoomShaderExpr) -> String {
        let s = target.syntax
        switch e {
        case let .float(v): return Self.float(v)
        case let .int(v): return v == Int32.min ? s.intMin : "\(v)\(s.intSuffix)"
        case let .uint(v): return "\(v)u"
        case let .bool(v): return v ? "true" : "false"
        case let .local(slot): return "v\(slot)"
        case let .global(i): return "\(s.prefix)g\(i)"
        case let .input(i): return input(i)
        case let .argument(i): return "u.args[\(index(i, count: 8))]"
        case let .unary(op, a):
            return op == .negate ? "(-\(expr(a)))" : op == .not ? "(!\(expr(a)))" : "(~\(expr(a)))"
        case let .binary(op, a, b):
            let lhs = expr(a), rhs = expr(b)
            return target.binary(op, lhs, rhs, rhsType: { typeOf(b) }) ?? "(\(lhs) \(Self.symbol(op)) \(rhs))"
        case let .select(c, a, b): return target.select(expr(c), expr(a), expr(b))
        case let .call(f, args): return "\(s.prefix)f\(f)(\((args.map { expr($0) } + target.extraCallArguments).joined(separator: ", ")))"
        case let .intrinsic(k, args):
            let a = args.map { expr($0) }
            if let special = target.intrinsic(k, a) { return special }
            return k == .mod ? "(\(a[0]) - \(a[1]) * floor(\(a[0]) / \(a[1])))" : "\(k.name)(\(a.joined(separator: ", ")))"
        case let .construct(t, args): return target.construct(t, args.map { expr($0) })
        case let .convert(scalar, a): return "\(Target.type(typeOf(a).with(scalar)))(\(expr(a)))"
        case let .swizzle(a, c): return "\(expr(a)).\(Self.swizzle(c))"
        case let .index(a, i): return "\(expr(a))[\(index(i, count: Self.count(of: typeOf(a))))]"
        case let .sample(tex, uv, lod): return target.sample(tex, expr(uv), lod.map { expr($0) })
        }
    }
}
