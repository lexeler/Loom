struct Params {
    across: vec4f,
    down: vec4f,
    clips: array<vec4f, 8>,
    depth: vec4f,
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

fn shown(p: vec2f) -> f32 {
    var part = P.down.w;
    for (var i = 0u; i < u32(P.across.w); i++) {
        part *= inside(p, P.clips[2u * i], P.clips[2u * i + 1u]);
    }
    return part;
}

@fragment fn turn_frag(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    let p = vec3f(pos.xy, 1.0);
    let at = vec2f(dot(P.across.xyz, p), dot(P.down.xyz, p));
    if (any(at < vec2f(0.0)) || any(at > vec2f(1.0))) {
        return vec4f(0.0);
    }
    return shown(pos.xy) * textureSampleLevel(picture, linear_sampler, at, 0.0);
}

fn deep(at: vec2f) -> vec4f {
    let p = vec3f(at, 1.0);
    let k = dot(P.depth.xyz, p);
    if (k <= 0.0) {
        return vec4f(0.0);
    }
    let spot = vec2f(dot(P.across.xyz, p), dot(P.down.xyz, p)) / k;
    if (any(spot < vec2f(0.0)) || any(spot > vec2f(1.0))) {
        return vec4f(0.0);
    }
    return textureSampleLevel(picture, linear_sampler, spot, 0.0);
}

@fragment fn turn_deep_frag(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    let p = vec3f(pos.xy, 1.0);
    let k = max(dot(P.depth.xyz, p), 1e-6);
    let spot = vec2f(dot(P.across.xyz, p), dot(P.down.xyz, p)) / k;
    let texels = vec2f(textureDimensions(picture)) / k;
    let steps = vec2f(length((vec2f(P.across.x, P.down.x) - spot * P.depth.x) * texels), length((vec2f(P.across.y, P.down.y) - spot * P.depth.y) * texels));
    let count = vec2u(clamp(floor(steps + 0.5), vec2f(1.0), vec2f(8.0)));
    var sum = vec4f(0.0);
    for (var y = 0u; y < count.y; y++) {
        for (var x = 0u; x < count.x; x++) {
            sum += deep(pos.xy - 0.5 + (vec2f(vec2u(x, y)) + 0.5) / vec2f(count));
        }
    }
    return shown(pos.xy) * sum / f32(count.x * count.y);
}
