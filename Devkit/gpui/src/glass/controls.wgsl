

@group(0) @binding(6) var<uniform> P: array<vec4f, 21>;
@group(0) @binding(7) var aux: texture_2d<f32>;
@group(0) @binding(8) var noise: texture_2d<f32>;

fn p(i: i32) -> f32 { return P[i >> 2][i & 3]; }
fn p4(i: i32) -> vec4f { return vec4f(p(i), p(i + 1), p(i + 2), p(i + 3)); }

fn frame_origin() -> vec2f { return vec2f(p(76), p(77)); }
fn aux_origin() -> vec2f { return vec2f(p(78), p(79)); }
fn target_origin() -> vec2f { return vec2f(p(80), p(81)); }
fn frame_pixel(pos: vec4f) -> vec2f { return pos.xy + target_origin(); }
fn root_pixel(pos: vec4f) -> vec2f { return frame_pixel(pos) + frame_origin(); }
fn frame_texel(pos: vec4f) -> vec4f { return textureLoad(tex, vec2i(frame_pixel(pos)), 0); }
fn aux_texel(pos: vec4f) -> vec4f {
    let at = vec2i(frame_pixel(pos) - aux_origin());
    let size = vec2i(textureDimensions(aux));
    if (any(at < vec2i(0)) || any(at >= size)) { return vec4f(0.0); }
    return textureLoad(aux, at, 0);
}

fn continuous_distance(q: vec2f, h: vec2f, r: f32, s: vec2f) -> f32 {
    let R = r * 1.528665;
    let e = vec2f(mix(R, r, max(s.x, s.y))) + (q - h);
    let u = abs(max(vec2f(0.0), ((q - h) + vec2f(R)) / vec2f(R)));
    let L = sqrt(dot(u, u));
    let mx = max(u.x, u.y);
    let t = select(saturate(min(u.x, u.y) / max(mx, 1e-30)), 0.0, mx == 0.0);
    let poly = (((3.15601 - t * 0.926054) * t + -3.64122) * t + 1.26803) * t + 0.268531;
    let A = (L + 1.0) + (-1.0 / (1.0 - ((t * t) * saturate(L)) * poly));
    let w2 = max(vec2f(0.0), u * 1.528665 + -0.528665);
    let B = sqrt(dot(w2, w2)) * 0.65416557 + 0.34583443;
    let sg = select(-1.0, 1.0, u.y > u.x);
    let wb = saturate((0.5 - sg) + sg * t);
    return min(max(e.x, e.y), 0.0) + R * (mix(mix(A, B, s.x), mix(A, B, s.y), wb) - 1.0);
}

fn squircle_coverage(pt: vec2f, r: vec4f, radius: f32) -> f32 {
    let h = r.zw * 0.5;
    let rr = min(max(0.01, radius), min(h.x, h.y));
    let smoothing = saturate((vec2f(-1.528665) + h / rr) * -1.8915572);
    return saturate(0.5 - continuous_distance(abs(pt - (r.xy + h)), h, rr, smoothing) * p(22));
}

fn erf(x: f32) -> f32 {
    let s = select(1.0, -1.0, x < 0.0);
    let a = abs(x);
    let t = 1.0 / (1.0 + 0.3275911 * a);
    let y = 1.0 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * exp(-a * a);
    return s * y;
}

fn box_shadow(at: vec2f, centre: vec2f, half_side: f32, sigma: f32) -> f32 {
    let k = 1.0 / (sigma * 1.41421356);
    let u = at - centre;
    let fx = 0.5 * (erf((u.x + half_side) * k) - erf((u.x - half_side) * k));
    let fy = 0.5 * (erf((u.y + half_side) * k) - erf((u.y - half_side) * k));
    return fx * fy;
}

fn shadow_texel(i: i32, j: i32) -> f32 {
    let at = vec2i(i + i32(p(82)), i32(p(83)) - j);
    if (any(at < vec2i(0)) || any(at >= vec2i(textureDimensions(aux)))) { return 0.0; }
    return round(textureLoad(aux, at, 0).r * 255.0);
}

fn sampled_shadow(pt: vec2f, centre: vec2f, half_side: f32, pitch: f32) -> f32 {
    let rt = half_side / pitch;
    let sigma = 0.9153 * rt + 0.1518;
    let k = 1.0 / (sigma * 1.41421356);
    let reach = 3.05 * sigma;
    let uv = (pt - (centre - vec2f(half_side))) / pitch - 0.5;
    let i0 = floor(uv);
    let fr = uv - i0;
    let t0 = i0 + 0.5;
    let t1 = t0 + 1.0;
    let tt = vec4f(t0.x, t1.x, t0.y, t1.y);
    var f = vec4f(0.0);
    for (var q = 0; q < 4; q++) {
        let t = tt[q];
        if (!(t + reach < 0.0 || t - 2.0 * rt > reach)) {
            f[q] = 0.5 * (erf(min(t, reach) * k) - erf(max(t - 2.0 * rt, -reach) * k));
        }
    }
    let A = 0.7783 * 255.0;
    var t00 = round(A * f.x * f.z);
    var t10 = round(A * f.y * f.z);
    var t01 = round(A * f.x * f.w);
    var t11 = round(A * f.y * f.w);
    if (p(73) > 0.5) {
        let ix = i32(i0.x);
        let iy = i32(i0.y);
        t00 = shadow_texel(ix, iy);
        t10 = shadow_texel(ix + 1, iy);
        t01 = shadow_texel(ix, iy + 1);
        t11 = shadow_texel(ix + 1, iy + 1);
    }
    return mix(mix(t00, t10, fr.x), mix(t01, t11, fr.x), fr.y) / 255.0;
}


