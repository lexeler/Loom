
@group(0) @binding(0) var tex: texture_2d<f32>;
@group(0) @binding(1) var smp: sampler;
@group(0) @binding(2) var<uniform> U: array<vec4f, 83>;
@group(0) @binding(3) var<uniform> V: array<vec4f, 13>;
@group(0) @binding(4) var sdfTex: texture_2d<f32>;
@group(0) @binding(5) var<uniform> Q: vec4f;

const EPS: f32 = 0.00010001659393310547;

fn F(i: i32) -> f32 { return U[i >> 2][i & 3]; }
fn F2(i: i32) -> vec2f { return vec2f(F(i), F(i + 1)); }
fn F4(i: i32) -> vec4f { return vec4f(F(i), F(i + 1), F(i + 2), F(i + 3)); }
fn HF(i: i32) -> H { return H(F(i)); }
fn H2F(i: i32) -> H2 { return H2(F2(i)); }
fn H4F(i: i32) -> H4 { return H4(F4(i)); }
fn v(i: i32) -> f32 { return V[i >> 2][i & 3]; }

@vertex fn canvas_vert(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
    return vec4f(f32(i & 1u) * 4.0 - 1.0, 1.0 - f32(i >> 1u) * 4.0, 0.0, 1.0);
}

fn canvas_point(pos: vec4f) -> vec2f { return (pos.xy + F2(U_origin_px)) / F(U_device_scale); }

fn unit(x: vec2f) -> vec2f {
    let l = dot(x, x);
    return select(vec2f(0.0), x * inverseSqrt(max(l, 1e-30)), l > 0.0);
}

fn ramp(x: f32, a: f32, b: f32) -> f32 {
    if (a == b) { return 0.0; }
    return saturate(fma(x, 1.0 / (b - a), -a / (b - a)));
}


fn supercircle_sdf(q: vec2f, h: vec2f, r: f32, s: vec2f) -> H3 {
    let ra = abs(r);
    let R = ra * 1.528665;
    let e = vec2f(mix(R, ra, max(s.x, s.y))) + (q - h);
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
    let m = H(mix(mix(A, B, s.x), mix(A, B, s.y), wb) + -1.0);
    let n = H2(unit(max(vec2f(0.0), e)));
    let ax = select(H2(H(0.0), H(1.0)), H2(H(1.0), H(0.0)), e.x > e.y);
    let g = select(ax, n, n.x + n.y > H(0.0));
    return H3(min(max(H(e.x), H(e.y)), H(0.0)) + H(R * f32(m)), g);
}

fn sdf_finish(d: H, g: H2, q: vec2f, arg: vec4f, tr: vec4f) -> H4 {
    let ne = H2(unit(vec2f(q.x, (arg.x * q.y) / arg.y)));
    let n = unit(vec2f(mix(g, ne, H2(H(arg.w)))));
    return H4(d, H(tr.x * n.x + tr.y * n.y), H(tr.z * n.x + tr.w * n.y), H(1.0));
}

fn signs(q: vec2f) -> H2 { return H2(select(vec2f(-1.0), vec2f(1.0), q >= vec2f(0.0))); }

fn element_sdf(pt: vec2f, i: i32, rounded: bool) -> H4 {
    let b = U_elements + i * U_element_stride;
    let q = pt - F2(b);
    let arg = F4(b + 4);
    let arg2 = F4(b + 8);
    let tr = F4(U_sdf_tr);
    var mode = i32(arg.z);
    if (rounded) { mode = abs(mode) | 4; }
    if (mode < 4) {
        let e = H2(abs(q) - arg.xy);
        let ax = select(H2(H(0.0), H(1.0)), H2(H(1.0), H(0.0)), e.x > e.y);
        return sdf_finish(max(e.x, e.y), ax * signs(q), q, arg, tr);
    }
    let r = supercircle_sdf(abs(q), arg.xy, arg2.z, arg2.xy);
    return sdf_finish(r.x, r.yz * signs(q), q, arg, tr);
}

