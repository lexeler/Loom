extension LoomShaderProgram {
    public func wgslSource() -> String {
        var emitter = LoomShaderEmitter(program: self, target: LoomShaderWGSL(kind: kind))
        return emitter.module()
    }
}

struct LoomShaderWGSL: LoomShaderTarget {
    let kind: LoomShaderKind
    static let syntax = LoomShaderSyntax(prefix: "l", position: "loom_position", color: "loom_color", instance: "loom_instance.", surface: "loom_surface.", intType: "i32", intSuffix: "i", intMin: "i32(-2147483648)", splitsSwizzle: true)
    var syntax: LoomShaderSyntax { Self.syntax }
    var prelude: String { kind == .material ? Self.preludeScene : Self.prelude2D }
    var postlude: String { kind == .place ? Self.placeVertex : "" }

    static func type(_ t: LoomShaderType) -> String {
        let base = t.scalar == .float ? "f32" : t.scalar == .int ? "i32" : t.scalar == .uint ? "u32" : "bool"
        let shape = t.columns > 1 ? "mat\(t.columns)x\(t.size)<\(base)>" : t.size > 1 ? "vec\(t.size)<\(base)>" : base
        return t.count > 0 ? "array<\(shape), \(t.count)>" : shape
    }

    static let prelude2D = """
    diagnostic(off, derivative_uniformity);

    struct LoomUniforms {
        size: vec2<f32>,
        time: f32,
        scale: f32,
        args: array<vec4<f32>, 8>,
        contentScale: f32,
        sourceScale: f32,
        targetSize: vec2<f32>,
        origin: vec2<f32>,
        lodBias: vec2<f32>,
    }

    struct LoomInstance {
        uv: vec2<f32>,
        cellUV: vec2<f32>,
        opacity: f32,
        cell: f32,
        index: f32,
        args: vec4<f32>,
        cellRect: vec4<f32>,
        cellBox: vec4<f32>,
    }

    @group(0) @binding(0) var<uniform> u: LoomUniforms;
    @group(0) @binding(1) var loom_content: texture_2d<f32>;
    @group(0) @binding(2) var loom_first: texture_2d<f32>;
    @group(0) @binding(3) var loom_second: texture_2d<f32>;
    @group(0) @binding(4) var loom_source: texture_2d<f32>;
    @group(0) @binding(5) var loom_sampler0: sampler;
    @group(0) @binding(6) var loom_sampler1: sampler;
    @group(0) @binding(7) var loom_linear: sampler;

    var<private> loom_instance: LoomInstance;

    fn loom_pixel(t: texture_2d<f32>, p: vec2<f32>, scale: f32) -> vec4<f32> {
        let size = vec2<f32>(textureDimensions(t));
        let px = p * scale;
        let inside = px.x >= 0.0 && px.y >= 0.0 && px.x <= size.x && px.y <= size.y;
        return select(vec4<f32>(0.0), textureSampleLevel(t, loom_linear, px / max(size, vec2<f32>(1.0)), 0.0), inside);
    }

    struct LoomVertexOut {
        @builtin(position) position: vec4<f32>,
    }

    @vertex fn loom_vertex(@builtin(vertex_index) index: u32) -> LoomVertexOut {
        let corner = vec2<f32>(f32(index & 1u), f32(index >> 1u));
        let pixels = u.origin + corner * u.size * u.scale;
        let clip = pixels / max(u.targetSize, vec2<f32>(1.0)) * vec2<f32>(2.0, -2.0) + vec2<f32>(-1.0, 1.0);
        return LoomVertexOut(vec4<f32>(clip, 0.0, 1.0));
    }

    """