fn vibrant_source(coverage: H, dst: H4, clampv: f32) -> H4 {
    let x = dst.rgb / max(dst.a, H(EPS));
    let c0 = H4(H(p(0)), H(p(5)), H(p(10)), H(p(15)));
    let c1 = H4(H(p(1)), H(p(6)), H(p(11)), H(p(16)));
    let c2 = H4(H(p(2)), H(p(7)), H(p(12)), H(p(17)));
    let c3 = H4(H(p(3)), H(p(8)), H(p(13)), H(p(18)));
    let bias = H4(H(p(4)), H(p(9)), H(p(14)), H(p(19)));
    let v = x.r * c0 + x.g * c1 + x.b * c2 + c3 * dst.a + bias;
    let a = saturate(v.a);
    var c = H4(v.rgb * a, a) * coverage;
    if (clampv > 0.0) {
        let u = clamp(c.rgb / max(c.a, H(EPS)), H3(H(-0.75)), H3(H(clampv)));
        c = H4(u * c.a, c.a);
    }
    return c;
}
fn over(dst: H4, c: H4) -> H4 { return dst * (H(1.0) - c.a) + c; }
fn quantize(c: H4) -> vec4f { return round(saturate(vec4f(c)) * 255.0) / 255.0; }

@fragment fn vibrant_frag(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    let dst = frame_texel(pos);
    let root = root_pixel(pos);
    let pt = root / p(22);
    let off = p(69) > 0.5;
    var cov = p(21);
    var clipped = 1.0;
    if (p(29) > 0.5) { cov *= squircle_coverage(pt, p4(24), p(28)); }
    if (p(36) > 0.5) { cov *= textureSampleLevel(aux, smp, (pt - p4(32).xy) / p4(32).zw, 0.0).r; }
    if (p(45) > 0.5) { clipped = squircle_coverage(pt, p4(40), p(44)); }
    if (!off) { cov *= clipped; }
    if (p(53) > 0.5) { cov *= 1.0 - squircle_coverage(pt, p4(48), p(52)); }
    if (p(56) > 0.5) {
        let centre = vec2f(p(57), p(58));
        if (p(70) > 0.0) {
            cov *= sampled_shadow(pt, centre, p(59), p(70));
        } else {
            var shadow = p(61) * box_shadow(pt, centre, p(59), p(60));
            if (off) { shadow = round(shadow * 255.0) / 255.0; }
            cov *= shadow;
        }
    }
    if (cov <= 0.0 || clipped <= 0.0) { return select(dst, vec4f(0.0), p(47) > 1.5); }
    var dither = false;
    var amount = 0.0;
    if (p(63) > 0.5) {
        let px = floor(root);
        let up = p(68) - 1.0 - px.y;
        if (px.x >= p(64) && px.x < p(66) && up >= p(65) && up < p(67)) {
            let at = vec2i(i32(u32(px.x - p(64)) & 31u), i32(u32(up - p(65)) & 31u));
            amount = round(textureLoad(noise, at, 0).r * 255.0) / 255.0 - 0.5;
            dither = true;
        }
    }
    if (off) {
        var a = cov;
        if (dither && a > 0.0 && a < 1.0) { a = saturate(a + amount * p(71)); }
        let source = vibrant_source(H(a), H4(dst), p(20));
        if (p(69) > 1.5) { return mix(dst, vec4f(over(H4(dst), source)), clipped); }
        let c = H4(quantize(source)) * H(clipped);
        if (p(47) > 1.5) { return vec4f(c); }
        return vec4f(over(H4(dst), c));
    }
    let source = vibrant_source(H(cov), H4(dst), p(20));
    if (p(62) > 0.5) { return vec4f(over(H4(dst), H4(quantize(source)))); }
    return vec4f(over(H4(dst), source));
}


@fragment fn group_frag(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    let dst = H4(frame_texel(pos));
    let c = H4(aux_texel(pos)) * H(p(0));
    return vec4f(over(dst, c));
}

@fragment fn over_frag(@builtin(position) pos: vec4f) -> @location(0) H4 {
    return H4(aux_texel(pos)) * H(p(0));
}


@fragment fn clip_frag(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    let pt = (frame_pixel(pos) + F2(U_origin_px)) / F(U_device_scale);
    let d = f32(scene_sdf(pt, false).x);
    let coverage = saturate(0.5 - d / max(fwidth(d), 0.0001));
    return frame_texel(pos) * coverage;
}