fn sdf_union(a: vec4f, b: vec4f, k0: f32) -> vec4f {
    let k = k0 * saturate(0.5 - 0.5 * dot(a.yz, b.yz));
    if (k <= 0.0) { return select(b, a, a.x <= b.x); }
    let t = saturate((b.x - a.x) * 0.5 / k + 0.5);
    return vec4f(mix(b.x, a.x, t) - k * t * (1.0 - t), mix(b.yz, a.yz, t), 1.0);
}

fn textured() -> bool { return textureDimensions(sdfTex).x > 1u; }
fn covered(pt: vec2f) -> bool {
    let px = Q.zw / vec2f(textureDimensions(sdfTex));
    return all(pt >= Q.xy + px) && all(pt < Q.xy + Q.zw - px);
}

fn scene_sdf(point: vec2f, rounded: bool) -> H4 {
    if (textured()) { return H4(textureSampleLevel(sdfTex, smp, vec2f((point.x - Q.x) / Q.z, 1.0 - (point.y - Q.y) / Q.w), 0.0)); }
    var pt = point;
    let X = F4(U_shape_xform);
    if (X.z > 0.0) { pt = X.xy + (pt - X.xy) / X.zw; }
    let a = element_sdf(pt, 0, rounded);
    let n = i32(F(U_element_count));
    if (n < 2) { return a; }
    var f = vec4f(a);
    for (var i = 1; i < n; i++) { f = sdf_union(f, vec4f(element_sdf(pt, i, rounded)), F(U_smoothness)); }
    return H4(f);
}


fn lod(r: H) -> f32 {
    let rr = select(r, H(f32(r) * 0.5 + 1.0), r < H(2.0));
    return f32(max(H(0.0), log2(rr)));
}
fn bevel(amount: H, inv_height: H, x: H) -> H {
    let h = saturate(inv_height * x);
    return amount - saturate(sqrt((H(2.0) - h) * h)) * amount;
}
fn gauss_cdf(x: H, k: H) -> H {
    let t = saturate(x * k + H(0.5)) * H(4.0) + H(-2.0);
    let t2 = t * t;
    let q = fma(fma(fma(H(0.0029544830322265625), t2, H(-0.034454345703125)), t2, H(0.168212890625)), t2, H(-0.560546875));
    return fma(q, t, H(0.5));
}
fn flush(x: H3) -> H3 { return select(x, H3(H(0.0)), abs(x) < H3(H(EPS))); }
fn unpremul(c: H4) -> H3 { return flush(c.rgb / max(c.a, H(EPS))); }
fn sample(uv: vec2f, l: f32) -> H4 { return H4(textureSampleLevel(tex, smp, uv, l)); }
fn rows(base: i32, x: H3) -> H3 { return H3(dot(x, H4F(base).xyz), dot(x, H4F(base + 4).xyz), dot(x, H4F(base + 8).xyz)); }
fn bias(base: i32) -> H3 { return H3(HF(base + 3), HF(base + 7), HF(base + 11)); }

fn face_matrix(x0: H3) -> H3 {
    var x = x0;
    let mlc = F(U_face_color_matrix_max_luma_complement);
    if (mlc > 0.0) {
        let L = dot(H3(H(0.2126), H(0.7152), H(0.0722)), x);
        let k = saturate(H(1.0) - L * H(mlc));
        x = mix(H3(k * L), H3(k) * x, H3((H(1.0) - k) * H(0.3) + H(1.0)));
    }
    return rows(U_face_cm0, x) + bias(U_face_cm0);
}

fn blur_radius(x: f32) -> H {
    let D = F4(U_blur_dist0);
    let seg = H3(vec3f(ramp(x, D.x, D.y), ramp(x, D.y, D.z), ramp(x, D.z, D.w)));
    let s = H3(HF(U_blur_alpha0 + 1), HF(U_blur_alpha0 + 2), HF(U_blur_alpha0 + 3)) * seg;
    return H(F(U_blur_radius) * f32(HF(U_blur_alpha0) - ((s.x + s.y) + s.z)));
}

