use std::{array, iter, mem, ops::Range};
use tiny_skia::{IntRect, Mask, Path, PathBuilder, Pixmap, Transform};

const ARC_INSET: f32 = 0.3;
const LANES: usize = 8;
const LEAST_PIXELS: u32 = 256;
const MOST_SIDE: u32 = 8191;
const WHOLE_FLOATS: f32 = 12_582_912.;
const LEVEL: f32 = 1. / 255.;

type Lane = [f32; LANES];
type Colors = [Lane; 4];

struct Axis {
    cells: Vec<[usize; 2]>,
    weights: Vec<[f32; 2]>,
}

impl Axis {
    fn new(range: Range<u32>, scale: f32, start: f32, count: u32) -> Self {
        let last = (count as f32).next_down();
        let (cells, weights) = range.map(|at| {
            let at = (at as f32 + 0.5) * scale + start;
            let first = at - 0.5;
            let far = (at + 0.5) - (at + 0.5).floor();
            ([first, first + 1.].map(|cell| cell.max(0.).min(last) as usize), [1. - far, far])
        }).unzip();
        Self { cells, weights }
    }
}

struct Line {
    row: Option<usize>,
    opaque: bool,
    colors: Vec<[Colors; 2]>,
}

impl Line {
    fn read(&mut self, picture: &Pixmap, row: usize, cells: &[[usize; 2]]) {
        if self.row.replace(row) == Some(row) {
            return;
        }
        let width = picture.width() as usize;
        let pixels = &picture.data().as_chunks::<4>().0[row * width..][..width];
        let mut alpha = 255;
        self.colors.clear();
        self.colors.extend(cells.chunks(LANES).map(|cells| {
            let mut sides = [[0; LANES]; 2];
            for (lane, cells) in cells.iter().enumerate() {
                for (side, cell) in sides.iter_mut().zip(cells) {
                    let pixel = pixels[*cell];
                    alpha &= pixel[3];
                    side[lane] = u32::from_le_bytes(pixel);
                }
            }
            array::from_fn(|side| array::from_fn(|channel| color(&sides[side], channel)))
        }));
        self.opaque = alpha == 255;
    }
}

#[inline(always)]
fn color(pixels: &[u32; LANES], channel: usize) -> Lane {
    array::from_fn(|i| (pixels[i] >> (channel * 8) & 255) as f32 * LEVEL)
}

#[inline(always)]
fn weights(across: &[Lane; 2], [d0, d1]: [f32; 2]) -> [Lane; 4] {
    [
        array::from_fn(|i| across[0][i] * d0),
        array::from_fn(|i| across[1][i] * d0),
        array::from_fn(|i| across[0][i] * d1),
        array::from_fn(|i| across[1][i] * d1),
    ]
}

#[inline(always)]
fn blend_opaque(
    pixels: &mut [[u8; 4]; LANES],
    [above, below]: [&[Colors; 2]; 2],
    across: &[Lane; 2],
    down: [f32; 2],
) {
    let [w00, w10, w01, w11] = weights(across, down);
    if (0..LANES).fold(false, |leaves, i| leaves | (w00[i] + w10[i] + w01[i] + w11[i] != 1.)) {
        return blend(pixels, [above, below], across, down, 1., None);
    }
    let mut mixed = [0xff00_0000; LANES];
    for channel in 0..3 {
        for i in 0..LANES {
            let over = w00[i] * above[0][channel][i]
                + w10[i] * above[1][channel][i]
                + w01[i] * below[0][channel][i]
                + w11[i] * below[1][channel][i];
            let color = over.max(0.).min(1.);
            mixed[i] |= ((color * 255. + WHOLE_FLOATS).to_bits() & 255) << (channel * 8);
        }
    }
    *pixels = array::from_fn(|i| mixed[i].to_le_bytes());
}

