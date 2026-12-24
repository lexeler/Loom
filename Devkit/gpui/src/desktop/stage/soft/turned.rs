use std::{array, mem, ops::Range};
use tiny_skia::{FillRule, FilterQuality, Mask, Paint, Path, PathBuilder, Pattern, Pixmap, Rect, SpreadMode, Transform};

const LANES: usize = 8;
const SAMPLES: i32 = 4;
const PARTS: i32 = 64;
const NEARLY_ZERO: f32 = 1. / 4096.;
const MOST_SIDE: u32 = 8191;
const MOST_STEP: f32 = 64.;
const MOST_INDEX: usize = 1 << 22;
const MOST_START: f32 = 1_048_576.;
const WHOLE_FLOATS: f32 = 12_582_912.;
const CELL_BITS: u32 = 0x3f_ffff;
const LEVEL: f32 = 1. / 255.;

type Lane = [f32; LANES];
type Corners = [[u32; LANES]; 4];

struct Source<'a> {
    pixels: &'a [[u8; 4]],
    width: usize,
    last: [f32; 2],
}

#[inline(always)]
fn whole(at: f32) -> f32 {
    let near = at + WHOLE_FLOATS - WHOLE_FLOATS;
    near - if near > at { 1. } else { 0. }
}

#[inline(always)]
fn within(at: f32, last: f32) -> f32 {
    let at = if at > 0. { at } else { 0. };
    if at < last { at } else { last }
}

#[inline(always)]
fn cells(at: &Lane, last: f32) -> [[u32; LANES]; 2] {
    let cell = |at: f32| (whole(within(at, last)) + WHOLE_FLOATS).to_bits() & CELL_BITS;
    [array::from_fn(|i| cell(at[i] - 0.5)), array::from_fn(|i| cell(at[i] - 0.5 + 1.))]
}

impl Source<'_> {
    #[inline(always)]
    fn inner_corners(&self, across: &Lane, down: &Lane) -> Option<Corners> {
        let is_inside = |at: &Lane, last: f32| [at[0], at[LANES - 1]].iter().all(|at| *at >= 1. && *at <= last - 1.);
        if self.pixels.len() > MOST_INDEX || !is_inside(across, self.last[0]) || !is_inside(down, self.last[1]) {
            return None;
        }
        let width = self.width as f32;
        let (mut at, mut other) = ([0; LANES], 0);
        for i in 0..LANES {
            let (x, y) = (across[i] - 0.5, down[i] - 0.5);
            let (column, row) = (whole(x), whole(y));
            at[i] = (row * width + column + WHOLE_FLOATS).to_bits() & CELL_BITS;
            other |= (whole(x + 1.) - column).to_bits() ^ 1f32.to_bits();
            other |= (whole(y + 1.) - row).to_bits() ^ 1f32.to_bits();
        }
        if other != 0 {
            return None;
        }
        let below = self.pixels.get(self.width..)?;
        let mut corners = [[0; LANES]; 4];
        for i in 0..LANES {
            let at = at[i] as usize;
            let ([a, b], [c, d]) = (self.pixels.get(at..at + 2)?.first_chunk()?, below.get(at..at + 2)?.first_chunk()?);
            corners[0][i] = u32::from_le_bytes(*a);
            corners[1][i] = u32::from_le_bytes(*b);
            corners[2][i] = u32::from_le_bytes(*c);
            corners[3][i] = u32::from_le_bytes(*d);
        }
        Some(corners)
    }

    #[inline(always)]
    fn corners(&self, across: &Lane, down: &Lane) -> Corners {
        let ([left, right], [above, below]) = (cells(across, self.last[0]), cells(down, self.last[1]));
        [(above, left), (above, right), (below, left), (below, right)].map(|(rows, columns)| {
            array::from_fn(|i| u32::from_le_bytes(self.pixels[rows[i] as usize * self.width + columns[i] as usize]))
        })
    }
}

#[inline(always)]
fn shares(at: &Lane) -> [Lane; 2] {
    let far: Lane = array::from_fn(|i| at[i] + 0.5 - whole(at[i] + 0.5));
    [array::from_fn(|i| 1. - far[i]), far]
}

#[inline(always)]
fn is_even([a, b, c, d]: &Corners) -> bool {
    (0..LANES).fold(0, |other, i| other | (a[i] ^ b[i]) | (a[i] ^ c[i]) | (a[i] ^ d[i])) == 0
}

