use crate::effects::Packet;
use gpui::{
    Background, ContentMask, FillOptions, FillRule, PaintedPath, PathStyle, ScaledPixels, point, px,
    rgba,
};
use std::rc::Rc;
use tiny_skia_path::{
    LineCap, LineJoin, Path, PathBuilder, PathSegment, PathVerb, Point, Stroke, StrokeDash,
    Transform,
};

const MAX_COORD_BITS: u32 = 1e7_f32.to_bits();
const ABS_MASK: u32 = 0x7fff_ffff;

#[inline(always)]
fn decode_chunk(chunk: &[u8; 28]) -> Option<(u32, [u32; 6])> {
    let words = chunk.as_chunks::<4>().0;
    let verb = u32::from_le_bytes(words[0]);
    let w1 = u32::from_le_bytes(words[1]);
    let w2 = u32::from_le_bytes(words[2]);
    let w3 = u32::from_le_bytes(words[3]);
    let w4 = u32::from_le_bytes(words[4]);
    let w5 = u32::from_le_bytes(words[5]);
    let w6 = u32::from_le_bytes(words[6]);
    let bad = ((w1 & ABS_MASK) > MAX_COORD_BITS)
        | ((w2 & ABS_MASK) > MAX_COORD_BITS)
        | ((w3 & ABS_MASK) > MAX_COORD_BITS)
        | ((w4 & ABS_MASK) > MAX_COORD_BITS)
        | ((w5 & ABS_MASK) > MAX_COORD_BITS)
        | ((w6 & ABS_MASK) > MAX_COORD_BITS);
    if bad {
        return None;
    }
    Some((verb, [w1, w2, w3, w4, w5, w6]))
}

fn decode(commands: &[u8]) -> Option<PathBuilder> {
    let (chunks, tail) = commands.as_chunks::<28>();
    if !tail.is_empty() {
        return None;
    }
    let Some((first, rest)) = chunks.split_first() else {
        return Some(PathBuilder::new());
    };
    let (verb, c) = decode_chunk(first)?;
    if verb != 0 {
        return None;
    }
    let mut path = PathBuilder::with_capacity(chunks.len(), chunks.len() * 2);
    path.move_to(f32::from_bits(c[0]), f32::from_bits(c[1]));
    for chunk in rest {
        let (verb, c) = decode_chunk(chunk)?;
        match verb {
            0 => path.move_to(f32::from_bits(c[0]), f32::from_bits(c[1])),
            1 => path.line_to(f32::from_bits(c[0]), f32::from_bits(c[1])),
            2 => path.quad_to(
                f32::from_bits(c[0]),
                f32::from_bits(c[1]),
                f32::from_bits(c[2]),
                f32::from_bits(c[3]),
            ),
            3 => path.cubic_to(
                f32::from_bits(c[0]),
                f32::from_bits(c[1]),
                f32::from_bits(c[2]),
                f32::from_bits(c[3]),
                f32::from_bits(c[4]),
                f32::from_bits(c[5]),
            ),
            4 => path.close(),
            _ => return None,
        }
    }
    Some(path)
}

#[inline(always)]
fn lerp(a: Point, b: Point, f: f32) -> Point {
    a + (b - a) * Point::from_xy(f, f)
}

#[inline(always)]
fn dist(a: Point, b: Point) -> f32 {
    let dx = a.x - b.x;
    let dy = a.y - b.y;
    (dx * dx + dy * dy).sqrt()
}

#[inline(always)]
fn dist4(p: [Point; 4], q: [Point; 4]) -> [f32; 4] {
    let px = [p[0].x, p[1].x, p[2].x, p[3].x];
    let py = [p[0].y, p[1].y, p[2].y, p[3].y];
    let qx = [q[0].x, q[1].x, q[2].x, q[3].x];
    let qy = [q[0].y, q[1].y, q[2].y, q[3].y];
    let mut out = [0.0f32; 4];
    for i in 0..4 {
        let dx = px[i] - qx[i];
        let dy = py[i] - qy[i];
        out[i] = (dx * dx + dy * dy).sqrt();
    }
    out
}

