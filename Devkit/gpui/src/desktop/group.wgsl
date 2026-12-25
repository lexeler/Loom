struct Params {
    area: vec4f,
    look: vec4f,
}

@group(0) @binding(0) var frame: texture_2d<f32>;
@group(0) @binding(1) var<uniform> P: Params;
@group(0) @binding(2) var first: texture_2d<f32>;
@group(0) @binding(3) var second: texture_2d<f32>;

@vertex fn group_vert(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
    return vec4f(f32(i & 1u) * 4.0 - 1.0, 1.0 - f32(i >> 1u) * 4.0, 0.0, 1.0);
}

fn drawn(pos: vec4f) -> vec4f {
    return textureLoad(frame, vec2i(pos.xy), 0);
}

fn kept(image: texture_2d<f32>, pos: vec4f) -> vec4f {
    return textureLoad(image, vec2i(pos.xy - P.area.xy), 0);
}

@fragment fn keep_frag(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    if (any(pos.xy >= P.area.zw)) {
        return vec4f(0.0);
    }
    return textureLoad(frame, vec2i(pos.xy + P.area.xy), 0);
}

@fragment fn clear_frag() -> @location(0) vec4f {
    return vec4f(0.0);
}

@fragment fn mask_frag(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    return mix(kept(first, pos), kept(second, pos), drawn(pos).a);
}

@fragment fn over_frag(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    let top = drawn(pos) * P.look.x;
    return top + kept(first, pos) * (1.0 - top.a);
}

@fragment fn cross_frag(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    let top = mix(kept(second, pos), drawn(pos), P.look.x);
    return top + kept(first, pos) * (1.0 - top.a);
}

@fragment fn erase_frag(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    return kept(first, pos) * (1.0 - drawn(pos).a);
}

@fragment fn outside_frag(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    return drawn(pos) * (1.0 - kept(first, pos).a);
}