#[inline(always)]
fn mix(corners: &Corners, across: &Lane, down: &Lane, covers: Option<[Lane; 2]>) -> [u32; LANES] {
    let ([left, right], [above, below]) = (shares(across), shares(down));
    let weights = [(left, above), (right, above), (left, below), (right, below)].map(|(x, y)| -> Lane { array::from_fn(|i| x[i] * y[i]) });
    let mut mixed = [0; LANES];
    for shift in [0, 8, 16, 24] {
        let mut color: Lane = [0.; LANES];
        for (pixels, weights) in corners.iter().zip(&weights) {
            for i in 0..LANES {
                color[i] += weights[i] * ((pixels[i] >> shift & 255) as i32 as f32 * LEVEL);
            }
        }
        for cover in covers.iter().flatten() {
            for i in 0..LANES {
                color[i] *= cover[i];
            }
        }
        for i in 0..LANES {
            mixed[i] |= ((within(color[i], 1.) * 255. + WHOLE_FLOATS).to_bits() & 255) << shift;
        }
    }
    mixed
}

type Line = [[f32; 2]; 2];

struct Edge {
    rows: Range<i32>,
    x: i32,
    step: i32,
}

impl Edge {
    fn new(line: Line) -> Self {
        let [mut start, mut end] = line.map(|at| at.map(|side| (side * (SAMPLES * PARTS) as f32) as i32));
        if start[1] > end[1] {
            mem::swap(&mut start, &mut end);
        }
        let rows = [start, end].map(|at| (at[1] + PARTS / 2) / PARTS);
        if rows[0] == rows[1] {
            return Self { rows: 0..0, x: 0, step: 0 };
        }
        let slope = (i64::from(end[0] - start[0]) << 16) / i64::from(end[1] - start[1]);
        let step = slope.clamp(i32::MIN.into(), i32::MAX.into()) as i32;
        let into = rows[0] * PARTS + PARTS / 2 - start[1];
        let x = start[0] + (i64::from(step) * i64::from(into) >> 16) as i32;
        Self { rows: rows[0]..rows[1], x: x << 10, step }
    }

    fn next(&mut self, row: i32) -> Option<usize> {
        if !self.rows.contains(&row) {
            return None;
        }
        let x = self.x;
        self.x = x.wrapping_add(self.step);
        Some((x.wrapping_add(1 << 15) >> 16).max(0) as usize)
    }
}

fn cover_span(covers: &mut [u8], [start, end]: [usize; 2], full: u8) {
    const SIDE: usize = SAMPLES as usize;
    let ([first, last], [into, past]) = ([start / SIDE, end / SIDE], [start % SIDE, end % SIDE]);
    if first == last {
        covers[first] += ((past - into) * 16) as u8;
        return;
    }
    let inner = if into > 0 { first + 1 } else { first };
    if into > 0 {
        covers[first] += ((SIDE - into) * 16) as u8;
    }
    for cover in &mut covers[inner..last] {
        *cover += full;
    }
    if past > 0 {
        covers[last] += (past * 16) as u8;
    }
}

fn cross([from, to]: Line, axis: usize, at: f32) -> f32 {
    let other = 1 - axis;
    if (to[axis] - from[axis]).abs() <= NEARLY_ZERO {
        return (from[other] + to[other]) * 0.5;
    }
    let [x0, y0, x1, y1] = [from[other], from[axis], to[other], to[axis]].map(f64::from);
    (x0 + (f64::from(at) - y0) * (x1 - x0) / (y1 - y0)).clamp(x0.min(x1), x0.max(x1)) as f32
}

fn add_edges(edges: &mut Vec<Edge>, line: Line, [right, bottom]: [f32; 2]) {
    let [upper, lower] = if line[0][1] < line[1][1] { [0, 1] } else { [1, 0] };
    if line[lower][1] <= 0. || line[upper][1] >= bottom {
        return;
    }
    let mut cut = line;
    if line[upper][1] < 0. {
        cut[upper] = [cross(line, 1, 0.), 0.];
    }
    if line[lower][1] > bottom {
        cut[lower] = [cross(line, 1, bottom), bottom];
    }
    let [near, far] = if line[0][0] < line[1][0] { cut } else { [cut[1], cut[0]] };
    if far[0] <= 0. || near[0] >= right {
        let side = if far[0] <= 0. { 0. } else { right };
        edges.push(Edge::new([[side, near[1]], [side, far[1]]]));
        return;
    }
    let mut inner = [near, far];
    if near[0] < 0. {
        inner[0] = [0., cross(cut, 0, 0.)];
        edges.push(Edge::new([[0., near[1]], inner[0]]));
    }
    if far[0] > right {
        inner[1] = [right, cross(cut, 0, right)];
        edges.push(Edge::new([inner[1], [right, far[1]]]));
    }
    edges.push(Edge::new(inner));
}