#[derive(Clone, Copy)]
struct CubicFrame(Point, Point, Point, Point, u8);

impl CubicFrame {
    const ZERO: Self = Self(
        Point { x: 0., y: 0. },
        Point { x: 0., y: 0. },
        Point { x: 0., y: 0. },
        Point { x: 0., y: 0. },
        0,
    );
}

struct CubicScratch {
    stack: [CubicFrame; 16],
    left_acc: [f32; 16],
}

impl CubicScratch {
    const ZERO: Self = Self {
        stack: [CubicFrame::ZERO; 16],
        left_acc: [0.; 16],
    };
}

fn cubic_length(
    a: Point,
    b: Point,
    c: Point,
    d: Point,
    depth: u8,
    scratch: &mut CubicScratch,
) -> f32 {
    let [dab, dbc, dcd, chord] = dist4([a, b, c, a], [b, c, d, d]);
    let polygon = dab + dbc + dcd;
    if depth == 0 || polygon - chord < 0.01 {
        return (polygon + chord) * 0.5;
    }
    let mut sp = 0usize;
    let mut has_left: u16 = 0;
    let mut cur = CubicFrame(a, b, c, d, depth.min(11));
    loop {
        let CubicFrame(ca, cb, cc, cd_pt, rem) = cur;
        let ab = lerp(ca, cb, 0.5);
        let bc = lerp(cb, cc, 0.5);
        let cd = lerp(cc, cd_pt, 0.5);
        let p = lerp(ab, bc, 0.5);
        let q = lerp(bc, cd, 0.5);
        let [l_dab, r_dcd, l_dbc, r_dbc] = dist4([ca, cd, ab, q], [ab, cd_pt, p, cd]);
        let mid = lerp(p, q, 0.5);
        let [l_dcd, r_dab, l_chord, r_chord] = dist4([p, mid, ca, mid], [mid, q, mid, cd_pt]);
        let next = rem - 1;
        let l_poly = l_dab + l_dbc + l_dcd;
        let r_poly = r_dab + r_dbc + r_dcd;
        let l_leaf = next == 0 || l_poly - l_chord < 0.01;
        let r_leaf = next == 0 || r_poly - r_chord < 0.01;
        match (l_leaf, r_leaf) {
            (true, true) => {
                let mut val = (l_poly + l_chord) * 0.5 + (r_poly + r_chord) * 0.5;
                let mut lvl = (rem as usize) & 15;
                while has_left & (1u16 << lvl) != 0 {
                    has_left ^= 1u16 << lvl;
                    val += scratch.left_acc[lvl];
                    lvl = (lvl + 1) & 15;
                }
                if sp == 0 {
                    return val;
                }
                scratch.left_acc[lvl] = val;
                has_left |= 1u16 << lvl;
                sp -= 1;
                cur = scratch.stack[sp & 15];
            }
            (true, false) => {
                scratch.left_acc[(next as usize) & 15] = (l_poly + l_chord) * 0.5;
                has_left |= 1u16 << next;
                cur = CubicFrame(mid, q, cd, cd_pt, next);
            }
            (false, true) => {
                scratch.left_acc[(next as usize) & 15] = (r_poly + r_chord) * 0.5;
                has_left |= 1u16 << next;
                cur = CubicFrame(ca, ab, p, mid, next);
            }
            (false, false) => {
                scratch.stack[sp & 15] = CubicFrame(mid, q, cd, cd_pt, next);
                sp += 1;
                cur = CubicFrame(ca, ab, p, mid, next);
            }
        }
    }
}

#[derive(Clone, Copy)]
enum Edge {
    Line(Point, Point),
    Cubic(Point, Point, Point, Point),
}

impl Edge {
    fn split(self, t: f32) -> (Self, Self) {
        match self {
            Self::Line(a, b) => {
                let mid = lerp(a, b, t);
                (Self::Line(a, mid), Self::Line(mid, b))
            }
            Self::Cubic(a, b, c, d) => {
                let (ab, bc, cd) = (lerp(a, b, t), lerp(b, c, t), lerp(c, d, t));
                let (p, q) = (lerp(ab, bc, t), lerp(bc, cd, t));
                let mid = lerp(p, q, t);
                (Self::Cubic(a, ab, p, mid), Self::Cubic(mid, q, cd, d))
            }
        }
    }