fn disp_scale() -> vec2f {
    let X = F4(U_shape_xform);
    return select(vec2f(1.0), X.zw, X.z > 0.0);
}
fn tap4(p: vec2f, o: H2, l: f32) -> H4 {
    let x = f32(o.x);
    let y = f32(o.y);
    let a = sample(vec2f(x, y) + p, l);
    let b = sample(vec2f(x, -y) + p, l);
    let c = sample(vec2f(-x, y) + p, l);
    let d = sample(vec2f(-x, -y) + p, l);
    return (((b + a) + c) + d) * H(0.25);
}
fn aberrate(uv: vec2f, off: vec2f, r: H, texel4: H2) -> H4 {
    let l = H(lod(r));
    let o = H2(l) * texel4;
    var acc = H4(H(0.0));
    var w = 1.0;
    for (var k = 0; k < 3; k++) {
        let s = tap4(w * off + uv, o, f32(l));
        let q = select(s.rg, H2(H(0.0)), abs(s.rg) < H2(H(EPS))) / max(s.a, H(EPS));
        acc.r = H(w * f32(q.x) + f32(acc.r));
        acc.g = H((1.0 - w) * f32(q.y) + f32(acc.g));
        acc.a = s.a + acc.a;
        w = w + -0.33333334;
    }
    w = 0.0;
    for (var k = 0; k < 4; k++) {
        let s = tap4(uv - w * off, o, f32(l));
        let q = select(s.gb, H2(H(0.0)), abs(s.gb) < H2(H(EPS))) / max(s.a, H(EPS));
        acc.g = H((1.0 - w) * f32(q.x) + f32(acc.g));
        acc.b = H(w * f32(q.y) + f32(acc.b));
        acc.a = s.a + acc.a;
        w = w + 0.33333334;
    }
    let a = H(f32(acc.a) * 0.14285715);
    let rgb = acc.rgb * H3(H(0.5), H(0.333251953125), H(0.5));
    return H4(rgb.r * a, rgb.g * a, rgb.b, a * a);
}