    static let preludeScene = """
    diagnostic(off, derivative_uniformity);

    struct LoomSceneUniforms {
        camera: vec4<f32>,
        light: vec4<f32>,
        viewport: vec2<f32>,
        time: f32,
        scale: f32,
        args: array<vec4<f32>, 8>,
    }

    struct LoomSurface {
        world: vec3<f32>,
        normal: vec3<f32>,
        color: vec4<f32>,
        view: vec3<f32>,
        screen: vec2<f32>,
        local: vec3<f32>,
        localNormal: vec3<f32>,
        localView: vec3<f32>,
        model: mat3x3<f32>,
    }

    @group(0) @binding(0) var<uniform> u: LoomSceneUniforms;
    @group(0) @binding(2) var loom_first: texture_2d<f32>;
    @group(0) @binding(3) var loom_second: texture_2d<f32>;
    @group(0) @binding(5) var loom_sampler0: sampler;
    @group(0) @binding(6) var loom_sampler1: sampler;

    var<private> loom_surface: LoomSurface;

    """

    static let placeVertex = """

    struct LoomPlaced {
        @builtin(position) position: vec4<f32>,
        @location(0) uv: vec2<f32>,
        @location(1) cellUV: vec2<f32>,
        @location(2) @interpolate(flat) misc: vec4<f32>,
        @location(3) @interpolate(flat) args: vec4<f32>,
        @location(4) @interpolate(flat) cellRect: vec4<f32>,
        @location(5) @interpolate(flat) cellBox: vec4<f32>,
    }

    @vertex fn loom_place(@builtin(vertex_index) vid: u32, @builtin(instance_index) iid: u32) -> LoomPlaced {
        loom_instance = LoomInstance(vec2<f32>(0.0), vec2<f32>(0.0), 1.0, 0.0, f32(iid), vec4<f32>(0.0), vec4<f32>(0.0, 0.0, 1.0, 1.0), vec4<f32>(0.0));
        let p = loom_place_body();
        let corner = vec2<f32>(f32(vid & 1u), f32(vid >> 1u));
        let side = select(0.0, p[0].z, p[3].x > 0.0 && p[0].z > 0.0);
        let local = (corner - vec2<f32>(0.5)) * side;
        let c = cos(p[0].w);
        let s = sin(p[0].w);
        let q = p[0].xy + vec2<f32>(local.x * c - local.y * s, local.x * s + local.y * c);
        let pixels = u.origin + q * u.scale;
        let clip = pixels / max(u.targetSize, vec2<f32>(1.0)) * vec2<f32>(2.0, -2.0) + vec2<f32>(-1.0, 1.0);
        return LoomPlaced(vec4<f32>(clip, 0.0, 1.0), corner, corner, vec4<f32>(clamp(p[3].x, 0.0, 1.0), p[3].y, f32(iid), 0.0), p[1], vec4<f32>(0.0, 0.0, 1.0, 1.0), p[2]);
    }

    """

    func global(_ index: Int, type t: LoomShaderType, values: String) -> String {
        t.isArray ? "var<private> lg\(index): \(Self.type(t)) = \(Self.type(t))(\(values));\n" : "const lg\(index): \(Self.type(t)) = \(values);\n"
    }

    func entryHeader() -> String {
        switch kind {
        case .material:
            "@fragment fn loom_fragment(@builtin(position) loom_frag: vec4<f32>, @location(0) world: vec3<f32>, @location(1) normal: vec3<f32>, @location(2) color: vec4<f32>, @location(3) local: vec3<f32>, @location(4) localNormal: vec3<f32>, @location(5) @interpolate(flat) localCamera: vec3<f32>, @location(6) @interpolate(flat) modelX: vec3<f32>, @location(7) @interpolate(flat) modelY: vec3<f32>, @location(8) @interpolate(flat) modelZ: vec3<f32>) -> @location(0) vec4<f32> {\n    loom_surface = LoomSurface(world, normalize(normal), color, normalize(u.camera.xyz - world), loom_frag.xy / max(u.viewport, vec2<f32>(1.0)), local, normalize(localNormal), normalize(localCamera - local), mat3x3<f32>(modelX, modelY, modelZ));\n"
        case .place: "fn loom_place_body() -> mat4x4<f32> {\n"
        case .instance:
            "@fragment fn loom_fragment(@builtin(position) loom_frag: vec4<f32>, @location(0) uv: vec2<f32>, @location(1) cellUV: vec2<f32>, @location(2) @interpolate(flat) misc: vec4<f32>, @location(3) @interpolate(flat) args: vec4<f32>, @location(4) @interpolate(flat) cellRect: vec4<f32>, @location(5) @interpolate(flat) cellBox: vec4<f32>) -> @location(0) vec4<f32> {\n    loom_instance = LoomInstance(uv, cellUV, misc.x, misc.y, misc.z, args, cellRect, cellBox);\n    let loom_position = (loom_frag.xy - u.origin) / u.scale;\n"
        default:
            "@fragment fn loom_fragment(@builtin(position) loom_frag: vec4<f32>) -> @location(0) vec4<f32> {\n    let loom_position = (loom_frag.xy - u.origin) / u.scale;\n" + (kind == .color ? "    let loom_color = loom_pixel(loom_content, loom_position, u.contentScale);\n" : "")
        }
    }