    fn append(self, out: &mut PathBuilder, moved: bool) {
        if moved || out.is_empty() {
            let (Self::Line(p, _) | Self::Cubic(p, ..)) = self;
            out.move_to(p.x, p.y);
        }
        match self {
            Self::Line(_, p) => out.line_to(p.x, p.y),
            Self::Cubic(_, a, b, p) => out.cubic_to(a.x, a.y, b.x, b.y, p.x, p.y),
        }
    }
}

#[derive(Clone, Copy)]
struct ClosedContour {
    index: usize,
    start: f32,
    end: f32,
}

fn close_retained(
    out: &mut PathBuilder,
    contour: Option<usize>,
    closed: &[ClosedContour],
    cursor: &mut usize,
    window: (f32, f32, f32),
) {
    let (start, end, tolerance) = window;
    if let Some(index) = contour {
        while *cursor < closed.len() && closed[*cursor].index < index {
            *cursor += 1;
        }
        if let Some(&c) = closed.get(*cursor)
            && c.index == index
            && start <= c.start + tolerance
            && end + tolerance >= c.end
        {
            out.close();
        }
    }
}

/// A path with the lengths of its edges, which every cut of it needs.
pub(crate) struct Measured {
    path: Path,
    polyline: bool,
    lengths: Vec<f32>,
    closed: Vec<ClosedContour>,
    total: f32,
}

/// The last path that was trimmed. The copies of a loading ring cut the same
/// path one after another.
pub(crate) type Trimmed = Option<(Rc<[u8]>, Measured)>;

fn trim_polyline(
    points: &[Point],
    lengths: &[f32],
    total: f32,
    from: f32,
    to: f32,
) -> Option<Path> {
    let (start, end) = (total * from, total * to);
    let frac = (to - from).clamp(0., 1.);
    let cap = ((lengths.len() as f32 * frac) as usize + 4).min(points.len());
    let mut out = PathBuilder::with_capacity(cap, cap);
    let mut offset = 0.;
    let mut started = false;
    for (i, &length) in lengths.iter().enumerate() {
        if length > 0. {
            if offset >= end {
                break;
            }
            if offset + length > start {
                let a = points[i];
                let b = points[i + 1];
                if offset >= start && end - offset >= length {
                    if !started {
                        out.move_to(a.x, a.y);
                        started = true;
                    }
                    out.line_to(b.x, b.y);
                } else {
                    let t0 = ((start - offset) / length).max(0.);
                    let t1 = ((end - offset) / length).min(1.);
                    let p1 = if t1 < 1. { lerp(a, b, t1) } else { b };
                    let p0 = if t0 > 0. { lerp(a, p1, t0 / t1) } else { a };
                    if !started {
                        out.move_to(p0.x, p0.y);
                        started = true;
                    }
                    out.line_to(p1.x, p1.y);
                }
            }
            offset += length;
        }
    }
    out.finish()
}

