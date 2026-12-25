extension LoomShaderProgram {
    public func metalSource(name: String) -> String {
        var emitter = LoomShaderEmitter(program: self, target: LoomShaderMSL(kind: kind, name: name))
        return emitter.module()
    }
}

struct LoomShaderMSL: LoomShaderTarget {
    let kind: LoomShaderKind, name: String, syntax: LoomShaderSyntax

    init(kind: LoomShaderKind, name: String) {
        (self.kind, self.name) = (kind, name)
        syntax = LoomShaderSyntax(prefix: "ls_\(name)_", position: "position", color: "float4(color)", instance: "instance.", surface: "surface.", intType: "int", intSuffix: "", intMin: "(-2147483647 - 1)", splitsSwizzle: false)
    }

    var extraCallArguments: [String] { [handleArguments] }

    static func type(_ t: LoomShaderType) -> String {
        let base = t.scalar == .float ? "float" : t.scalar == .int ? "int" : t.scalar == .uint ? "uint" : "bool"
        return t.columns > 1 ? "\(base)\(t.columns)x\(t.size)" : t.size > 1 ? "\(base)\(t.size)" : base
    }

    var handles: String {
        switch kind {
        case .material: "constant LoomSceneUniforms &u, LoomShaderInputs inputs, LoomSurface surface"
        case .layer: "constant LoomUniforms &u, LoomShaderInputs inputs, LoomContent layer"
        case .instance: "constant LoomUniforms &u, LoomShaderInputs inputs, LoomInstance instance"
        case .place: "constant LoomUniforms &u, LoomInstance instance"
        default: "constant LoomUniforms &u, LoomShaderInputs inputs"
        }
    }

    var handleArguments: String {
        switch kind {
        case .material: "u, inputs, surface"
        case .layer: "u, inputs, layer"
        case .instance: "u, inputs, instance"
        case .place: "u, instance"
        default: "u, inputs"
        }
    }

    func global(_ index: Int, type t: LoomShaderType, values: String) -> String {
        t.isArray ? "constant \(Self.type(t.element)) \(syntax.prefix)g\(index)[\(t.count)] = {\(values)};\n" : "constant \(Self.type(t)) \(syntax.prefix)g\(index) = \(values);\n"
    }

    func entryHeader() -> String { "LOOM_\(kind.macro)(\(name)) {\n" }

    func functionHeader(_ index: Int, _ f: LoomShaderFunction) -> String {
        let params = (0 ..< f.parameters).map { "\(Self.type(f.locals[$0])) v\($0)" } + [handles]
        return "static \(Self.type(f.returns)) \(syntax.prefix)f\(index)(\(params.joined(separator: ", "))) {\n"
    }

    func locals(_ f: LoomShaderFunction) -> String {
        (f.parameters ..< f.locals.count).map { slot in
            let t = f.locals[slot]
            return t.isArray ? "    \(Self.type(t.element)) v\(slot)[\(t.count)] = {};\n" : "    \(Self.type(t)) v\(slot) = \(zero(t));\n"
        }.joined()
    }

    func zero(_ t: LoomShaderType) -> String { t == .bool ? "false" : "\(Self.type(t))(0)" }
    func emptyResult(_ f: LoomShaderFunction) -> String { "0" }
    func ret(_ value: String, isEntry: Bool) -> String { isEntry && kind != .distortion && kind != .place ? "return half4(\(value));" : "return \(value);" }
    func loopVar(_ counter: String) -> String { "int \(counter) = 0" }
    func select(_ c: String, _ a: String, _ b: String) -> String { "(\(c) ? \(a) : \(b))" }

    func binary(_ op: LoomShaderBinary, _ a: String, _ b: String, rhsType: () -> LoomShaderType) -> String? {
        if op == .divide || op == .remainder {
            let t = rhsType()
            guard t.isInteger else { return nil }
            let ty = Self.type(t)
            return "(\(a) \(LoomShaderEmitter<Self>.symbol(op)) select(\(b), \(ty)(1), \(b) == \(ty)(0)))"
        }
        guard op == .shiftLeft || op == .shiftRight else { return nil }
        return "(\(a) \(LoomShaderEmitter<Self>.symbol(op)) (\(b) & \(Self.type(rhsType()))(31)))"
    }

    func intrinsic(_ k: LoomShaderIntrinsic, _ a: [String]) -> String? {
        k == .radians ? "(\(a[0]) * 0.017453292f)" : k == .degrees ? "(\(a[0]) * 57.29578f)" : nil
    }

    func sample(_ tex: LoomShaderImage, _ uv: String, _ lod: String?) -> String {
        switch tex {
        case .input0: lod.map { "float4(inputs.sample0(\(uv), \($0)))" } ?? "float4(inputs.sample0(\(uv)))"
        case .input1: lod.map { "float4(inputs.sample1(\(uv), \($0)))" } ?? "float4(inputs.sample1(\(uv)))"
        case .layer: "float4(layer.sample(\(uv)))"
        case .source: "float4(inputs.source(\(uv)))"
        }
    }
}