#[inline(always)]
fn blend(
    pixels: &mut [[u8; 4]; LANES],
    [above, below]: [&[Colors; 2]; 2],
    across: &[Lane; 2],
    down: [f32; 2],
    opacity: f32,
    cover: Option<&Lane>,
) {
    let under = array::from_fn(|i| u32::from_le_bytes(pixels[i]));
    let (mut mixed, mut clear) = ([0; LANES], [0.; LANES]);
    let [w00, w10, w01, w11] = weights(across, down);
    for channel in [3, 0, 1, 2] {
        let mut over: Lane = array::from_fn(|i| {
            (w00[i] * above[0][channel][i]
                + w10[i] * above[1][channel][i]
                + w01[i] * below[0][channel][i]
                + w11[i] * below[1][channel][i])
                * opacity
        });
        if let Some(cover) = cover {
            over = array::from_fn(|i| over[i] * cover[i]);
        }
        if channel == 3 {
            clear = array::from_fn(|i| 1. - over[i]);
        }
        let under = color(&under, channel);
        for i in 0..LANES {
            let color = (under[i] * clear[i] + over[i]).max(0.).min(1.);
            mixed[i] |= ((color * 255. + WHOLE_FLOATS).to_bits() & 255) << (channel * 8);
        }
    }
    *pixels = array::from_fn(|i| mixed[i].to_le_bytes());
}

fn inner(map: &Pixmap, path: &Path, view: [f32; 2], radii: [f32; 4]) -> Option<IntRect> {
    let bounds = path.bounds();
    let radius = radii.into_iter().fold(0., f32::max);
    let [x, y] = view.map(|scale| if radius > 0. { (radius * scale.abs()).min(bounds.width().min(bounds.height()) / 2.) * ARC_INSET + 1. } else { 0. });
    let near = |at: f32| at.ceil().max(0.) as i32;
    let far = |at: f32, side: u32| at.floor().min(side as f32) as i32;
    IntRect::from_ltrb(near(bounds.left() + x), near(bounds.top() + y), far(bounds.right() - x, map.width()), far(bounds.bottom() - y, map.height()))
}

pub(super) fn stretch(map: &mut Pixmap, picture: &Pixmap, place: Transform, opacity: f32, mask: Option<&Mask>, path: &Path, radii: [f32; 4], view: Transform, cells: &[[i32; 4]]) -> Option<Path> {
    let from = place.invert().filter(|from| (place.kx, place.ky) == (0., 0.) && (from.sx, from.sy) != (1., 1.))?;
    let inner = inner(map, path, [view.sx, view.sy], radii)?;
    if map.width().max(map.height()) > MOST_SIDE || inner.width() * inner.height() < LEAST_PIXELS {
        return None;
    }
    let mut rim = PathBuilder::new();
    rim.push_rect(inner.to_rect());
    rim.push_path(path);
    let rim = rim.finish()?;
    if cells.is_empty() {
        fill(map, picture, from, opacity, mask, inner);
    }
    for cell in cells.iter().filter_map(|[left, top, right, bottom]| IntRect::from_ltrb(*left, *top, *right, *bottom)?.intersect(&inner)) {
        fill(map, picture, from, opacity, mask, cell);
    }
    Some(rim)
}

