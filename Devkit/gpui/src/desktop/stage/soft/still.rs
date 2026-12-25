use super::{BLURRED, CELLS_PER_SIGMA, Canvas, Capture, Drawn, Effect, Glyphs, Group, Layers, MOVING_CELLS_PER_SIGMA, Sources, edges, paint_layer, stepped};
use crate::desktop::{
    blur,
    stage::{rect, stage},
    window::loom_host_redraw,
};
use gpui::{Bounds, Pixels, point, px};
use safer_ffi::prelude::*;
use std::{array::from_fn, f32::consts::SQRT_2, ops::Range};
use tiny_skia::Pixmap;

const CLIP_GRID: f32 = 64.;
const EDGE_CELLS: i32 = 2;
const LEAST_KEPT: i64 = 2;
const SIZE: usize = 2;
const MOST_SPARE: f32 = 2.2;

pub(super) struct Mark {
    end: usize,
    area: Bounds<Pixels>,
}

impl Mark {
    pub(super) fn all(group: &Group, ends: &[usize]) -> Vec<Self> {
        let start = group.bounds.origin;
        ends.iter().zip(&group.areas).map(|(end, area)| Self { end: end - BLURRED, area: *area - start }).collect()
    }
}

fn part(marks: &[Mark], index: usize) -> Range<usize> {
    index.checked_sub(1).map_or(SIZE, |before| marks[before].end)..marks[index].end
}

fn changed(old: (&[u32], &[Mark]), new: (&[u32], &[Mark])) -> Vec<Bounds<Pixels>> {
    let ((old, marks), (new, next)) = (old, new);
    let least = marks.len().min(next.len());
    let is_same = |i: usize, j: usize| old[part(marks, i)] == new[part(next, j)];
    let first = (0..least).take_while(|i| is_same(*i, *i)).count();
    let last = (1..=least - first).take_while(|i| is_same(marks.len() - i, next.len() - i)).count();
    let end = marks.len() - last;
    let mut places: super::FastMap<&[u32], Vec<usize>> = super::FastMap::default();
    for i in (first..end).rev() {
        places.entry(&old[part(marks, i)]).or_default().push(i);
    }
    let (mut areas, mut at) = (Vec::new(), first);
    for (j, mark) in next.iter().enumerate().take(next.len() - last).skip(first) {
        let known = places.get_mut(&new[part(next, j)]).and_then(|places| {
            while places.last().is_some_and(|i| *i < at) {
                places.pop();
            }
            places.pop()
        });
        if let Some(i) = known {
            areas.extend(marks[at..i].iter().map(|mark| mark.area));
            at = i + 1;
        } else {
            areas.push(mark.area);
        }
    }
    areas.extend(marks[at..end].iter().map(|mark| mark.area));
    areas
}

fn cells(areas: &[Bounds<Pixels>], resolution: f32, [width, height]: [i32; 2]) -> Option<Vec<[i32; 4]>> {
    let mut cells: Vec<[i32; 4]> = Vec::new();
    for area in areas {
        let [left, top, right, bottom] = edges(area).map(|v| v * resolution);
        let mut cell = [
            (left.floor() as i32 - EDGE_CELLS).max(0),
            (top.floor() as i32 - EDGE_CELLS).max(0),
            (right.ceil() as i32 + EDGE_CELLS).min(width),
            (bottom.ceil() as i32 + EDGE_CELLS).min(height),
        ];
        if cell[0] >= cell[2] || cell[1] >= cell[3] {
            continue;
        }
        while let Some(index) = cells.iter().position(|other| other[0] < cell[2] && cell[0] < other[2] && other[1] < cell[3] && cell[1] < other[3]) {
            let other = cells.swap_remove(index);
            cell = [cell[0].min(other[0]), cell[1].min(other[1]), cell[2].max(other[2]), cell[3].max(other[3])];
        }
        cells.push(cell);
    }
    let count: i64 = cells.iter().map(|[l, t, r, b]| i64::from(r - l) * i64::from(b - t)).sum();
    (count * LEAST_KEPT <= i64::from(width) * i64::from(height)).then_some(cells)
}

