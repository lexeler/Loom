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
fn lf0(p0: f32, p1: f32) -> f32 {
    var v0: f32 = p0;
    var v1: f32 = p1;
    return fract((sin(((v0 * 12.9898f) + (v1 * 78.233f))) * 43758.547f));
    return f32();
}
fn lf1(p0: i32, p1: i32, p2: f32, p3: f32, p4: f32, p5: f32, p6: f32) -> f32 {
    var v0: i32 = p0;
    var v1: i32 = p1;
    var v2: f32 = p2;
    var v3: f32 = p3;
    var v4: f32 = p4;
    var v5: f32 = p5;
    var v6: f32 = p6;
    var v7: i32;
    var v8: f32;
    var v9: i32;
    var v10: f32;
    var v11: f32;
    var v12: f32;
    v7 = (((v0 % v1) + v1) % v1);
    v8 = 0.0f;
    for (var lk0: i32 = 0i; lk0 < 3i; lk0++) {
        v9 = i32(0i + lk0 * 1i);
        v10 = ((0.1f + (0.2f * lf0(v2, ((v3 * 16.0f) + f32(v9))))) * 0.3f);
        v11 = ((0.4f + (0.1f * lf0(v2, (((v3 * 16.0f) + f32(v9)) + 8.0f)))) * 0.3f);
        v12 = (2.0f / v11);
        v8 = (v8 + (v10 * sin(((v12 * f32(v7)) + ((0.3f * v12) * v4)))));
    }
    return (v5 + (v6 * v8));
    return f32();
}
@fragment fn loom_fragment(@builtin(position) loom_frag: vec4<f32>) -> @location(0) vec4<f32> {
    let loom_position = (loom_frag.xy - u.origin) / u.scale;
    var v0: vec2<f32>;
    var v1: vec4<f32>;
    var v2: f32;
    var v3: i32;
    var v4: f32;
    var v5: f32;
    var v6: i32;
    var v7: f32;
    var v8: f32;
    var v9: vec2<f32>;
    var v10: f32;
    var v11: i32;
    var v12: i32;
    var v13: i32;
    var v14: f32;
    var v15: vec2<f32>;
    var v16: f32;
    var v17: f32;
    var v18: i32;
    var v19: f32;
    var v20: f32;
    var v21: f32;
    var v22: f32;
    var v23: f32;
    var v24: f32;
    var v25: f32;
    var v26: f32;
    var v27: f32;
    var v28: f32;
    v0 = loom_position;
    v1 = select(vec4<f32>(1.0f), vec4<f32>((u.args[0].xyz * u.args[0].w), u.args[0].w), (u.args[0].w > 0.0f));
    v2 = u.args[1].x;
    v3 = clamp(i32(select(12.0f, u.args[1].y, (u.args[1].y > 0.0f))), 3i, 32i);
    v4 = select(0.45f, u.args[1].z, (u.args[1].z > 0.0f));
    v5 = select(0.05f, u.args[1].w, (u.args[1].w > 0.0f));
    v6 = clamp(i32(select(2.0f, u.args[2].x, (u.args[2].x > 0.0f))), 1i, 4i);
    v7 = select(0.1f, u.args[2].y, (u.args[2].y > 0.0f));
    v8 = select(0.35f, u.args[2].z, (u.args[2].z > 0.0f));
    v9 = max(u.size, vec2<f32>(1.0f));
    v10 = 0.0f;
    v11 = 0i;
    for (var lk0: i32 = 0i; lk0 < 4i + i32(u.zero); lk0++) {
        v12 = i32(0i + lk0 * 1i);
        v13 = (v11 + (v12 * 1i));
        if ((v13 < v6)) {
        } else {
            break;
        }
        v14 = (1.0f - (f32(v13) * v7));
        v15 = (((v0 / v9) - 0.5f) / v14);
        v15.y = (-v15.y);
        v16 = atan2(v15.y, v15.x);
        if ((v16 < 0.0f)) {
            v16 = (v16 + 6.2831855f);
        }
        v17 = ((v16 / 6.2831855f) * f32(v3));
        v18 = i32(floor(v17));
        v19 = (v17 - f32(v18));
        v20 = lf1((v18 - 1i), v3, v2, f32(v13), u.time, v4, v5);
        v21 = lf1(v18, v3, v2, f32(v13), u.time, v4, v5);
        v22 = lf1((v18 + 1i), v3, v2, f32(v13), u.time, v4, v5);
        v23 = lf1((v18 + 2i), v3, v2, f32(v13), u.time, v4, v5);
        v24 = (v19 * v19);
        v25 = (v24 * v19);
        v26 = (0.5f * ((((2.0f * v21) + ((v22 - v20) * v19)) + (((((2.0f * v20) - (5.0f * v21)) + (4.0f * v22)) - v23) * v24)) + (((((3.0f * v21) - v20) - (3.0f * v22)) + v23) * v25)));
        v27 = ((((v26 - length(v15)) * v14) * min(v9.x, v9.y)) * u.scale);
        v28 = (clamp((v27 + 0.5f), 0.0f, 1.0f) * v8);
        v10 = (v28 + (v10 * (1.0f - v28)));
    }
    return (v1 * v10);
    return vec4<f32>();
}
