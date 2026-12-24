struct Params {
    area: vec4f,
    bounds: vec4f,
    radii: vec4f,
    look: vec4f,
}

@group(0) @binding(0) var picture: texture_2d<f32>;
@group(0) @binding(1) var<uniform> P: Params;
@group(0) @binding(2) var smooth_edges: sampler;

@vertex fn fill_vert(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
    return vec4f(f32(i & 1u) * 4.0 - 1.0, 1.0 - f32(i >> 1u) * 4.0, 0.0, 1.0);
}

fn cover(p: vec2f) -> f32 {
    let half_size = P.bounds.zw * 0.5;
    let q = p - P.bounds.xy - half_size;
    let radius = select(select(P.radii.w, P.radii.z, q.x > 0.0), select(P.radii.x, P.radii.y, q.x > 0.0), q.y < 0.0);
    let d = abs(q) - half_size + radius;
    return clamp(0.5 - (length(max(d, vec2f(0.0))) + min(max(d.x, d.y), 0.0) - radius), 0.0, 1.0);
}

@fragment fn fill_frag(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    let color = textureSampleLevel(picture, smooth_edges, (pos.xy - P.area.xy) / P.area.zw, 0.0);
    let alpha = clamp(color.a, 0.0, 1.0);
    return vec4f(clamp(color.rgb, vec3f(0.0), vec3f(alpha)), alpha) * (cover(pos.xy) * P.look.x);
}