pub(super) struct Patch {
    pub(super) known: Vec<u32>,
    pub(super) cells: Vec<[i32; 4]>,
}

pub(super) struct Draft {
    pub(super) resolution: f32,
    pub(super) cells: f32,
    pub(super) patch: Option<Patch>,
}

impl Layers {
    pub(super) fn draft(&self, key: &[u32], marks: &[Mark], sigma: f32, [exact, most]: [f32; 2], is_still: bool) -> Option<Draft> {
        if !is_still && self.held.contains_key(key) {
            return None;
        }
        let content = &key[BLURRED..];
        let least = stepped(MOVING_CELLS_PER_SIGMA / sigma).min(most);
        let coarse = |known: Option<f32>| {
            let resolution = match known {
                Some(known) if known < least => if least * 2. > most / SQRT_2 { most } else { least * 2. },
                Some(mut known) => {
                    while known > least * MOST_SPARE {
                        known /= 2.;
                    }
                    known
                }
                None => least,
            };
            Draft { resolution, cells: MOVING_CELLS_PER_SIGMA, patch: None }
        };
        if let Some(known) = self.canvases.get(content) {
            return (is_still || (known.sigma == sigma) == known.used).then(|| coarse(Some(known.resolution)));
        }
        let olds = self.canvases.iter().filter(|(known, canvas)| !canvas.used && !canvas.marks.is_empty() && known[..SIZE] == content[..SIZE]);
        let patches = olds.filter_map(|(known, canvas)| {
            let is_exact = canvas.sigma == sigma && canvas.resolution == exact;
            let areas = changed((known, &canvas.marks), (content, marks));
            let cells = cells(&areas, canvas.resolution, [canvas.map.width(), canvas.map.height()].map(|side| side as i32))?;
            Some((canvas.resolution, is_exact, Patch { known: known.clone(), cells }))
        });
        let found = patches.min_by_key(|(.., patch)| patch.cells.iter().map(|[l, t, r, b]| i64::from(r - l) * i64::from(b - t)).sum::<i64>());
        match found {
            Some((_, true, patch)) => Some(Draft { resolution: exact, cells: CELLS_PER_SIGMA, patch: Some(patch) }),
            Some((resolution, _, patch)) => {
                let draft = coarse(Some(resolution));
                Some(Draft { patch: (draft.resolution <= resolution).then_some(patch), ..draft })
            }
            None => is_still.then(|| coarse(None)),
        }
    }
}

impl Canvas {
    pub(super) fn shrunk(mut self, resolution: f32) -> Option<Self> {
        while self.resolution > resolution {
            let row = self.map.width() as usize * 4;
            let mut half = Pixmap::new(self.map.width().div_ceil(2), self.map.height().div_ceil(2))?;
            let lines = half.data_mut().chunks_exact_mut(row.div_ceil(8) * 4);
            for (line, rows) in lines.zip(self.map.data().chunks(2 * row)) {
                let (above, below) = rows.split_at(row);
                let below = if below.is_empty() { above } else { below };
                for ((pixel, above), below) in line.as_chunks_mut::<4>().0.iter_mut().zip(above.chunks(8)).zip(below.chunks(8)) {
                    let last = above.len() - 4;
                    *pixel = from_fn(|i| ((u16::from(above[i]) + u16::from(above[last + i]) + u16::from(below[i]) + u16::from(below[last + i]) + 2) / 4) as u8);
                }
            }
            self = Self { map: half, resolution: self.resolution / 2., is_patched: true, ..self };
        }
        Some(self)
    }
}