fn measure(path: Path) -> Option<Measured> {
    if path.is_empty() {
        return None;
    }
    let verbs = path.verbs();
    let points = path.points();
    if verbs.len() >= 2
        && verbs.len() == points.len()
        && verbs[0] == PathVerb::Move
        && verbs[1..].iter().all(|&v| v == PathVerb::Line)
    {
        let lengths: Vec<f32> = points.windows(2).map(|w| dist(w[0], w[1])).collect();
        let mut total = 0.;
        for &length in &lengths {
            total += length;
        }
        return (total > 0.).then_some(Measured {
            path,
            polyline: true,
            lengths,
            closed: Vec::new(),
            total,
        });
    }
    let mut lengths = Vec::with_capacity(verbs.len());
    let mut closed = Vec::new();
    let mut cubic_scratch = None;
    let mut total = 0.;
    let mut contour_start = 0.;
    let mut contour_index = 0usize;
    let mut in_contour = false;
    let mut pos = Point::default();
    let mut first = pos;
    let mut pts = points.iter();
    for &verb in verbs {
        match verb {
            PathVerb::Move => {
                let &p = pts.next()?;
                if in_contour {
                    contour_index += 1;
                }
                in_contour = true;
                contour_start = total;
                first = p;
                pos = p;
            }
            PathVerb::Line => {
                let &p = pts.next()?;
                if !in_contour {
                    in_contour = true;
                    contour_start = total;
                    first = pos;
                }
                let length = dist(pos, p);
                pos = p;
                lengths.push(length);
                total += length;
            }
            PathVerb::Quad => {
                let &c = pts.next()?;
                let &p = pts.next()?;
                if !in_contour {
                    in_contour = true;
                    contour_start = total;
                    first = pos;
                }
                let a = lerp(pos, c, 2. / 3.);
                let b = lerp(p, c, 2. / 3.);
                let scratch = cubic_scratch.get_or_insert(CubicScratch::ZERO);
                let length = cubic_length(pos, a, b, p, 10, scratch);
                pos = p;
                lengths.push(length);
                total += length;
            }
            PathVerb::Cubic => {
                let &a = pts.next()?;
                let &b = pts.next()?;
                let &p = pts.next()?;
                if !in_contour {
                    in_contour = true;
                    contour_start = total;
                    first = pos;
                }
                let scratch = cubic_scratch.get_or_insert(CubicScratch::ZERO);
                let length = cubic_length(pos, a, b, p, 10, scratch);
                pos = p;
                lengths.push(length);
                total += length;
            }
            PathVerb::Close => {
                if !in_contour {
                    contour_start = total;
                    first = pos;
                }
                let length = dist(pos, first);
                pos = first;
                lengths.push(length);
                total += length;
                closed.push(ClosedContour {
                    index: contour_index,
                    start: contour_start,
                    end: total,
                });
                contour_index += 1;
                in_contour = false;
            }
        }
    }
    (total > 0.).then_some(Measured {
        path,
        polyline: false,
        lengths,
        closed,
        total,
    })
}