    func functionHeader(_ index: Int, _ f: LoomShaderFunction) -> String {
        let params = (0 ..< f.parameters).map { "p\($0): \(Self.type(f.locals[$0]))" }
        return "fn lf\(index)(\(params.joined(separator: ", "))) -> \(Self.type(f.returns)) {\n"
    }

    func locals(_ f: LoomShaderFunction) -> String {
        f.locals.indices.map { slot in
            slot < f.parameters ? "    var v\(slot): \(Self.type(f.locals[slot])) = p\(slot);\n" : "    var v\(slot): \(Self.type(f.locals[slot]));\n"
        }.joined()
    }

    func zero(_ t: LoomShaderType) -> String { "\(Self.type(t))()" }
    func ret(_ value: String, isEntry: Bool) -> String { isEntry && kind == .distortion ? "return loom_pixel(loom_content, \(value), u.contentScale);" : "return \(value);" }
    func loopVar(_ counter: String) -> String { "var \(counter): i32 = 0i" }
    func select(_ c: String, _ a: String, _ b: String) -> String { "select(\(b), \(a), \(c))" }

    func binary(_ op: LoomShaderBinary, _ a: String, _ b: String, rhsType: () -> LoomShaderType) -> String? {
        guard op == .shiftLeft || op == .shiftRight else { return nil }
        let t = rhsType()
        let amount = t.size > 1 ? "(vec\(t.size)<u32>(\(b)) & vec\(t.size)<u32>(31u))" : "(u32(\(b)) & 31u)"
        return "(\(a) \(LoomShaderEmitter<Self>.symbol(op)) \(amount))"
    }

    func construct(_ t: LoomShaderType, _ args: [String]) -> String {
        if t.isMatrix, args.count == 1 {
            let values = (0 ..< t.columns).flatMap { c in (0 ..< t.size).map { r in r == c ? args[0] : "0.0f" } }
            return "\(Self.type(t))(\(values.joined(separator: ", ")))"
        }
        return "\(Self.type(t))(\(args.joined(separator: ", ")))"
    }

    func intrinsic(_ k: LoomShaderIntrinsic, _ a: [String]) -> String? {
        switch k {
        case .rsqrt: "inverseSqrt(\(a[0]))"
        case .round: "(sign(\(a[0])) * floor(abs(\(a[0])) + 0.5f))"
        case .fmod: "(\(a[0]) - \(a[1]) * trunc(\(a[0]) / \(a[1])))"
        case .dfdx: "dpdx(\(a[0]))"
        case .dfdy: "dpdy(\(a[0]))"
        case .faceforward: "faceForward(\(a.joined(separator: ", ")))"
        default: nil
        }
    }

    func sample(_ tex: LoomShaderImage, _ uv: String, _ lod: String?) -> String {
        switch tex {
        case .input0: lod.map { "textureSampleLevel(loom_first, loom_sampler0, \(uv), \($0))" } ?? "textureSample(loom_first, loom_sampler0, \(uv))"
        case .input1: lod.map { "textureSampleLevel(loom_second, loom_sampler1, \(uv), \($0))" } ?? "textureSample(loom_second, loom_sampler1, \(uv))"
        case .layer: "loom_pixel(loom_content, \(uv), u.contentScale)"
        case .source: "loom_pixel(loom_source, \(uv), u.sourceScale)"
        }
    }
}