impl Group {
    pub(super) fn patch(&mut self, canvas: &mut Canvas, cells: &[[i32; 4]], drawn: &[Drawn], sources: &mut Sources, glyphs: &mut Glyphs) -> Option<()> {
        let row = canvas.map.width() as usize * 4;
        for [left, top, right, bottom] in cells.iter().copied() {
            let size = [right - left, bottom - top].map(|side| side as u32);
            self.start = Some([left, top]);
            let part = self.draw_sized(size, canvas.resolution, drawn, sources, glyphs, false);
            self.start = None;
            let part = part?;
            let lines = canvas.map.data_mut().chunks_exact_mut(row).skip(top as usize);
            for (line, fresh) in lines.zip(part.data().chunks_exact(size[0] as usize * 4)) {
                line[left as usize * 4..right as usize * 4].copy_from_slice(fresh);
            }
        }
        Some(())
    }
}

#[derive(Clone, Copy)]
pub(super) struct Still {
    scale: f32,
    x: f32,
    y: f32,
    pub(super) opacity: f32,
}

impl Still {
    fn new(scale: f32, x: f32, y: f32, opacity: f32) -> Option<Self> {
        let is_valid = scale > 0. && opacity > 0. && opacity <= 1. && [scale, 1. / scale, x, y].into_iter().all(f32::is_finite);
        is_valid.then_some(Self { scale, x, y, opacity })
    }

    pub(super) fn place(&self, bounds: &Bounds<Pixels>) -> Bounds<Pixels> {
        let [left, top, right, bottom] = edges(bounds);
        rect(left * self.scale + self.x, top * self.scale + self.y, (right - left) * self.scale, (bottom - top) * self.scale)
    }

    pub(super) fn seen(&self, clip: &Bounds<Pixels>) -> Bounds<Pixels> {
        let [left, top, right, bottom] = edges(clip);
        rect((left - self.x) / self.scale, (top - self.y) / self.scale, (right - left) / self.scale, (bottom - top) / self.scale)
    }
}

#[ffi_export]
pub fn loom_still_begin(sigma: f32, w: f32, h: f32, scale: f32, x: f32, y: f32) -> bool {
    stage(|s| {
        let (Some(still), Some(clip), false) = (Still::new(scale, x, y, 1.), s.clips.last(), s.is_single) else { return false };
        if !(sigma.is_finite() && blur::Shape::new([w, h], [0., 0., w, h], sigma).is_some()) {
            return false;
        }
        let [left, top, right, bottom] = edges(&still.seen(clip)).map(|v| v / CLIP_GRID);
        let area = Bounds::from_corners(point(px(left.floor()), px(top.floor())), point(px(right.ceil()), px(bottom.ceil())));
        let outer = std::mem::replace(&mut s.clips, vec![area.map(|v| v * CLIP_GRID)]);
        s.layers.open.push(Capture { start: s.frame.items.len(), outer: Some(outer) });
        true
    })
}

