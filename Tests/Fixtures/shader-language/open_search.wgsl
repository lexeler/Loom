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
    zero: f32,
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
@fragment fn loom_fragment(@builtin(position) loom_frag: vec4<f32>) -> @location(0) vec4<f32> {
    let loom_position = (loom_frag.xy - u.origin) / u.scale;
    var v0: vec2<f32>;
    var v1: vec2<u32>;
    var v2: vec3<f32>;
    var v3: i32;
    var v4: i32;
    var v5: i32;
    var v6: i32;
    var v7: vec3<bool>;
    var v8: vec3<bool>;
    var v9: vec3<bool>;
    var v10: f32;
    var v11: i32;
    var v12: i32;
    var v13: i32;
    var v14: vec3<bool>;
    var v15: vec3<f32>;
    var v16: vec3<bool>;
    var v17: vec3<bool>;
    v0 = loom_position;
    v1 = ((vec2<u32>(v0) % vec2<u32>(7u)) + vec2<u32>(1u));
    v2 = vec3<f32>(vec2<f32>(v1), u.time);
    v3 = i32(ceil(u.args[0].x));
    v4 = 0i;
    for (var lk0: i32 = 0i; lk0 < 12i + i32(u.zero); lk0++) {
        v5 = i32(0i + lk0 * 1i);
        v6 = (v4 + (v5 * 1i));
        v7 = vec3<bool>((v2.x < 0.1f), (v2.y < 0.1f), (v2.z < 0.1f));
        v8 = vec3<bool>((v2.x > 1.0f), (v2.y > 1.0f), (v2.z > 1.0f));
        v9 = vec3<bool>((v7.x || v8.x), (v7.y || v8.y), (v7.z || v8.z));
        if (((v6 < 12i) && ((v9.x || v9.y) || v9.z))) {
        } else {
            break;
        }
        v2 = (v2 * 0.85f);
    }
    v10 = 0.0f;
    v11 = (-v3);
    for (var lk0: i32 = 0i; lk0 < 1024i + i32(u.zero); lk0++) {
        v12 = i32(0i + lk0 * 1i);
        v13 = (v11 + (v12 * 1i));
        if ((v13 <= v3)) {
        } else {
            break;
        }
        if ((v13 == 0i)) {
            continue;
        }
        v10 = (v10 + (1.0f / f32((v13 * v13))));
    }
    v14 = vec3<bool>((v2.x >= 0.5f), (v2.y >= 0.5f), (v2.z >= 0.5f));
    v15 = (1.0f - v2);
    v2 = vec3<f32>(select(v2.x, v15.x, v14.x), select(v2.y, v15.y, v14.y), select(v2.z, v15.z, v14.z));
    v16 = vec3<bool>((v2.x < 0.0f), (v2.y < 0.0f), (v2.z < 0.0f));
    v17 = vec3<bool>((!v16.x), (!v16.y), (!v16.z));
    return vec4<f32>((v2 * v10), select(0.0f, 1.0f, ((v17.x && v17.y) && v17.z)));
    return vec4<f32>();
}