fn covers(path: &Path, [width, height]: [u32; 2]) -> Option<Vec<u8>> {
    let &[a, b, c, d] = path.points() else { return None };
    let (bounds, size) = (path.bounds(), [width, height].map(|side| side as f32));
    let (width, mut covers) = (width as usize, vec![0; width as usize * height as usize]);
    if bounds.width().min(bounds.height()) <= NEARLY_ZERO {
        return Some(covers);
    }
    let mut edges = Vec::with_capacity(12);
    for (from, to) in [(a, b), (b, c), (c, d), (d, a)] {
        add_edges(&mut edges, [from, to].map(|at| [at.x, at.y]), size);
    }
    let [top, bottom] = [bounds.top(), bounds.bottom().ceil()].map(|side| side.clamp(0., size[1]) as i32 * SAMPLES);
    for row in top..bottom {
        let mut ends = edges.iter_mut().filter_map(|edge| edge.next(row));
        if let (Some(one), Some(two)) = (ends.next(), ends.next()) && one != two {
            let line = &mut covers[(row / SAMPLES) as usize * width..][..width];
            let full = if row % SAMPLES == SAMPLES - 1 { 63 } else { 64 };
            cover_span(line, [one.min(two), one.max(two)].map(|end| end.min(width * SAMPLES as usize)), full);
        }
    }
    Some(covers)
}

fn plain(picture: &Pixmap, [width, height]: [u32; 2], place: Transform, path: &Path, clips: Option<&Mask>) -> Option<Pixmap> {
    let mut map = Pixmap::new(width, height)?;
    let shader = Pattern::new(picture.as_ref(), SpreadMode::Pad, FilterQuality::Bilinear, 1., place);
    map.fill_path(path, &Paint { shader, anti_alias: true, ..Paint::default() }, FillRule::Winding, Transform::identity(), clips);
    Some(map)
}

fn inverse(place: Transform, path: &Path, size: [u32; 2]) -> Option<Transform> {
    let bounds = path.bounds();
    let is_near = [bounds.left(), bounds.top(), bounds.right(), bounds.bottom()].iter().all(|side| side.abs() < MOST_START);
    place.invert().filter(|from| {
        let steps = [from.sx, from.kx, from.ky, from.sy];
        let is_even = steps.iter().all(|step| step.abs() < MOST_STEP) && [from.tx, from.ty].iter().all(|start| start.abs() < MOST_START);
        is_near && is_even && !from.is_translate() && !from.is_identity() && size[0].max(size[1]) <= MOST_SIDE
    })
}

pub(super) fn draw(picture: &Pixmap, [width, height]: [u32; 2], turn: Transform, view: Transform, clips: Option<&Mask>) -> Option<Pixmap> {
    let place = turn.post_concat(view);
    let path = PathBuilder::from_rect(Rect::from_xywh(0., 0., picture.width() as f32, picture.height() as f32)?).transform(turn)?;
    let Some(path) = path.transform(view) else { return Pixmap::new(width, height) };
    let Some(from) = inverse(place, &path, [width, height]) else {
        return plain(picture, [width, height], place, &path, clips);
    };
    let covers = covers(&path, [width, height])?;
    let mut map = Pixmap::new(width, height)?;
    let last = [picture.width(), picture.height()].map(|side| (side as f32).next_down());
    let source = Source { pixels: picture.data().as_chunks::<4>().0, width: picture.width() as usize, last };
    let width = width as usize;
    let rows = map.data_mut().as_chunks_mut::<4>().0.chunks_exact_mut(width).zip(covers.chunks_exact(width));
    for (y, (target, covers)) in rows.enumerate() {
        let down = y as f32 + 0.5;
        let [start_x, start_y] = [down * from.kx + from.tx, down * from.sy + from.ty];
        let clips = clips.map(|clips| &clips.data()[y * width..][..width]);
        for (at, (pixels, covers)) in target.chunks_mut(LANES).zip(covers.chunks(LANES)).enumerate() {
            let mut cover = [0; LANES];
            cover[..covers.len()].copy_from_slice(covers);
            if cover == [0; LANES] {
                continue;
            }
            let first = (at * LANES) as f32;
            let columns: Lane = array::from_fn(|i| first + (i as f32 + 0.5));
            let across = array::from_fn(|i| columns[i] * from.sx + start_x);
            let down = array::from_fn(|i| columns[i] * from.ky + start_y);
            let corners = source.inner_corners(&across, &down).unwrap_or_else(|| source.corners(&across, &down));
            let mut clip = [255; LANES];
            if let Some(clips) = clips {
                clip[..covers.len()].copy_from_slice(&clips[at * LANES..][..covers.len()]);
            }
            let is_whole = cover == [255; LANES] && clip == [255; LANES];
            let mixed = if is_whole && is_even(&corners) {
                corners[0]
            } else {
                let parts = if is_whole { None } else { Some([array::from_fn(|i| f32::from(clip[i]) / 255.), array::from_fn(|i| f32::from(cover[i]) * LEVEL)]) };
                mix(&corners, &across, &down, parts)
            };
            for (pixel, mixed) in pixels.iter_mut().zip(mixed) {
                *pixel = mixed.to_le_bytes();
            }
        }
    }
    Some(map)
}