@fragment fn glass_frag(@builtin(position) pos: vec4f) -> @location(0) H4 {
    let hasC = F(U_flag_c) > 0.5;
    let hasR = F(U_flag_r) > 0.5;
    let hasE = F(U_flag_e) > 0.5;
    let pt = canvas_point(pos);
    let size = vec2f(textureDimensions(tex, 0));
    let uv = (pt - F2(U_capture_origin)) * F(U_points_to_texels) / size;

    let s = scene_sdf(pt, false);
    let d = s.x;
    let fw = max(H(fwidth(f32(d))), H(EPS));
    if (textured() && !covered(pt)) { return H4(H(0.0)); }
    let n = vec2f(s.yz);
    let alpha = s.w * H(saturate(f32(-d / fw) + 0.5));
    let outside = alpha < H(1.0);
    var sh2 = H4(H(0.0));
    if (outside) { sh2 = scene_sdf(pt + F2(U_shadow_offset), true); }
    var ringOp = H(0.0);
    if (hasC) { ringOp = HF(U_ring_shadow_opacity); }
    let ringMask = HF(U_ring_shadow_mask);

    let dm = F4(U_displacement_mat);
    var N = H2(H(dot(n, dm.xy)), H(dot(n, dm.zw)));
    if (F(U_shape_xform + 2) > 0.0) { N = H2(vec2f(N) * F2(U_shape_xform + 2)); }
    let stroke = F(U_stroke_mode) > 0.5;

    var hl = H(0.0);
    let kh = HF(U_key_fill_highlight_height);
    if (hasC && kh > H(0.0)) {
        let eo = HF(U_key_fill_highlight_effect_offset) + d;
        let neo = -eo;
        let hw = fw * H(0.5);
        let skip = (eo >= hw) || select(kh + hw <= neo, alpha >= H(1.0), stroke);
        if (!skip) {
            let ifw = H(1.0) / fw;
            var f = H(1.0);
            var gate = H(1.0) - alpha;
            if (!stroke) {
                let t = H(1.0) - saturate(neo / kh);
                f = mix(select(H(0.0), H(1.0), t != H(0.0)), t, H(0.75));
                gate = saturate(fma(eo + kh, ifw, H(0.5)));
            }
            let m = (f * gate) * saturate(fma(neo, ifw, H(0.5)));
            let sp = HF(U_key_fill_highlight_spread);
            let isp = H(1.0) / max(H(1.0) - sp, H(EPS));
            let dd = dot(H2F(U_key_fill_highlight_dir), H2(n));
            var k = saturate((H2(dd, -dd) - H2(sp)) * H2(isp)) * H2(m);
            k = k / max(H2(HF(U_key_fill_highlight_amount)) * (H2(H(1.0)) - k) + H2(H(1.0)), H2(H(EPS)));
            hl = k.x + k.y;
        }
    }

    var ring = H(0.0);
    if (ringOp > H(0.0) && (alpha > H(0.0) || ringMask < H(1.0))) {
        let rs = scene_sdf(pt + vec2f(H2F(U_ring_shadow_offset)), true);
        let ir = H(1.0) / max(HF(U_ring_shadow_radius), H(EPS));
        let a = ir * rs.x;
        let b = a + HF(U_ring_shadow_stroke_width) * ir;
        let g = saturate(gauss_cdf(a, H(0.1767578125)) - gauss_cdf(b, H(0.1767578125)));
        ring = ((ringOp * rs.w) * g) * mix(H(1.0), alpha, ringMask);
    }

    var shadow = H4(H(0.0));
    if (outside) {
        let sh = (gauss_cdf(H(F(U_shadow_inv_radius) * f32(sh2.x)), H(0.25)) * sh2.w) * HF(U_shadow_opacity);
        if (alpha == H(0.0) && sh < H(EPS) && hl < H(EPS) && ring < H(EPS)) { return H4(H(0.0)); }
        let k = H(F(U_shadow_contribution));
        var sc = H4(bias(U_shadow_cm0), HF(U_shadow_face_opacity));
        if (hasE && F(U_shadow_contribution) > EPS) {
            let off = bevel(HF(U_shadow_amount), HF(U_shadow_inv_height), -(HF(U_shadow_dist_offset) + d));
            let x = unpremul(sample(vec2f(off * N) + uv, lod(HF(U_shadow_blur_radius))));
            sc = H4(rows(U_shadow_cm0, x) * k + bias(U_shadow_cm0), mix(HF(U_shadow_face_opacity), H(1.0), k));
        }
        shadow = sc * sh;
    }

    var body = H4(H(0.0));
    if (alpha > H(0.0)) {
        let negd = -d;
        var r = HF(U_blur_alpha0) * HF(U_blur_radius);
        var uvI = uv;
        if (hasR) {
            let off = bevel(HF(U_inner_refraction_amount), HF(U_inner_refraction_inv_height), negd);
            r = blur_radius(f32(off + d));
            if (hasE) { let q = quantizeToF16(vec2f(f32(off)) * vec2f(f32(N.x), -f32(N.y)) + vec2f(uv.x, 1.0 - uv.y)); uvI = vec2f(q.x, 1.0 - q.y); }
            else { uvI = vec2f(off * N) + uv; }
        }
        var c0: H4;
        let aberr = HF(U_aberration_amount);
        if (hasR && hasE && aberr != H(0.0)) {
            let a = vec2f(H2F(U_aberration_dir));
            let r1 = vec2f(dot(dm.xy, a), a.x * dm.y - a.y * dm.x);
            let r2 = vec2f(dot(dm.zw, a), a.x * dm.w - a.y * dm.z);
            let V = vec2f(dot(r2, n), dot(r1, n)) * disp_scale().yx;
            let offA = bevel(aberr, HF(U_inv_aberration_height), H(f32(negd) - F(U_aberration_offset)));
            c0 = aberrate(uvI, f32(offA) * V, r, H2(H(0.25)) / H2(size));
        } else {
            c0 = sample(uvI, lod(r));
            c0 = H4(flush(c0.rgb), c0.a);
        }
        let base = c0.rgb / max(c0.a, H(EPS));
        var c = H4(base, H(1.0));

        if (hasC && F(U_blur_fill_enabled) > 0.5) {
            let l = lod(HF(U_blur_fill_blur_radius));
            let o = vec2f(H2(H(l) * H(0.25)) / H2(size)) * vec2f(1.0, -1.0);
            let Fb = unpremul((sample(uv - o, l) + sample(o + uv, l)) * H(0.5));
            let dk = HF(U_blur_fill_darken_opacity);
            let lt = HF(U_blur_fill_lighten_opacity);
            let t = (H3(lt) * max(base, Fb) + H3(dk) * min(base, Fb)) + H3(H(1.0) - (dk + lt)) * base;
            c = H4(mix(t, Fb, H3(HF(U_blur_fill_normal_opacity))), H(1.0));
        }
        let refrOp = HF(U_refraction_opacity);
        if (hasR && refrOp > H(0.0)) {
            let off = bevel(HF(U_outer_refraction_amount), HF(U_outer_refraction_inv_height), negd);
            let R = sample(vec2f(off * N) + uv, lod(blur_radius(f32(off + d))));
            let t = ramp(f32(d), F(U_refraction_threshold0), F(U_refraction_threshold1));
            c = mix(c, H4(flush(R.rgb), R.a), H4(refrOp * H(t)));
        }
        let faceOp = HF(U_face_opacity);
        if (faceOp > H(0.0)) { c = H4(mix(c.rgb, face_matrix(c.rgb), H3(faceOp)), c.a); }
        if (hasE) {
            let off = bevel(HF(U_edge_bleed_amount), HF(U_edge_bleed_inv_height), negd);
            let B = unpremul(sample(vec2f(off * N) + uv, lod(HF(U_edge_bleed_blur_radius))));
            let Bc = rows(U_bleed_cm0, B) + bias(U_bleed_cm0);
            let t = H(ramp(f32(d), F(U_edge_bleed_dist0), F(U_edge_bleed_dist1)));
            let L = saturate(dot(c.rgb, H3(H(0.2125), H(0.7154), H(0.0721))));
            let bd = H2F(U_bleed_darken);
            var k = bd.x * L + bd.y;
            k = (k * k) * t;
            c = H4(mix(c.rgb, Bc, H3((k * k) * HF(U_edge_bleed_opacity))), c.a);
        }
        body = c;
    }

    var col = mix(shadow, body, H4(alpha));
    col = col * (H(1.0) - ring) + H4(H(0.0), H(0.0), H(0.0), ring);

    if (hl > H(EPS)) {
        let a = col.a;
        var rgb = col.rgb;
        var src = H3(H(0.0));
        if (a < H(1.0)) {
            src = unpremul(sample(uv, 0.0));
            var sp = src;
            let faceOp = HF(U_face_opacity);
            if (faceOp > H(0.0)) {
                var f = face_matrix(src);
                if (F(U_wants_highlight_bias_correction) > 0.5) {
                    f = select(max(f, src), min(f, src), HF(U_key_fill_highlight_color_bias) < H(0.0));
                }
                sp = mix(src, f, H3(faceOp * hl));
            }
            rgb = sp * (H(1.0) - a) + rgb;
        }
        let b = HF(U_key_fill_highlight_color_bias) * hl;
        let cc = fma(H3(b), fma(H3(H(-2.0)), rgb, H3(H(3.0))), H3(H(1.0))) * rgb;
        let na = H((1.0 - f32(a)) * f32(HF(U_highlight_extension) * hl) + f32(a));
        col = H4(cc - H3(H(1.0) - na) * src, na);
    }
    let hold = HF(U_holding_tone_opacity);
    if (hold > H(0.0)) {
        let t = H(1.0) - saturate((d - HF(U_sdr_shadow_dist0)) * HF(U_sdr_shadow_inv));
        let sa = saturate(col.a);
        col = mix(col, H4(((HF(U_sdr_white_value) * col.rgb) * sa) / max(col.a, H(EPS)), sa), H4(t * hold));
    }
    let cl = HF(U_clamp_limit);
    if (cl > H(0.0)) {
        var x = col.rgb / max(col.a, H(EPS));
        if (F(U_preserve_hue) > 0.5) {
            let m = max(max(x.r, x.g), x.b);
            if (m > cl) { x = H3(cl / m) * x; }
        } else {
            x = clamp(x, H3(H(-0.75)), H3(cl));
        }
        col = H4(x * col.a, col.a);
    }
    return H4(HF(U_edr_scale) * col.rgb, col.a);
}


