pub(super) type Line = [u8; 16];

#[derive(Clone, Copy, Default)]
pub(super) struct Limits {
    pub(super) outer: u8,
    pub(super) inner: u8,
    pub(super) flat: u8,
    pub(super) steep: u8,
}

fn signed(value: u8) -> i8 {
    (value ^ 128) as i8
}

fn unsigned(value: i8) -> u8 {
    value as u8 ^ 128
}

fn is_near(edge: u8, [p1, p0, q0, q1]: [u8; 4]) -> bool {
    let near = p0.abs_diff(q0);
    near.saturating_add(near)
        .saturating_add(p1.abs_diff(q1) / 2)
        <= edge
}

fn change(from: i8, p0: i8, q0: i8) -> i8 {
    let step = q0.saturating_sub(p0);
    from.saturating_add(step)
        .saturating_add(step)
        .saturating_add(step)
}

fn is_smooth(edge: u8, flat: u8, [p3, p2, p1, p0, q0, q1, q2, q3]: [u8; 8]) -> bool {
    let before = p3.abs_diff(p2).max(p2.abs_diff(p1)).max(p1.abs_diff(p0));
    let after = q3.abs_diff(q2).max(q2.abs_diff(q1)).max(q1.abs_diff(q0));
    (before.max(after) <= flat) & is_near(edge, [p1, p0, q0, q1])
}

fn simple(lines: &mut [Line; 8], edge: u8) {
    let [_, _, p1, p0, q0, q1, _, _] = lines;
    for at in 0..16 {
        let near = [p1[at], p0[at], q0[at], q1[at]];
        let is_near = is_near(edge, near);
        let [p1, a, b, q1] = near.map(signed);
        let step = change(p1.saturating_sub(q1), a, b);
        let step = if is_near { step } else { 0 };
        q0[at] = unsigned(b.saturating_sub(step.saturating_add(4) >> 3));
        p0[at] = unsigned(a.saturating_add(step.saturating_add(3) >> 3));
    }
}

fn between(lines: &mut [Line; 8], edge: u8, limits: Limits) {
    let [l0, l1, l2, l3, l4, l5, l6, l7] = lines;
    for at in 0..16 {
        let all = [
            l0[at], l1[at], l2[at], l3[at], l4[at], l5[at], l6[at], l7[at],
        ];
        let is_smooth = is_smooth(edge, limits.flat, all);
        let [_, _, p1, p0, q0, q1, _, _] = all;
        let is_steep = p1.abs_diff(p0).max(q1.abs_diff(q0)) > limits.steep;
        let [p1, p0, q0, q1] = [p1, p0, q0, q1].map(signed);
        let from = if is_steep { p1.saturating_sub(q1) } else { 0 };
        let step = change(from, p0, q0);
        let step = if is_smooth { step } else { 0 };
        let after = step.saturating_add(4) >> 3;
        l4[at] = unsigned(q0.saturating_sub(after));
        l3[at] = unsigned(p0.saturating_add(step.saturating_add(3) >> 3));
        let far = if is_steep { 0 } else { (after + 1) >> 1 };
        l5[at] = unsigned(q1.saturating_sub(far));
        l2[at] = unsigned(p1.saturating_add(far));
    }
}

fn around(lines: &mut [Line; 8], edge: u8, limits: Limits) {
    let [l0, l1, l2, l3, l4, l5, l6, l7] = lines;
    for at in 0..16 {
        let all = [
            l0[at], l1[at], l2[at], l3[at], l4[at], l5[at], l6[at], l7[at],
        ];
        let is_smooth = is_smooth(edge, limits.flat, all);
        let [_, p2, p1, p0, q0, q1, q2, _] = all;
        let is_steep = p1.abs_diff(p0).max(q1.abs_diff(q0)) > limits.steep;
        let [p2, p1, p0, q0, q1, q2] = [p2, p1, p0, q0, q1, q2].map(signed);
        let step = change(p1.saturating_sub(q1), p0, q0);
        let step = if is_smooth { step } else { 0 };
        let steep = if is_steep { step } else { 0 };
        let ninth = i16::from(if is_steep { 0 } else { step }) * 9;
        let near = ((ninth * 3 + 63) >> 7) as i8;
        let next = ((ninth * 2 + 63) >> 7) as i8;
        let far = ((ninth + 63) >> 7) as i8;
        let after = (steep.saturating_add(4) >> 3) + near;
        let before = (steep.saturating_add(3) >> 3) + near;
        l4[at] = unsigned(q0.saturating_sub(after));
        l3[at] = unsigned(p0.saturating_add(before));
        l5[at] = unsigned(q1.saturating_sub(next));
        l2[at] = unsigned(p1.saturating_add(next));
        l6[at] = unsigned(q2.saturating_sub(far));
        l1[at] = unsigned(p2.saturating_add(far));
    }
}

pub(super) fn smooth(
    lines: &mut [Line],
    limits: Limits,
    is_simple: bool,
    [has_outer, has_inner]: [bool; 2],
) {
    if has_outer && let Some(lines) = lines.first_chunk_mut() {
        if is_simple {
            simple(lines, limits.outer);
        } else {
            around(lines, limits.outer, limits);
        }
    }
    if has_inner {
        for at in (4..lines.len() - 7).step_by(4) {
            if let Some(lines) = lines[at..].first_chunk_mut() {
                if is_simple {
                    simple(lines, limits.inner);
                } else {
                    between(lines, limits.inner, limits);
                }
            }
        }
    }
}

fn shuffle<const TIMES: usize>(lines: &mut [Line; 8]) {
    for _ in 0..TIMES {
        let from = *lines;
        let (one, other) = from.as_flattened().split_at(64);
        let pairs = lines.as_flattened_mut().as_chunks_mut::<2>().0;
        for ((pair, one), other) in pairs.iter_mut().zip(one).zip(other) {
            *pair = [*one, *other];
        }
    }
}

pub(super) fn turn_in(pixels: &[u8], from: impl Fn(usize) -> usize, lines: &mut [Line]) {
    for (column, lines) in lines.as_chunks_mut::<8>().0.iter_mut().enumerate() {
        for row in 0..16 {
            let from = &pixels[from(row) + column * 8..][..8];
            lines[row / 2][row % 2 * 8..][..8].copy_from_slice(from);
        }
        shuffle::<4>(lines);
    }
}

pub(super) fn turn_out(lines: &mut [Line], pixels: &mut [u8], to: impl Fn(usize) -> usize) {
    for (column, lines) in lines.as_chunks_mut::<8>().0.iter_mut().enumerate() {
        shuffle::<3>(lines);
        for row in 0..16 {
            let to = &mut pixels[to(row) + column * 8..][..8];
            to.copy_from_slice(&lines[row / 2][row % 2 * 8..][..8]);
        }
    }
}