fn cut(measured: &Measured, from: f32, to: f32) -> Option<Path> {
    let Measured {
        path,
        polyline,
        lengths,
        closed,
        total,
    } = measured;
    let total = *total;
    let verbs = path.verbs();
    let points = path.points();
    if *polyline {
        return trim_polyline(points, lengths, total, from, to);
    }
    let quad_count = verbs.iter().filter(|&&v| v == PathVerb::Quad).count();
    let (start, end) = (total * from, total * to);
    let window = (start, end, total * f32::EPSILON * 2.);
    let frac = (to - from).clamp(0., 1.);
    let verbs_cap = ((verbs.len() as f32 * frac) as usize + 4).min(verbs.len());
    let out_points = points.len() + quad_count;
    let points_cap = ((out_points as f32 * frac) as usize + 8).min(out_points);
    let mut out = PathBuilder::with_capacity(verbs_cap, points_cap);
    let mut offset = 0.;
    let mut output_contour = None;
    let mut closed_cursor = 0usize;
    let mut contour = 0usize;
    let mut in_contour = false;
    let mut pos = Point::default();
    let mut first = pos;
    let mut pts = points.iter();
    let mut lens = lengths.iter();
    for &verb in verbs {
        if verb == PathVerb::Move {
            let &p = pts.next()?;
            if in_contour {
                contour += 1;
            }
            in_contour = true;
            first = p;
            pos = p;
            continue;
        }
        if !in_contour {
            in_contour = true;
            first = pos;
        }
        let &length = lens.next()?;
        let (next_pos, ctrl1, ctrl2, is_close) = match verb {
            PathVerb::Line => (*pts.next()?, Point::default(), Point::default(), false),
            PathVerb::Quad => {
                let &c = pts.next()?;
                let &p = pts.next()?;
                (p, c, Point::default(), false)
            }
            PathVerb::Cubic => {
                let &a = pts.next()?;
                let &b = pts.next()?;
                let &p = pts.next()?;
                (p, a, b, false)
            }
            PathVerb::Close => (first, Point::default(), Point::default(), true),
            PathVerb::Move => unreachable!(),
        };
        if length > 0. {
            if offset >= end {
                break;
            }
            if offset + length > start {
                let starts_contour = output_contour != Some(contour);
                if starts_contour {
                    close_retained(&mut out, output_contour, closed, &mut closed_cursor, window);
                    output_contour = Some(contour);
                }
                if offset >= start && end - offset >= length {
                    if starts_contour {
                        out.move_to(pos.x, pos.y);
                    }
                    match verb {
                        PathVerb::Line | PathVerb::Close => out.line_to(next_pos.x, next_pos.y),
                        PathVerb::Quad => {
                            let a = lerp(pos, ctrl1, 2. / 3.);
                            let b = lerp(next_pos, ctrl1, 2. / 3.);
                            out.cubic_to(a.x, a.y, b.x, b.y, next_pos.x, next_pos.y);
                        }
                        PathVerb::Cubic => {
                            out.cubic_to(
                                ctrl1.x, ctrl1.y, ctrl2.x, ctrl2.y, next_pos.x, next_pos.y,
                            );
                        }
                        PathVerb::Move => unreachable!(),
                    }
                } else {
                    let edge = match verb {
                        PathVerb::Line | PathVerb::Close => Edge::Line(pos, next_pos),
                        PathVerb::Quad => Edge::Cubic(
                            pos,
                            lerp(pos, ctrl1, 2. / 3.),
                            lerp(next_pos, ctrl1, 2. / 3.),
                            next_pos,
                        ),
                        PathVerb::Cubic => Edge::Cubic(pos, ctrl1, ctrl2, next_pos),
                        PathVerb::Move => unreachable!(),
                    };
                    let t0 = ((start - offset) / length).max(0.);
                    let t1 = ((end - offset) / length).min(1.);
                    let part = if t1 < 1. { edge.split(t1).0 } else { edge };
                    let part = if t0 > 0. { part.split(t0 / t1).1 } else { part };
                    part.append(&mut out, starts_contour);
                }
            }
            offset += length;
        }
        pos = next_pos;
        if is_close {
            contour += 1;
            in_contour = false;
        }
    }
    close_retained(&mut out, output_contour, closed, &mut closed_cursor, window);
    out.finish()
}

/// An area in the coordinates of its path, and the rule to fill it by.
pub(crate) type Outline = (Path, FillRule);

/// How finely curves of a stroke are followed under a transform.
pub(crate) fn stroke_scale([a, b, c, d, ..]: [f32; 6]) -> f32 {
    a.hypot(b).max(c.hypot(d)).clamp(1., 64.)
}