#[ffi_export]
pub fn loom_still_end(sigma: f32, scale: f32, x: f32, y: f32, opacity: f32) -> bool {
    let (painted, moves) = stage(|s| {
        if !matches!(s.layers.open.last(), Some(Capture { outer: Some(_), .. })) {
            return (false, false);
        }
        let Some(Capture { start, outer: Some(outer) }) = s.layers.open.pop() else { return (false, false) };
        s.clips = outer;
        if start >= s.frame.items.len() {
            return (true, false);
        }
        let still = Still::new(scale, x, y, opacity).filter(|_| sigma > 0. && sigma.is_finite());
        let painted = still.is_some_and(|still| paint_layer(s, start, Effect::Blur(sigma, Some(still))));
        if !painted {
            s.frame.items.truncate(start);
            s.layers.forget(start);
        }
        (painted, std::mem::take(&mut s.layers.is_moving))
    });
    if moves {
        loom_host_redraw();
    }
    painted
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::desktop::{
        glass::set_window_effects,
        media::tests::exclusive,
        stage::{
            STAGE, Shape, begin, expect_single_frame, layer::{loom_fade_begin, loom_mix_end}, loom_blend, loom_clip_pop, loom_clip_push, loom_gradient, loom_gradient_stop, loom_path_begin, loom_path_close, loom_path_fill, loom_path_line, loom_path_move, loom_quad,
            loom_shadow, reset, soft::{SHADOW_AREA, loom_blur_begin, loom_blur_end, loom_turn_begin, loom_turn_depth, loom_turn_end, shadow},
        },
    };
    use gpui::{Hsla, RenderImage, rgba};
    use std::sync::Arc;

    const RED: u32 = 0xff0000ff;
    const BLUE: u32 = 0x0000ffff;

    fn start() {
        begin(rect(0., 0., 400., 400.), 1.);
        set_window_effects(true);
    }

    fn shown() -> (Bounds<Pixels>, f32, Arc<RenderImage>) {
        STAGE.with_borrow(|s| {
            let [Shape::Image(draw)] = s.frame.items.iter().map(|item| &item.shape).collect::<Vec<_>>()[..] else { panic!() };
            (draw.bounds, draw.opacity, draw.data())
        })
    }

    fn sweep() {
        stage(|s| s.layers.sweep(drop));
    }

    fn canvas() -> (Vec<u8>, usize, bool) {
        STAGE.with_borrow(|s| {
            let [canvas] = s.layers.canvases.values().collect::<Vec<_>>()[..] else { panic!() };
            (canvas.map.data().to_vec(), canvas.map.data().as_ptr() as usize, canvas.is_patched)
        })
    }

    fn page(accent: u32, places: &[f32]) {
        loom_gradient(30.);
        loom_gradient_stop(0., 0xdbddbbff);
        loom_gradient_stop(1., 0x6ba587ff);
        loom_quad(0., 0., 300., 300., 0., 0., 0., 0., 0, 0., 0);
        for (row, x) in places.iter().enumerate() {
            let y = 12.3 + row as f32 * 56.;
            loom_shadow(*x, y, 120., 40., 12., 12., 12., 4., 0., 1., 3., 0., false, 0x00000060);
            loom_quad(*x, y, 120., 40., 12., 12., 12., 4., if row == 2 { accent } else { 0xffffffff }, 1., BLUE);
            loom_clip_push(*x, y, 60., 30.);
            loom_path_begin();
            loom_path_move(x + 10., y + 5.);
            loom_path_line(x + 90., y + 20.);
            loom_path_line(x + 20., y + 50.);
            loom_path_close();
            loom_path_fill(RED, false);
            loom_clip_pop();
        }
    }

    fn still(sigma: f32, [scale, x, y]: [f32; 3], opacity: f32, content: impl Fn()) -> bool {
        start();
        assert!(loom_still_begin(sigma, 300., 300., scale, x, y));
        content();
        loom_still_end(sigma, scale, x, y, opacity)
    }

    fn blurred(sigma: f32, content: impl Fn()) -> Arc<RenderImage> {
        start();
        loom_blur_begin();
        content();
        assert!(loom_blur_end(sigma));
        shown().2
    }

    const PLACES: [f32; 5] = [10., 150.5, 20., 30., 160.];

    #[test]
    fn a_blurred_view_that_moves_draws_its_content_once() {
        let _guard = exclusive();
        reset();
        let mut drawn = None;
        for (sigma, scale, x, opacity) in [(4.4, 1., 0., 1.), (4.6, 0.99, 1.5, 0.9), (5.1, 0.98, 3., 0.8), (5.1, 0.97, 4.5, 0.7)] {
            assert!(still(sigma, [scale, x, 2. * x], opacity, || page(RED, &PLACES)));
            let (bounds, alpha, _) = shown();
            let reach = blur::REACH * sigma;
            let expected = [(-reach) * scale + x, (-reach) * scale + 2. * x, (300. + reach) * scale + x, (300. + reach) * scale + 2. * x];
            assert!(edges(&bounds).iter().zip(expected).all(|(a, b)| (a - b).abs() < 0.01), "{bounds:?}");
            assert_eq!(alpha, opacity);
            sweep();
            assert_eq!(*drawn.get_or_insert(canvas().1), canvas().1);
        }
        reset();
    }

    #[test]
    fn a_changed_part_is_drawn_into_the_kept_content() {
        let _guard = exclusive();
        for (accent, places) in [(BLUE, PLACES), (RED, [10., 150.5, 20., 42.25, 160.]), (BLUE, [10., 150.5, 90., 30., 160.])] {
            reset();
            assert!(still(4.4, [1., 0., 0.], 1., || page(RED, &PLACES)));
            sweep();
            let first = canvas();
            assert!(still(4.5, [0.99, 1., 1.], 1., || page(accent, &places)));
            let patched = canvas();
            assert_eq!((first.1, first.2, patched.2), (patched.1, false, true));
            assert_ne!(first.0, patched.0);
            reset();
            assert!(still(4.5, [0.99, 1., 1.], 1., || page(accent, &places)));
            let whole = canvas();
            assert!(!whole.2);
            assert!(whole.0.iter().zip(&patched.0).all(|(a, b)| a.abs_diff(*b) <= 1));
        }
        reset();
    }

    #[test]
    fn a_changed_part_below_a_blend_is_mixed_again() {
        let _guard = exclusive();
        let mixed = |mode: u32, below: u32| {
            loom_quad(0., 0., 300., 300., 0., 0., 0., 0., 0xc0d8a0ff, 0., 0);
            loom_quad(150.5, 140.25, 60., 40., 0., 0., 0., 0., below, 0., 0);
            loom_blend(mode, false);
            loom_quad(120., 120., 70., 50., 12., 12., 12., 4., 0x4080c0c0, 0., 0);
            loom_gradient(30.);
            loom_gradient_stop(0., 0xff8040ff);
            loom_gradient_stop(1., 0x4020ff80);
            loom_blend(mode, false);
            loom_quad(170., 150., 90., 60., 20., 0., 8., 0., 0, 0., 0);
            assert!(loom_fade_begin());
            loom_quad(140., 160., 50., 50., 6., 6., 6., 6., 0xe0a040ff, 0., 0);
            assert!(loom_mix_end(mode, false, 0.75));
        };
        for mode in [1, 9, 14, 17] {
            reset();
            assert!(still(4.4, [1., 0., 0.], 1., || mixed(mode, RED)));
            sweep();
            let first = canvas();
            assert!(still(4.5, [0.99, 1., 1.], 1., || mixed(mode, BLUE)));
            let patched = canvas();
            assert_eq!((first.1, patched.2), (patched.1, true));
            assert_ne!(first.0, patched.0);
            reset();
            assert!(still(4.5, [0.99, 1., 1.], 1., || mixed(mode, BLUE)));
            let whole = canvas();
            assert!(!whole.2 && whole.0.iter().zip(&patched.0).all(|(a, b)| a.abs_diff(*b) <= 1), "{mode}");
        }
        reset();
    }

    #[test]
    fn a_changed_view_with_depth_is_drawn_into_the_kept_content() {
        let _guard = exclusive();
        let draw = |color: u32| {
            page(RED, &PLACES);
            assert!(loom_turn_begin());
            loom_quad(0., 0., 60., 40., 0., 0., 0., 0., color, 0., 0);
            loom_turn_depth(0.002, 0.001, 1.);
            assert!(loom_turn_end(1., 0.1, 0., 1., 210., 230., 1.));
        };
        let blur = |color: u32| assert!(still(4.4, [1., 0., 0.], 1., || draw(color)));
        reset();
        blur(RED);
        sweep();
        blur(BLUE);
        let patched = canvas();
        reset();
        blur(BLUE);
        let whole = canvas();
        assert_eq!((patched.2, whole.2), (true, false));
        assert!(whole.0.iter().zip(&patched.0).all(|(a, b)| a.abs_diff(*b) <= 1));
        reset();
    }

    #[test]
    fn parts_that_come_go_and_change_places_are_all_drawn_again() {
        let _guard = exclusive();
        let tiles = |order: &[usize]| {
            loom_quad(0., 0., 300., 300., 0., 0., 0., 0., 0xffffffff, 0., 0);
            for i in order {
                let color = [RED, BLUE, 0x00ff00ff, 0xffff00ff, 0xff00ffff][*i];
                loom_quad(10. + 20. * *i as f32, 10. + 10. * *i as f32, 40., 40., 0., 0., 0., 0., color, 0., 0);
            }
        };
        for order in [&[0, 1, 2, 3][..], &[0, 2, 3, 4], &[3, 2, 1, 0, 4], &[1, 0, 1, 4], &[4], &[]] {
            reset();
            assert!(still(4.4, [1., 0., 0.], 1., || tiles(&[0, 1, 2, 3, 4])));
            sweep();
            assert!(still(4.4, [1., 0., 0.], 1., || tiles(order)));
            let patched = canvas();
            reset();
            assert!(still(4.4, [1., 0., 0.], 1., || tiles(order)));
            assert!(patched.2);
            assert_eq!(patched.0, canvas().0, "{order:?}");
        }
        reset();
    }

    #[test]
    fn content_that_stops_changing_is_drawn_exactly() {
        let _guard = exclusive();
        let pixels = |image: &RenderImage| image.as_bytes(0).unwrap().to_vec();
        reset();
        let exact = blurred(4., || page(BLUE, &PLACES));
        reset();
        blurred(4., || page(RED, &PLACES));
        sweep();
        let changed = blurred(4., || page(BLUE, &PLACES));
        assert!(canvas().2);
        sweep();
        let last = blurred(4., || page(BLUE, &PLACES));
        assert!(!canvas().2 && !Arc::ptr_eq(&changed, &last));
        assert_eq!(pixels(&last), pixels(&exact));
        sweep();
        assert!(Arc::ptr_eq(&last, &blurred(4., || page(BLUE, &PLACES))));
        sweep();
        let next = blurred(4., || page(RED, &PLACES));
        assert!(!canvas().2 && !Arc::ptr_eq(&next, &last));
        reset();
    }

    #[test]
    fn a_moving_view_is_cut_where_its_clip_cuts_it() {
        let _guard = exclusive();
        reset();
        start();
        loom_clip_push(40., 30., 100., 90.);
        assert!(loom_still_begin(4., 300., 300., 1., 0., 0.));
        page(RED, &PLACES);
        assert!(loom_still_end(4., 1., 0., 0., 1.));
        let moving = shown();
        loom_clip_pop();
        reset();
        start();
        loom_clip_push(40., 30., 100., 90.);
        loom_blur_begin();
        page(RED, &PLACES);
        assert!(loom_blur_end(4.));
        let resting = shown();
        loom_clip_pop();
        assert_eq!(moving.0, resting.0);
        let color = |image: &RenderImage, x: f32, y: f32| {
            let [width, height] = [image.size(0).width.0, image.size(0).height.0].map(|side| side as f32);
            image.as_bytes(0).unwrap().as_chunks::<4>().0[(y * height) as usize * width as usize + (x * width) as usize]
        };
        for (x, y) in [(0.05, 0.5), (0.12, 0.5), (0.5, 0.1), (0.5, 0.5), (0.9, 0.9)] {
            let (a, b) = (color(&moving.2, x, y), color(&resting.2, x, y));
            assert!(a.iter().zip(b).all(|(a, b)| a.abs_diff(b) <= 24), "{x} {y} {a:?} {b:?}");
        }
        reset();
    }

    #[test]
    fn what_cannot_be_blurred_in_motion_is_given_back() {
        let _guard = exclusive();
        reset();
        let count = || STAGE.with_borrow(|s| (s.frame.items.len(), s.clips.len(), s.layers.is_open()));
        assert!(!still(4., [1., 0., 0.], 1., || loom_shadow(10., 10., 40., 40., 0., 0., 0., 0., 0., 2., 4., 0., true, 0x000000ff)));
        assert_eq!(count(), (0, 1, false));
        assert!(still(4., [1., 0., 0.], 1., || {}));
        assert!(!still(4., [1., 0., 0.], 2., || page(RED, &PLACES)));
        assert_eq!(count(), (0, 1, false));
        assert!(!loom_still_end(4., 1., 0., 0., 1.));
        for (sigma, scale, x) in [(0.1, 1., 0.), (f32::NAN, 1., 0.), (4., 0., 0.), (4., f32::INFINITY, 0.), (4., 1., f32::NAN)] {
            assert!(!loom_still_begin(sigma, 300., 300., scale, x, 0.));
        }
        expect_single_frame();
        assert!(!loom_still_begin(4., 300., 300., 1., 0., 0.));
        assert_eq!(count(), (0, 1, false));
        reset();
    }

    #[test]
    fn a_black_shadow_has_the_alpha_of_a_colored_one() {
        for (size, sigma, resolution) in [([120., 40.], 3., 1.), ([33.3, 71.9], 7.5, 2.), ([300., 12.], 0.8, 0.5)] {
            let [black, red] = [0x00000060, 0xff000060].map(|color| shadow(size, [12., 6., 6., 4.], sigma, rgba(color).into(), resolution).unwrap());
            assert_eq!((black.width(), black.height()), (red.width(), red.height()));
            assert!(black.data().as_chunks::<4>().0.iter().zip(red.data().as_chunks::<4>().0).all(|(a, b)| a[..3] == [0; 3] && a[3] == b[3]));
        }
    }

    #[test]
    fn a_shadow_is_kept_as_long_as_it_is_drawn() {
        let mut sources = Sources::default();
        let mut drawn = |sources: &mut Sources, size: [f32; 2], sigma: f32| {
            let mut place = 0;
            assert!(sources.shadow(size, [4.; 4], sigma, Hsla::from(rgba(0x00000060)), 1., |map| place = map.data().as_ptr() as usize));
            place
        };
        let first = drawn(&mut sources, [80., 40.], 3.);
        assert_eq!(drawn(&mut sources, [80., 40.], 3.), first);
        drawn(&mut sources, [80., 40.], 4.);
        assert_eq!(sources.shadows.len(), 2);
        sources.sweep();
        assert_eq!(drawn(&mut sources, [80., 40.], 3.), first);
        sources.sweep();
        assert_eq!((sources.shadows.len(), sources.shadow_pixels), (1, sources.shadows.values().map(|haze| haze.map.pixels().len()).sum()));
        for step in 0..40 {
            drawn(&mut sources, [900., 300. + step as f32], 2.);
        }
        assert!(sources.shadow_pixels <= SHADOW_AREA && sources.shadows.len() < 40);
        sources.sweep();
        sources.sweep();
        assert_eq!((sources.shadows.len(), sources.shadow_pixels), (0, 0));
    }

    #[test]
    fn a_finer_canvas_is_halved_cell_by_cell() {
        let mut map = Pixmap::new(5, 3).unwrap();
        for (index, pixel) in map.data_mut().as_chunks_mut::<4>().0.iter_mut().enumerate() {
            *pixel = [index as u8 * 4; 4];
        }
        let canvas = Canvas { map, resolution: 1., sigma: 4., used: true, marks: Vec::new(), is_patched: false };
        let half = canvas.shrunk(0.5).unwrap();
        assert_eq!((half.map.width(), half.map.height(), half.resolution, half.is_patched), (3, 2, 0.5, true));
        assert_eq!(half.map.data().as_chunks::<4>().0.iter().map(|pixel| pixel[0]).collect::<Vec<_>>(), [12, 20, 26, 42, 50, 56]);
        let same = half.shrunk(0.5).unwrap();
        assert_eq!((same.map.width(), same.resolution), (3, 0.5));
    }
}
