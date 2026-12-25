struct Params {
    across: vec4f,
    down: vec4f,
    depth: vec4f,
    clips: array<vec4f, 8>,
}

@group(0) @binding(0) var<uniform> P: Params;
@group(0) @binding(1) var picture: texture_2d<f32>;
@group(0) @binding(2) var linear_sampler: sampler;

@vertex fn turn_vert(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
    return vec4f(f32(i & 1u) * 4.0 - 1.0, 1.0 - f32(i >> 1u) * 4.0, 0.0, 1.0);
}

fn inside(p: vec2f, area: vec4f, radii: vec4f) -> f32 {
    let from_middle = p - (area.xy + area.zw) * 0.5;
    let sides = select(radii.xw, radii.yz, from_middle.x > 0.0);
    let radius = select(sides.x, sides.y, from_middle.y > 0.0);
    let q = abs(from_middle) - (area.zw - area.xy) * 0.5 + radius;
    return saturate(0.5 + radius - min(max(q.x, q.y), 0.0) - length(max(q, vec2f(0.0))));
}

fn texel(at: vec2f) -> vec4f {
    if (any(at < vec2f(0.0)) || any(at > vec2f(1.0))) {
        return vec4f(0.0);
    }
    return textureSampleLevel(picture, linear_sampler, at, 0.0);
}

fn behind(pos: vec2f) -> vec4f {
    let p = vec3f(pos, 1.0);
    let w = dot(P.depth.xyz, p);
    if (w <= 0.0) {
        return vec4f(0.0);
    }
    return texel(vec2f(dot(P.across.xyz, p), dot(P.down.xyz, p)) / w);
}

@fragment fn turn_frag(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    var color: vec4f;
    if (P.depth.w > 0.0) {
        let a = vec2f(0.125, 0.375);
        color = 0.25 * (behind(pos.xy + a) + behind(pos.xy - a) + behind(pos.xy + vec2f(a.y, -a.x)) + behind(pos.xy + vec2f(-a.y, a.x)));
    } else {
        let p = vec3f(pos.xy, 1.0);
        color = texel(vec2f(dot(P.across.xyz, p), dot(P.down.xyz, p)));
        color = select(color, min(color, vec4f(color.a)), P.depth.x > 0.0);
    }
    var shown = P.down.w;
    for (var i = 0u; i < u32(P.across.w); i++) {
        shown *= inside(pos.xy, P.clips[2u * i], P.clips[2u * i + 1u]);
    }
    return shown * color;
}