/// Returns the area that a path paints, or None for an invalid path. Nothing
/// to paint is Some(None).
/// A stroke depends on the transform only through its scale.
pub(crate) fn outline(
    commands: &Rc<[u8]>,
    style: &[u8],
    affine: [f32; 6],
    trimmed: &mut Trimmed,
) -> Option<Option<Outline>> {
    let mut input = Packet(style);
    let paint = input.word()?;
    input.word()?;
    let width = input.scalar()?;
    let line_cap = match input.word()? {
        0 => LineCap::Butt,
        1 => LineCap::Round,
        2 => LineCap::Square,
        _ => return None,
    };
    let line_join = match input.word()? {
        0 => LineJoin::Miter,
        1 => LineJoin::Round,
        2 => LineJoin::Bevel,
        _ => return None,
    };
    let rule = match input.word()? {
        0 => FillRule::NonZero,
        1 => FillRule::EvenOdd,
        _ => return None,
    };
    let miter_limit = input.scalar()?;
    let from = input.scalar()?.clamp(0., 1.);
    let to = input.scalar()?.clamp(0., 1.);
    let phase = input.scalar()?;
    let count = input.word()? as usize;
    if count > 4096
        || input.0.len() != count * 4
        || paint > 1
        || commands.len() > 262144 * 28
        || !affine.iter().all(|x| x.is_finite())
    {
        return None;
    }
    let dash = if count > 0 {
        let mut lengths = (0..count)
            .map(|_| input.scalar())
            .collect::<Option<Vec<_>>>()?;
        if count % 2 == 1 {
            lengths.extend_from_within(..);
        }
        Some(StrokeDash::new(lengths, phase)?)
    } else {
        None
    };
    let trims = paint == 1 && width > 0. && from < to && (from > 0. || to < 1.);
    let mut path = if trims {
        if !matches!(trimmed, Some((last, _)) if Rc::ptr_eq(last, commands)) {
            *trimmed = decode(commands)?
                .finish()
                .and_then(measure)
                .map(|measured| (commands.clone(), measured));
        }
        let Some(part) = trimmed.as_ref().and_then(|(_, path)| cut(path, from, to)) else {
            return Some(None);
        };
        part
    } else {
        let Some(path) = decode(commands)?.finish() else {
            return Some(None);
        };
        path
    };
    if paint == 1 {
        if width <= 0. || from >= to {
            return Some(None);
        }
        let scale = stroke_scale(affine);
        if let Some(dash) = dash {
            let Some(parts) = path.dash(&dash, scale) else {
                return Some(None);
            };
            path = parts;
        }
        let stroke = Stroke {
            width,
            line_cap,
            line_join,
            miter_limit,
            dash: None,
        };
        let outline = path.stroke(&stroke, scale);
        return Some(outline.map(|path| (path, FillRule::NonZero)));
    }
    Some(Some((path, rule)))
}

fn fill(
    path: &Path,
    fill_rule: FillRule,
    mask: ContentMask<ScaledPixels>,
    background: Background,
) -> Option<PaintedPath> {
    let mut builder =
        gpui::PathBuilder::fill().with_style(PathStyle::Fill(FillOptions { fill_rule }));
    let at = |p: Point| point(px(p.x), px(p.y));
    for segment in path.segments() {
        match segment {
            PathSegment::MoveTo(p) => builder.move_to(at(p)),
            PathSegment::LineTo(p) => builder.line_to(at(p)),
            PathSegment::QuadTo(c, p) => builder.curve_to(at(p), at(c)),
            PathSegment::CubicTo(a, b, p) => builder.cubic_bezier_to(at(p), at(a), at(b)),
            PathSegment::Close => builder.close(),
        }
    }
    let clip = ContentMask {
        bounds: mask.bounds.map(|v| px(v.0)),
    };
    Some(PaintedPath::new(builder.build().ok()?, 1., clip, background))
}