#[cfg(test)]
mod tests {
    use super::*;
    use super::super::stretch::tests::Random;

    fn slow(picture: &Pixmap, [width, height]: [u32; 2], turn: Transform, view: Transform, clips: Option<&Mask>) -> Option<Pixmap> {
        let path = PathBuilder::from_rect(Rect::from_xywh(0., 0., picture.width() as f32, picture.height() as f32)?).transform(turn)?;
        let mut map = Pixmap::new(width, height)?;
        let shader = Pattern::new(picture.as_ref(), SpreadMode::Pad, FilterQuality::Bilinear, 1., turn);
        map.fill_path(&path, &Paint { shader, anti_alias: true, ..Paint::default() }, FillRule::Winding, view, clips);
        Some(map)
    }

    fn both(picture: &Pixmap, size: [u32; 2], turn: Transform, view: Transform, clips: Option<&Mask>) -> [Option<Vec<u8>>; 2] {
        [slow(picture, size, turn, view, clips), draw(picture, size, turn, view, clips)].map(|map| map.map(Pixmap::take))
    }

    fn is_fast(picture: &Pixmap, size: [u32; 2], turn: Transform, view: Transform) -> bool {
        let path = PathBuilder::from_rect(Rect::from_xywh(0., 0., picture.width() as f32, picture.height() as f32).unwrap());
        let path = path.transform(turn).and_then(|path| path.transform(view));
        path.is_some_and(|path| inverse(turn.post_concat(view), &path, size).is_some())
    }

    #[test]
    fn random_pictures_are_turned_to_the_same_bytes() {
        let mut random = Random(5);
        let (mut painted, mut fast_rounds) = (0, 0);
        for round in 0..4000 {
            let most = random.pick(&[1, 4, 40, 200]);
            let sides = [(); 2].map(|()| 1 + random.below(most));
            let mut picture = random.picture(sides[0], sides[1]);
            if random.below(3) == 0 {
                let color = random.picture(1, 1).pixels()[0];
                let end = random.below(sides[0] * sides[1] + 1) as usize;
                picture.pixels_mut()[..end].fill(color);
            }
            let size = [(); 2].map(|()| 1 + random.below(150));
            let scale = random.pick(&[1., 2., 1.25, 0.3]);
            let free = random.between(-7., 7.);
            let (sin, cos) = random.pick(&[0., 90_f32.to_radians(), 180_f32.to_radians(), 0.004, free]).sin_cos();
            let zoom = random.pick(&[1., -1., 0.4, 3.7, 0., 1e-3, 1e-7, 300., 1e6]);
            let (down, skew) = (random.pick(&[zoom, zoom, -zoom, 1.3]), random.pick(&[0., 0., 0.6]));
            let middle = size.map(|side| random.between(-20., side as f32 / scale + 20.));
            let turn = Transform::from_row(cos * zoom, sin * zoom, -sin * down + skew, cos * down, middle[0], middle[1]);
            let turn = turn.pre_scale(1. / scale, 1. / scale).pre_translate(sides[0] as f32 / -2., sides[1] as f32 / -2.);
            let view = Transform::from_row(scale, 0., 0., scale, random.between(-9., 0.), random.between(-9., 0.).floor());
            let clips = (random.below(3) == 0).then(|| {
                let mut clips = Mask::new(size[0], size[1]).unwrap();
                let hole = PathBuilder::from_circle(random.between(0., 100.), random.between(0., 100.), random.between(1., 90.)).unwrap();
                clips.fill_path(&hole, FillRule::Winding, true, Transform::identity());
                clips
            });
            let [slow, fast] = both(&picture, size, turn, view, clips.as_ref());
            let is_painted = slow.as_ref().is_some_and(|map| map.iter().any(|byte| *byte > 0));
            painted += usize::from(is_painted);
            fast_rounds += usize::from(is_painted && is_fast(&picture, size, turn, view));
            assert!(slow == fast, "round {round}: {sides:?} to {size:?}, {turn:?}, {view:?}");
        }
        assert!(painted > 1000 && fast_rounds > 1000, "{painted} painted, {fast_rounds} of them in the fast loop");
    }