fn matrix_row(i: i32, x: H3, a: H) -> H {
    return x.r * H(v(i)) + x.g * H(v(i + 1)) + x.b * H(v(i + 2)) + a * H(v(i + 3)) + H(v(i + 4));
}

fn vibrant(srcA: f32, dst: vec4f, clampv: f32, eightBit: bool) -> vec4f {
    let x = H3(dst.rgb / max(dst.a, 1e-06));
    let da = H(dst.a);
    var u = vec3f(H3(matrix_row(0, x, da), matrix_row(5, x, da), matrix_row(10, x, da)));
    let a = saturate(f32(matrix_row(15, x, da)));
    if (clampv > 0.0) { u = clamp(u, vec3f(-0.75), vec3f(clampv)); }
    var c = vec4f(u * a, a) * srcA;
    if (eightBit) { c = round(saturate(c) * 255.0) / 255.0; }
    return dst * (1.0 - c.a) + c;
}

fn bezier_y(x: f32, b: vec4f) -> f32 {
    var lo = 0.0;
    var hi = 1.0;
    var t = x;
    for (var i = 0; i < 24; i++) {
        t = 0.5 * (lo + hi);
        let u = 1.0 - t;
        if (3.0 * u * u * t * b.x + 3.0 * u * t * t * b.z + t * t * t < x) { lo = t; } else { hi = t; }
    }
    let u = 1.0 - t;
    return 3.0 * u * u * t * b.y + 3.0 * u * t * t * b.w + t * t * t;
}