fn fill(map: &mut Pixmap, picture: &Pixmap, from: Transform, opacity: f32, mask: Option<&Mask>, area: IntRect) {
    let (columns, rows) = (area.left() as u32..area.right() as u32, area.top() as u32..area.bottom() as u32);
    let across = Axis::new(columns.clone(), from.sx, from.tx, picture.width());
    let down = Axis::new(rows.clone(), from.sy, from.ty, picture.height());
    let weights: Vec<[Lane; 2]> = across.weights.chunks(LANES).map(|weights| {
        array::from_fn(|side| array::from_fn(|i| weights.get(i).map_or(0., |weights| weights[side])))
    }).collect();
    let (width, columns) = (map.width() as usize, columns.start as usize..columns.end as usize);
    let targets = map.data_mut().as_chunks_mut::<4>().0.chunks_exact_mut(width);
    let mut lines = [(); 2].map(|()| Line { row: None, opaque: false, colors: Vec::new() });
    for ((y, target), (cells, down)) in targets.enumerate().skip(rows.start as usize).zip(iter::zip(&down.cells, &down.weights)) {
        let [above, below] = &mut lines;
        if below.row == Some(cells[0]) {
            mem::swap(above, below);
        }
        above.read(picture, cells[0], &across.cells);
        let same_row = cells[0] == cells[1];
        if !same_row {
            below.read(picture, cells[1], &across.cells);
        }
        let covers = mask.map(|mask| &mask.data()[y * width..][columns.clone()]).filter(|covers| covers.iter().any(|cover| *cover < 255));
        let opaque_row = opacity == 1. && covers.is_none() && above.opaque && (same_row || below.opaque);
        let (full, rest) = target[columns.clone()].as_chunks_mut::<LANES>();
        if opaque_row {
            for (i, chunk) in full.iter_mut().enumerate() {
                let below = if same_row { &above.colors[i] } else { &below.colors[i] };
                blend_opaque(chunk, [&above.colors[i], below], &weights[i], *down);
            }
        } else {
            for (i, chunk) in full.iter_mut().enumerate() {
                let below = if same_row { &above.colors[i] } else { &below.colors[i] };
                let cover: Option<Lane> = covers.map(|covers| {
                    let covers = &covers[i * LANES..];
                    array::from_fn(|i| f32::from(covers[i]) / 255.)
                });
                blend(chunk, [&above.colors[i], below], &weights[i], *down, opacity, cover.as_ref());
            }
        }
        if !rest.is_empty() {
            let i = full.len();
            let below = if same_row { &above.colors[i] } else { &below.colors[i] };
            let cover: Option<Lane> = covers.map(|covers| {
                let covers = &covers[i * LANES..];
                array::from_fn(|i| covers.get(i).map_or(0., |cover| f32::from(*cover) / 255.))
            });
            let mut whole = [[0; 4]; LANES];
            whole[..rest.len()].copy_from_slice(rest);
            if opaque_row {
                blend_opaque(&mut whole, [&above.colors[i], below], &weights[i], *down);
            } else {
                blend(&mut whole, [&above.colors[i], below], &weights[i], *down, opacity, cover.as_ref());
            }
            rest.copy_from_slice(&whole[..rest.len()]);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use super::super::stamp;
    use tiny_skia::{FillRule, FilterQuality, IntSize, Paint, Pattern, Rect, SpreadMode};

    struct Random(u32);

    impl Random {
        fn below(&mut self, count: u32) -> u32 {
            self.0 = self.0.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (self.0 >> 8) % count
        }

        fn between(&mut self, low: f32, high: f32) -> f32 {
            low + (high - low) * self.below(1 << 16) as f32 / 65_536.
        }

        fn pick<T: Copy>(&mut self, values: &[T]) -> T {
            values[self.below(values.len() as u32) as usize]
        }

        fn picture(&mut self, width: u32, height: u32) -> Pixmap {
            let opaque = self.below(2) == 0;
            let gray = self.below(4) == 0;
            let pixels = (0..width * height).flat_map(|_| {
                let alpha = if opaque { 255 } else { self.below(256) };
                let color = [(); 3].map(|()| if gray { 0 } else { self.below(alpha + 1) as u8 });
                [color[0], color[1], color[2], alpha as u8]
            }).collect();
            Pixmap::from_vec(pixels, IntSize::from_wh(width, height).unwrap()).unwrap()
        }
    }

    fn plain(map: &mut Pixmap, picture: &Pixmap, [l, t, r, b]: [f32; 4], area: [f32; 4], radii: [f32; 4], opacity: f32, view: Transform, mask: Option<&Mask>) {
        let mut path = PathBuilder::new();
        super::super::rounded(&mut path, area, radii);
        let place = Transform::from_row((r - l) / picture.width() as f32, 0., 0., (b - t) / picture.height() as f32, l, t);
        let shader = Pattern::new(picture.as_ref(), SpreadMode::Pad, FilterQuality::Bilinear, opacity, place);
        if let Some(path) = path.finish() {
            map.fill_path(&path, &Paint { shader, anti_alias: true, ..Paint::default() }, FillRule::Winding, view, mask);
        }
    }

    #[test]
    fn random_pictures_are_stretched_to_the_same_bytes() {
        let mut random = Random(11);
        for round in 0..3000 {
            let size = [(); 2].map(|()| 1 + random.below(90));
            let sides = [(); 2].map(|()| { let most = random.pick(&[1, 3, 20, 200]); 1 + random.below(most) });
            let picture = random.picture(sides[0], sides[1]);
            let scale = random.pick(&[1., 0.755, 2., 0.3, 1.25]);
            let (dx, dy) = (random.pick(&[3., -7.3, 0.25]), random.pick(&[-20., 1.7]));
            let view = random.pick(&[
                Transform::from_scale(scale, scale),
                Transform::from_row(scale, 0., 0., scale, dx, dy),
                Transform::from_row(scale, 0.2, -0.3, scale, 4., 5.),
                Transform::from_row(-scale, 0., 0., scale, 60., 0.),
                Transform::identity(),
            ]);
            let (x, y) = (random.between(-60., 60.), random.between(-60., 60.));
            let stretched = random.pick(&[4., 90., 300., 6000.]);
            let place = match random.below(6) {
                0 => [x.round(), y.round(), x.round() + sides[0] as f32, y.round() + sides[1] as f32],
                1 => [x, y, x + sides[0] as f32, y + sides[1] as f32],
                2 => [x.round(), y.round(), x.round() + 64., y.round() + 32.],
                _ => [x, y, x + random.between(0.5, stretched), y + random.between(0.5, stretched)],
            };
            let area = if random.below(2) == 0 { place } else {
                [place[0] + random.between(0., 9.), place[1] + random.between(0., 9.), place[2] - random.between(-5., 9.), place[3] - random.between(-5., 9.)]
            };
            let radii = if random.below(2) == 0 { [0.; 4] } else { [(); 4].map(|()| random.between(0., 40.)) };
            let opacity = if random.below(2) == 0 { 1. } else { random.between(0., 1.) };
            let mask = (random.below(2) == 0).then(|| {
                let mut mask = Mask::new(size[0], size[1]).unwrap();
                let (l, t) = (random.between(-9., 50.), random.between(-9., 50.));
                let clip = Rect::from_ltrb(l, t, l + random.between(1., 90.), t + random.between(1., 90.)).unwrap();
                mask.fill_path(&PathBuilder::from_rect(clip), FillRule::Winding, true, Transform::identity());
                mask
            });
            let mut expected = random.picture(size[0], size[1]);
            let mut made = expected.clone();
            plain(&mut expected, &picture, place, area, radii, opacity, view, mask.as_ref());
            stamp(&mut made, &picture, place, area, radii, opacity, view, mask.as_ref(), &[]);
            assert!(made == expected, "{round} {size:?} {sides:?} {place:?} {area:?} {radii:?} {opacity} {view:?} {}", mask.is_some());
        }
    }

    #[test]
    fn a_picture_is_stretched_only_where_it_is_asked_for() {
        let mut random = Random(5);
        for round in 0..400 {
            let picture = random.picture(17, 23);
            let place = [random.between(-20., 10.), random.between(-20., 10.), random.between(80., 300.), random.between(80., 300.)];
            let radii = if round % 2 == 0 { [0.; 4] } else { [random.between(0., 30.); 4] };
            let opacity = if round % 3 == 0 { 1. } else { random.between(0., 1.) };
            let mask = (round % 5 == 0).then(|| {
                let mut mask = Mask::new(90, 70).unwrap();
                mask.fill_path(&PathBuilder::from_rect(Rect::from_ltrb(7.5, 9.25, 60., 66.).unwrap()), FillRule::Winding, true, Transform::identity());
                mask
            });
            let under = random.picture(90, 70);
            let draw = |cells: &[[i32; 4]]| {
                let mut map = under.clone();
                stamp(&mut map, &picture, place, place, radii, opacity, Transform::identity(), mask.as_ref(), cells);
                map
            };
            let [left, top] = [random.below(40) as i32, random.below(30) as i32];
            let cells = [[left, top, left + 1 + random.below(20) as i32, top + 1 + random.below(15) as i32], [70, 50, 95, 80]];
            let (whole, made) = (draw(&[]), draw(&cells));
            let holds = |x: i32, y: i32| cells.iter().any(|[l, t, r, b]| (*l..*r).contains(&x) && (*t..*b).contains(&y));
            let pixels = |map: &Pixmap, x: i32, y: i32| map.pixels()[(y * 90 + x) as usize];
            for (x, y) in (0..70).flat_map(|y| (0..90).map(move |x| (x, y))) {
                assert!(!holds(x, y) || pixels(&whole, x, y) == pixels(&made, x, y), "{round} {x} {y}");
            }
            assert_eq!(pixels(&under, 45, 48), pixels(&made, 45, 48));
        }
    }

    #[test]
    fn opaque_rows_keep_the_trace_of_the_target_that_rounded_weights_leave() {
        for (across, down, colors, under, expected) in [
            ([0.80656433, 0.19343567], [0.8027649, 0.1972351], [131, 169, 209, 136], 241, 150),
            ([0.9915085, 0.008491516], [0.67736816, 0.32263184], [13, 35, 66, 166], 151, 31),
        ] {
            let sides = |colors: &[u32]| -> [Colors; 2] {
                array::from_fn(|side| array::from_fn(|channel| [if channel == 3 { 1. } else { colors[side] as f32 * LEVEL }; LANES]))
            };
            let (above, below) = (sides(&colors[..2]), sides(&colors[2..]));
            let mut pixels = [[under, under, under, 255]; LANES];
            blend_opaque(&mut pixels, [&above, &below], &across.map(|weight| [weight; LANES]), down);
            assert_eq!(pixels, [[expected, expected, expected, 255]; LANES]);
        }
    }

    #[test]
    fn only_upright_pictures_with_enough_whole_pixels_are_stretched_here() {
        let picture = Random(3).picture(14, 18);
        let mut map = Pixmap::new(200, 100).unwrap();
        let mut rim = |place: Transform, radii: [f32; 4], [w, h]: [f32; 2]| {
            let path = PathBuilder::from_rect(Rect::from_xywh(-10.5, 20.5, w, h).unwrap());
            stretch(&mut map, &picture, place, 1., None, &path, radii, Transform::identity(), &[]).map(|rim| rim.bounds())
        };
        let upright = Transform::from_row(20., 0., 0., 9., -10.5, 20.5);
        assert_eq!(rim(upright, [0.; 4], [150., 60.]), Rect::from_ltrb(-10.5, 20.5, 139.5, 80.5));
        assert_eq!(rim(upright, [0.; 4], [15., 15.]), None);
        assert_eq!(rim(Transform::from_row(1., 0., 0., 1., 5., 5.), [0.; 4], [150., 60.]), None);
        assert_eq!(rim(Transform::from_row(20., 0.1, 0., 9., 5., 5.), [0.; 4], [150., 60.]), None);
        let mut wide = Pixmap::new(MOST_SIDE + 1, 1).unwrap();
        let path = PathBuilder::from_rect(Rect::from_xywh(0., 0., 9000., 1.).unwrap());
        assert!(stretch(&mut wide, &picture, upright, 1., None, &path, [0.; 4], Transform::identity(), &[]).is_none());
    }
}