@fragment fn displace_frag(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    let px = frame_pixel(pos);
    let whole = root_pixel(pos);
    let s = scene_sdf(whole / p(22) / p(6), false);
    let e = f32(-s.x);
    let fw = max(fwidth(e), 0.0001);
    let dst = frame_texel(pos) * (1.0 - p(8));
    if (whole.x < p(0) || whole.x >= p(2) || whole.y < p(1) || whole.y >= p(3)) { return dst; }
    var cov = saturate(e / fw + 0.5) * f32(s.w);
    if (e < -5.0) { cov = 0.0; }
    let height = p(4);
    let h = saturate(e / height);
    let m = sqrt(1.0 - (1.0 - h) * (1.0 - h));
    var v = H2(H(1.0 - m)) * s.yz;
    v = v * H(saturate((height - e) / fw + 0.5));
    let z = H(cov);
    if (f32(z) < 0.003921569) { return dst; }
    v = H2(vec2f(v) * disp_scale());
    var bend = p(5) * vec2f(v);
    var k = max(aux_texel(pos).a, max(p(7), p(8)));
    if (p(7) > 0.0) {
        bend = clamp(whole + bend, ceil(vec2f(p(0), p(1)) - 0.001) + 0.5, floor(vec2f(p(2), p(3)) + 0.001) - 0.5) - whole;
        let corner = 0.5 * min((p(2) - p(0)) / disp_scale().x, (p(3) - p(1)) / disp_scale().y) * disp_scale();
        if (all((whole < vec2f(p(0), p(1)) + corner) | (whole >= vec2f(p(2), p(3)) - corner))) { k = f32(z); }
    }
    let c = quantize(H4(textureSampleLevel(tex, smp, (px + bend) / vec2f(textureDimensions(tex)), 0.0)) * z);
    return dst * (1.0 - k * c.a) + k * c;
}

@fragment fn foreground_frag(@builtin(position) pos: vec4f) -> @location(0) H4 {
    let pt = canvas_point(pos);
    let s = scene_sdf(pt, false);
    let d = f32(s.x);
    let fw = max(fwidth(d), 0.0001);
    if (f32(s.w) < 0.001) { return H4(H(0.0)); }
    let n = vec2f(s.yz);
    let cov = saturate(0.5 - d / fw);
    let m = vec4f(v(0), v(1), v(2), v(3));
    let rd = vec2f(v(16), v(17));
    let ad = vec2f(v(10), v(11));
    let r1r = vec2f(dot(m.xy, rd), rd.x * m.y - rd.y * m.x);
    let r2r = vec2f(dot(m.zw, rd), rd.x * m.w - rd.y * m.z);
    let r1a = vec2f(dot(m.xy, ad), ad.x * m.y - ad.y * m.x);
    let r2a = vec2f(dot(m.zw, ad), ad.x * m.w - ad.y * m.z);
    let Vr = vec2f(dot(r1r, n), dot(r2r, n)) * disp_scale();
    let Va = vec2f(dot(r2a, n), dot(r1a, n)) * disp_scale().yx;
    let rect = vec4f(v(18), v(19), v(20), v(21));
    let size = vec2f(textureDimensions(tex));
    let content = rect.z > 0.0;
    var uv = pt / F2(U_canvas_size);
    var pixels = F2(U_canvas_size) * F(U_device_scale);
    var corner = vec2f(v(22), v(23));
    if (content) {
        uv = (pt - rect.xy) / rect.zw;
        pixels = size;
        corner = vec2f(0.0);
    }
    let base = uv + lens_bevel(v(4), v(5), -d - v(6)) * Vr;
    let o = lens_bevel(v(7), v(8), -d - v(9)) * Va;
    var acc = vec3f(0.0);
    var sum = 0.0;
    for (var k = 0; k < 3; k++) {
        let w = 1.0 - f32(k) * 0.33333334;
        let c = textureSampleLevel(tex, smp, ((base + w * o) * pixels - corner) / size, 0.0);
        let ia = 1.0 / max(c.a, 1e-06);
        acc.r += c.r * ia * w;
        acc.g += c.g * ia * (1.0 - w);
        sum += c.a;
    }
    for (var k = 0; k < 4; k++) {
        let w = f32(k) * 0.33333334;
        let c = textureSampleLevel(tex, smp, ((base - w * o) * pixels - corner) / size, 0.0);
        let ia = 1.0 / max(c.a, 1e-06);
        acc.g += c.g * ia * (1.0 - w);
        acc.b += c.b * ia * w;
        sum += c.a;
    }
    let a = ((f32(s.w) * 0.14285715) * cov) * sum;
    let rgb = acc * vec3f(0.5, 0.33333334, 0.5);
    let out = vec4f(rgb * a * F(U_edr_scale), a);
    let es = v(12);
    let ee = v(13);
    var t = select(0.0, 1.0, d > es);
    if (ee != es) { t = saturate((d - es) / (ee - es)); }
    return H4(out * (1.0 - mix(v(14), v(15), t)));
}

fn lens_bevel(amount: f32, inv_height: f32, x: f32) -> f32 {
    let h = saturate(inv_height * x);
    let c = saturate(sqrt((2.0 - h) * h));
    return amount - c * amount;
}
