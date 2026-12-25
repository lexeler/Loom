
@group(0) @binding(0) var src: texture_2d<f32>;
@group(0) @binding(1) var dst: texture_storage_2d<DST_FORMAT, write>;
@group(0) @binding(2) var<uniform> P: array<vec4f, 4>;
@group(0) @binding(3) var smp: sampler;

fn p(i: i32) -> f32 { return P[i >> 2][i & 3]; }
fn pi(i: i32) -> i32 { return i32(p(i)); }
fn put(gid: vec3u, v: H4) { textureStore(dst, vec2i(gid.xy), vec4f(v)); }

@compute @workgroup_size(8, 8) fn lg_capture(@builtin(global_invocation_id) gid: vec3u) {
    if (any(vec2i(gid.xy) >= vec2i(pi(2), pi(3)))) { return; }
    let cpx = p(4);
    let u0 = vec2f(p(0), p(1));
    let pos = (u0 * cpx + 0.5 * cpx) + cpx * vec2f(gid.xy);
    let size = vec2f(textureDimensions(src));
    let corner = vec2f(p(9), p(10));
    if (p(5) < 0.5) {
        let q = clamp(pos, max(u0 * cpx, vec2f(0.0)) + 0.5, vec2f(p(6), p(7)) - 0.5) - corner;
        put(gid, H4(textureSampleLevel(src, smp, q / size, 0.0)));
        return;
    }
    let o = select(0.25 * cpx, 0.81649658, cpx == 3.0);
    let oy = select(o, -o, p(8) > 0.5);
    let w = H4(H(0.25));
    var acc = H4(textureSampleLevel(src, smp, (pos - corner + vec2f(-o, oy)) / size, 0.0)) * w;
    acc = fma(H4(textureSampleLevel(src, smp, (pos - corner + vec2f(o, oy)) / size, 0.0)), w, acc);
    acc = fma(H4(textureSampleLevel(src, smp, (pos - corner + vec2f(-o, -oy)) / size, 0.0)), w, acc);
    acc = fma(H4(textureSampleLevel(src, smp, (pos - corner + vec2f(o, -oy)) / size, 0.0)), w, acc);
    put(gid, acc);
}

fn fetch(t: vec2i) -> H4 {
    let q = t + vec2i(pi(0), pi(1));
    let hi = vec2i(pi(2), pi(3));
    let mode = pi(6);
    let outside = mode == 0 && any((q < vec2i(0)) | (q > hi));
    let low = select(q, -q, q < vec2i(0));
    let mirrored = select(low, 2 * hi - low, low > hi);
    let at = clamp(select(q, mirrored, mode == 2), vec2i(0), hi);
    let y = select(at.y, pi(8) - 1 - at.y, pi(7) != 0);
    return select(H4(textureLoad(src, vec2i(at.x, y), 0)), H4(H(0.0)), outside);
}

fn box(s: vec2i) -> H4 {
    let t = 2 * s;
    return (((fetch(t + vec2i(0, 1)) + fetch(t + vec2i(1, 1))) + fetch(t + vec2i(1, 0))) + fetch(t)) * H(0.25);
}

fn diamond(c: H4, ax1: H4, dg: H4, ax2: H4) -> H4 {
    let r = fma(ax2, H4(H(0.05633544921875)), fma(ax1, H4(H(0.0902099609375)), fma(dg, H4(H(0.07708740234375)), c * H(0.10546875))));
    return H4(select(r.rgb, H3(H(0.0)), abs(r.rgb) < H3(H(0.0001))), r.a);
}

@compute @workgroup_size(8, 8) fn lg_copy_base(@builtin(global_invocation_id) gid: vec3u) {
    if (any(vec2i(gid.xy) >= vec2i(pi(4), pi(5)))) { return; }
    var s = vec2i(gid.xy);
    if (pi(7) != 0) { s.y = pi(5) - 1 - s.y; }
    put(gid, fetch(s));
}

const RINGS = array<vec2i, 12>(
    vec2i(-1, 0), vec2i(0, -1), vec2i(1, 0), vec2i(0, 1),
    vec2i(1, -1), vec2i(-1, -1), vec2i(-1, 1), vec2i(1, 1),
    vec2i(-2, 0), vec2i(0, -2), vec2i(2, 0), vec2i(0, 2),
);

@compute @workgroup_size(8, 8) fn lg_copy_blur(@builtin(global_invocation_id) gid: vec3u) {
    if (any(vec2i(gid.xy) >= vec2i(pi(4), pi(5)))) { return; }
    var s = vec2i(gid.xy);
    if (pi(7) != 0) { s.y = pi(5) - 1 - s.y; }
    var rings: array<H4, 3>;
    let taps = min(12, 12 * pi(4));
    for (var i = 0; i < taps; i++) { rings[i >> 2] += box(s + RINGS[i]); }
    put(gid, diamond(box(s), rings[0], rings[1], rings[2]));
}

fn tap(b: vec2f, o: vec2f) -> H4 {
    var uv = b + o * vec2f(p(2), p(3));
    if (p(4) > 0.5) { uv.y = 1.0 - uv.y; }
    return H4(textureSampleLevel(src, smp, uv, 0.0));
}

@compute @workgroup_size(8, 8) fn lg_downsample(@builtin(global_invocation_id) gid: vec3u) {
    if (any(vec2i(gid.xy) >= vec2i(pi(0), pi(1)))) { return; }
    var g = vec2f(gid.xy);
    if (p(4) > 0.5) { g.y = p(1) - 1.0 - g.y; }
    let b = vec2f(p(2), p(3)) * (g + 0.5);
    let dg = ((tap(b, vec2f(1.0, -1.0)) + tap(b, vec2f(-1.0, -1.0))) + tap(b, vec2f(-1.0, 1.0))) + tap(b, vec2f(1.0, 1.0));
    let ax1 = ((tap(b, vec2f(-1.0, 0.0)) + tap(b, vec2f(0.0, -1.0))) + tap(b, vec2f(1.0, 0.0))) + tap(b, vec2f(0.0, 1.0));
    let ax2 = ((tap(b, vec2f(-2.0, 0.0)) + tap(b, vec2f(0.0, -2.0))) + tap(b, vec2f(2.0, 0.0))) + tap(b, vec2f(0.0, 2.0));
    put(gid, diamond(tap(b, vec2f(0.0)), ax1, dg, ax2));
}