    #[test]
    fn plain_turns_mirrors_and_cut_pictures_take_the_fast_loop() {
        let mut random = Random(21);
        let picture = random.picture(30, 20);
        let mut cover = Mask::new(60, 50).unwrap();
        cover.fill_path(&PathBuilder::from_circle(30., 25., 14.5).unwrap(), FillRule::Winding, true, Transform::identity());
        assert!([0, 255].iter().all(|level| cover.data().contains(level)) && cover.data().iter().any(|level| (1..255).contains(level)));
        let sides = [(0., -1., 1., 0.), (-1., 0., 0., -1.), (0., 1., -1., 0.), (-1., 0., 0., 1.), (1., 0., 0., -1.), (1.5, 0., 0., 1.5), (0.8, 0.6, -0.6, 0.8)];
        let middles = [(30., 25.), (30.5, 25.25), (2., 25.), (58., 25.), (30., 2.), (30., 48.), (1., 1.), (59., 49.), (300., 25.), (30., -300.)];
        for (sx, ky, kx, sy) in sides {
            for (x, y) in middles {
                let turn = Transform::from_row(sx, ky, kx, sy, x, y).pre_translate(-15., -10.);
                assert!(is_fast(&picture, [60, 50], turn, Transform::identity()));
                for clips in [None, Some(&cover)] {
                    let [slow, fast] = both(&picture, [60, 50], turn, Transform::identity(), clips);
                    assert!(slow.is_some() && slow == fast, "{turn:?}");
                    let is_shown = fast.unwrap().iter().any(|byte| *byte > 0);
                    assert!(is_shown == (x.abs() < 100. && y.abs() < 100.) || clips.is_some());
                }
            }
        }
    }

    #[test]
    fn a_view_that_cannot_be_placed_leaves_an_empty_picture() {
        let picture = Random(4).picture(9, 9);
        let [slow, fast] = both(&picture, [20, 20], Transform::from_scale(1e30, 1e30), Transform::from_scale(1e30, 1e30), None);
        assert_eq!((slow.as_ref().map(Vec::len), &slow), (Some(1600), &fast));
    }

    #[test]
    fn a_picture_as_large_as_a_window_is_turned_to_the_same_bytes() {
        let mut random = Random(9);
        let picture = random.picture(1300, 900);
        for angle in [0.003_f32, 0.7, 3.] {
            let (sin, cos) = angle.sin_cos();
            let turn = Transform::from_row(cos, sin, -sin, cos, 800., 700.).pre_translate(-650., -450.);
            let [slow, fast] = both(&picture, [1600, 1400], turn, Transform::identity(), None);
            assert!(slow.is_some() && slow == fast, "{angle}");
        }
    }

    #[test]
    fn the_cover_of_random_quads_is_counted_like_a_path() {
        let mut random = Random(3);
        for round in 0..4000 {
            let size = [(); 2].map(|()| 8 + random.below(120));
            let (sin, cos) = random.between(-4., 4.).sin_cos();
            let [x, y] = size.map(|side| random.between(-0.2, 1.2) * side as f32);
            let [across, down] = [(); 2].map(|()| random.pick(&[0.1, 1., 4., 9., 30.]));
            let turn = Transform::from_row(cos, sin, -sin, cos, x, y).pre_scale(across, down);
            let path = PathBuilder::from_rect(Rect::from_xywh(-8., -8., 16., 16.).unwrap()).transform(turn).unwrap();
            let mut mask = Mask::new(size[0], size[1]).unwrap();
            mask.fill_path(&path, FillRule::Winding, true, Transform::identity());
            assert!(covers(&path, size).unwrap() == mask.data(), "round {round}: {size:?}, {turn:?}");
        }
    }
}