@fragment fn tint_frag(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    let pt = canvas_point(pos);
    let d = f32(scene_sdf(pt, false).x);
    let fw = max(fwidth(d), 0.0001);
    let b = textureLoad(tex, vec2i(pos.xy), 0);
    if (textured() && !covered(pt)) { return b; }
    var g = v(27);
    if (d <= v(22)) { g = v(25); }
    else if (d <= v(23)) { g = mix(v(25), v(26), (d - v(22)) / max(v(23) - v(22), 1e-6)); }
    else if (d <= v(24)) { g = mix(v(26), v(27), bezier_y((d - v(23)) / max(v(24) - v(23), 1e-6), vec4f(v(29), v(30), v(31), v(32)))); }
    let cov = g * saturate(0.5 - (d + v(28)) / fw);
    if (cov <= 0.0) { return b; }
    return vibrant(cov, b, v(20), v(33) > 0.0);
}

fn band(D: f32, fw: f32, height: f32, curvature: f32, spread: f32, dir: f32) -> f32 {
    let t = saturate(D / height);
    return saturate(D / fw + 0.5) * mix(select(0.0, 1.0, t < 1.0), 1.0 - t, curvature) * saturate((height - D) / fw + 0.5)
        * saturate((dir - spread) / max(1.0 - spread, 1e-06));
}
fn gain(I: f32, k: f32) -> f32 { return I / max(fma(-k, I, k + 1.0), 1e-06); }

@fragment fn rim_frag(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    let pt = canvas_point(pos);
    let S = vec4f(scene_sdf(pt, false));
    let il = 1.0 / sqrt(max(dot(S.yz, S.yz), 1e-12));
    let D0 = -(v(33) + S.x);
    let D = select(D0, il * D0, v(40) != 0.0);
    let fw = max(fwidth(D), 0.0001);
    let b = textureLoad(tex, vec2i(pos.xy), 0);
    if (textured() && !covered(pt)) { return b; }
    let dk = dot(vec2f(v(25), v(26)), il * S.yz);
    let I1 = band(D, fw, v(22), v(32), v(23), dk);
    let I2 = band(D, fw, v(27), v(32), v(28), -dk);
    let I3 = band(D, fw, v(34), 1.0, v(35), dk);
    let I4 = band(D, fw, v(37), 1.0, v(38), -dk);
    if (((I2 + I1) + I3) + I4 < 1e-06 || D < -5.0) { return b; }
    let a = (gain(I3, v(36)) + gain(I1, v(24))) * v(45) + (gain(I4, v(39)) + gain(I2, v(29))) * v(49);
    return vibrant(a * v(50), b, v(20), false);
}