/// Builds the tiles of an outline, or None if it leaves the range of numbers.
pub(crate) fn build(
    (path, fill_rule): Outline,
    color: u32,
    [a, b, c, d, tx, ty]: [f32; 6],
    mask: ContentMask<ScaledPixels>,
) -> Option<PaintedPath> {
    let path = path.transform(Transform::from_row(a, b, c, d, tx, ty))?;
    fill(&path, fill_rule, mask, rgba(color).into())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn trim(path: &Path, from: f32, to: f32) -> Option<Path> {
        cut(&measure(path.clone())?, from, to)
    }

    #[test]
    fn trim_crosses_contours_without_joining_them() {
        let mut path = PathBuilder::new();
        for y in [10., 30.] {
            path.move_to(10., y);
            path.line_to(90., y);
        }
        let part = trim(&path.finish().unwrap(), 0.25, 0.875).unwrap();
        assert_eq!(
            part.points(),
            &[
                Point::from_xy(50., 10.),
                Point::from_xy(90., 10.),
                Point::from_xy(10., 30.),
                Point::from_xy(70., 30.)
            ]
        );
    }

    #[test]
    fn trim_cuts_a_cubic_at_its_parameter_like_core_animation() {
        let mut path = PathBuilder::new();
        path.move_to(0., 0.);
        path.cubic_to(0., 0., 0., 0., 100., 0.);
        let part = trim(&path.finish().unwrap(), 0.25, 0.75).unwrap();
        assert!((part.points().first().unwrap().x - 1.5625).abs() < 0.01);
        assert!((part.points().last().unwrap().x - 42.1875).abs() < 0.01);
    }

    #[test]
    fn copies_of_a_ring_measure_their_path_once() {
        let commands = |rows: &[(u32, [f32; 6])]| -> Rc<[u8]> {
            rows.iter()
                .flat_map(|(verb, p)| [*verb].into_iter().chain(p.map(f32::to_bits)))
                .flat_map(u32::to_le_bytes)
                .collect()
        };
        let ring = commands(&[
            (0, [32., 1., 0., 0., 0., 0.]),
            (3, [49.120827, 1., 63., 14.879172, 63., 32.]),
            (3, [63., 49.120827, 49.120827, 63., 32., 63.]),
            (3, [14.879172, 63., 1., 49.120827, 1., 32.]),
            (3, [1., 14.879172, 14.879172, 1., 32., 1.]),
        ]);
        let line = commands(&[
            (0, [0.; 6]),
            (1, [80., 0., 0., 0., 0., 0.]),
            (1, [80., 60., 0., 0., 0., 0.]),
        ]);
        let draw = |path: &Rc<[u8]>, copy: usize, trimmed: &mut Trimmed| {
            let (sin, cos) = (copy as f32 * 0.2).sin_cos();
            let from = copy as f32 * 0.001;
            let style = [
                1,
                0,
                2f32.to_bits(),
                1,
                0,
                0,
                10f32.to_bits(),
                from.to_bits(),
                0.0333f32.to_bits(),
                0,
                0,
            ]
            .map(u32::to_le_bytes);
            let turned = [2. * cos, 2. * sin, -2. * sin, 2. * cos, 9., 9.];
            outline(path, style.as_flattened(), turned, trimmed)
                .unwrap()
                .unwrap()
        };
        let mut trimmed = None;
        for path in [&ring, &line, &ring] {
            for copy in 0..30 {
                assert_eq!(draw(path, copy, &mut trimmed), draw(path, copy, &mut None));
            }
        }

        // The kept measurement is what the next copy cuts.
        trimmed = Some((
            ring.clone(),
            measure(decode(&line).unwrap().finish().unwrap()).unwrap(),
        ));
        assert_eq!(draw(&ring, 3, &mut trimmed), draw(&line, 3, &mut None));
        assert_eq!(draw(&line, 3, &mut trimmed), draw(&line, 3, &mut None));
        assert_eq!(draw(&ring, 3, &mut trimmed), draw(&ring, 3, &mut None));
    }

    #[test]
    fn trim_includes_closing_edge() {
        let path =
            PathBuilder::from_rect(tiny_skia_path::Rect::from_xywh(0., 0., 20., 20.).unwrap());
        let part = trim(&path, 0.75, 1.).unwrap();
        assert_eq!(
            part.points(),
            &[Point::from_xy(0., 20.), Point::from_xy(0., 0.)]
        );
    }

    #[test]
    fn trim_keeps_a_fully_retained_contour_closed() {
        let mut path = PathBuilder::new();
        path.move_to(16., 16.);
        path.line_to(36., 16.);
        path.line_to(36., 36.);
        path.line_to(16., 36.);
        path.close();
        path.move_to(20., 50.);
        path.line_to(100., 50.);
        let part = trim(&path.finish().unwrap(), 0., 0.5).unwrap();
        assert!(
            part.segments()
                .any(|segment| matches!(segment, PathSegment::Close))
        );
    }

    #[test]
    fn trim_keeps_a_complete_middle_contour_closed() {
        let mut path = PathBuilder::new();
        path.move_to(10., 50.);
        path.line_to(90., 50.);
        path.move_to(16., 16.);
        path.line_to(36., 16.);
        path.line_to(36., 36.);
        path.line_to(16., 36.);
        path.close();
        path.move_to(10., 60.);
        path.line_to(90., 60.);
        let part = trim(&path.finish().unwrap(), 1. / 3., 2. / 3.).unwrap();
        assert!(
            part.segments()
                .any(|segment| matches!(segment, PathSegment::Close))
        );
    }

    #[test]
    fn trim_leaves_a_partially_retained_closed_contour_open() {
        let path =
            PathBuilder::from_rect(tiny_skia_path::Rect::from_xywh(0., 0., 20., 20.).unwrap());
        let part = trim(&path, 0., 0.5).unwrap();
        assert!(
            !part
                .segments()
                .any(|segment| matches!(segment, PathSegment::Close))
        );
    }

    #[test]
    fn trim_keeps_explicit_return_to_start_closed_only_when_the_contour_is_closed() {
        let make = |closed| {
            let mut path = PathBuilder::new();
            path.move_to(16., 16.);
            path.line_to(36., 16.);
            path.line_to(36., 36.);
            path.line_to(16., 36.);
            path.line_to(16., 16.);
            if closed {
                path.close();
            }
            path.finish().unwrap()
        };
        let closed = trim(&make(true), 0., 1.).unwrap();
        assert!(
            closed
                .segments()
                .any(|segment| matches!(segment, PathSegment::Close))
        );
        let open = trim(&make(false), 0., 1.).unwrap();
        assert!(
            !open
                .segments()
                .any(|segment| matches!(segment, PathSegment::Close))
        );
    }

    #[test]
    fn raster_of_fully_retained_closed_contour_matches_untrimmed_stroke() {
        use tiny_skia::{FillRule, Paint, Pixmap, Stroke, Transform};
        use tiny_skia_path::{LineCap, LineJoin};

        let mut square = PathBuilder::new();
        square.move_to(16., 16.);
        square.line_to(36., 16.);
        square.line_to(36., 36.);
        square.line_to(16., 36.);
        square.close();
        let original = square.finish().unwrap();
        let mut combined = PathBuilder::new();
        combined.move_to(16., 16.);
        combined.line_to(36., 16.);
        combined.line_to(36., 36.);
        combined.line_to(16., 36.);
        combined.close();
        combined.move_to(20., 50.);
        combined.line_to(100., 50.);
        let trimmed = trim(&combined.finish().unwrap(), 0., 0.5).unwrap();
        let stroke = Stroke {
            width: 8.,
            line_cap: LineCap::Butt,
            line_join: LineJoin::Miter,
            miter_limit: 4.,
            dash: None,
        };
        let rasterize = |path: &Path| {
            let outline = path.stroke(&stroke, 1.).unwrap();
            let mut pixmap = Pixmap::new(120, 60).unwrap();
            pixmap.fill_path(
                &outline,
                &Paint::default(),
                FillRule::Winding,
                Transform::identity(),
                None,
            );
            pixmap.data().to_vec()
        };
        assert_eq!(rasterize(&trimmed), rasterize(&original));
    }

    #[test]
    fn reject_invalid_commands() {
        let mut bytes = [0; 56];
        bytes[28] = 5;
        assert!(decode(&bytes).is_none());
        bytes[28] = 3;
        assert!(decode(&bytes[..55]).is_none());
        bytes[32..36].copy_from_slice(&f32::INFINITY.to_le_bytes());
        assert!(decode(&bytes).is_none());
    }

    #[test]
    fn decode_coordinate_bounds_and_unused_slots() {
        let mut bytes = [0u8; 56];
        bytes[4..8].copy_from_slice(&(-1e7_f32).to_le_bytes());
        bytes[8..12].copy_from_slice(&1e7_f32.to_le_bytes());
        bytes[12..16].copy_from_slice(&(-0.0_f32).to_le_bytes());
        bytes[28] = 4;
        assert!(decode(&bytes).is_some());
        bytes[52..56].copy_from_slice(&f32::from_bits(1e7_f32.to_bits() + 1).to_le_bytes());
        assert!(decode(&bytes).is_none());
        bytes[52..56].copy_from_slice(&f32::NAN.to_le_bytes());
        assert!(decode(&bytes).is_none());
        let mut bad_start = [0u8; 28];
        bad_start[0] = 1;
        assert!(decode(&bad_start).is_none());
    }
}
