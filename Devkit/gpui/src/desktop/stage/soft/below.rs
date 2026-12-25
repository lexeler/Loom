use super::{Group, Held, STILL_AREA, bitmap, edges, flat::{is_drawable, picture}};
use crate::desktop::{
    blend::{Blend, area, soft::{Mixed, Stencils}},
    media,
    stage::{Item, Shape, Stage, hidden, layer::is_on_grid},
};
use gpui::{Bounds, CornerCurve, Corners, Pixels, RenderImage, px};
use std::sync::Arc;

const MOST_TEXELS: f32 = STILL_AREA / 4.;
const READ: u32 = u32::MAX - 4;

pub(in crate::desktop) type Texels = Vec<[f32; 4]>;

pub(in crate::desktop) struct Place {
    pub size: [usize; 2],
    pub start: [f32; 2],
    pub texel: [f32; 2],
}

pub(in crate::desktop) trait Look {
    fn bounds(&self) -> Bounds<Pixels>;
    fn radii(&self) -> Corners<Pixels>;

    fn opacity(&self) -> f32 {
        1.
    }

    fn step(&self, _: f32) -> Option<f32> {
        None
    }

    fn sign(&self, key: &mut Vec<u32>);
    fn change(&self, below: Texels, place: &Place) -> Texels;

    fn stamp(&self, _: &[[u8; 4]], _: &Place, _: &mut Stencils) -> Option<Vec<u8>> {
        None
    }
}

fn padded(texels: &[[f32; 4]], [width, height]: [usize; 2], pad: usize) -> Vec<u8> {
    let near = |at: usize, count: usize| at.saturating_sub(pad).min(count - 1);
    (0..height + 2 * pad)
        .flat_map(|y| {
            let row = &texels[near(y, height) * width..][..width];
            (0..width + 2 * pad).map(move |x| row[near(x, width)].map(|v| (v.clamp(0., 1.) * 255. + 0.5) as u8))
        })
        .collect::<Vec<_>>()
        .into_flattened()
}

fn texels(pixels: &[[u8; 4]]) -> Texels {
    pixels.iter().map(|pixel| pixel.map(|v| f32::from(v) / 255.)).collect()
}

fn read(s: &mut Stage, area: Bounds<Pixels>, step: f32, look: &impl Look) -> Option<Arc<RenderImage>> {
    let first = s.layering.fades.last().copied().unwrap_or(0);
    let items = s.frame.items.get(first..s.frame.items.len() - usize::from(casts_shadow(s, look)))?;
    let mut group = Group::collect(&area, items, first, &s.frame.stops, &s.layers.drawn, true)?;
    s.layers.is_moving |= group.lacks_steps && !s.layers.read_areas[1].iter().any(|read| area.intersect(read) == area);
    (group.bounds, group.fit_pixels, group.is_sharp) = (area, true, step == 1.);
    if group.is_partial && look.step(s.scale).is_none() {
        return None;
    }
    let resolution = s.scale / step;
    let size = [area.size.width, area.size.height].map(|side| (f32::from(side) * resolution - 0.01).ceil().max(1.) as u32);
    let mut key = std::mem::take(&mut s.layers.scratch_key);
    let from = look.bounds().origin;
    let start = [f32::from(area.left() - from.x), f32::from(area.top() - from.y)];
    group.write_key(&mut key, resolution, 0., &s.layers.drawn);
    key.push(READ);
    key.extend(start.map(f32::to_bits));
    look.sign(&mut key);
    let image = if let Some(held) = s.layers.held.get_mut(key.as_slice()) {
        held.painted = true;
        Some(Arc::clone(&held.image))
    } else {
        let map = group.draw_sized(size, resolution, &s.layers.drawn, &mut s.layers.sources, &mut s.layers.glyphs, step == 1.);
        let image = map.and_then(|map| {
            let (cells, pad) = (size.map(|side| side as usize), usize::from(step > 1.));
            let [width, height] = size.map(|side| side + 2 * pad as u32);
            let texel = [f32::from(area.size.width) / size[0] as f32, f32::from(area.size.height) / size[1] as f32];
            let (below, place) = (map.data().as_chunks::<4>().0, Place { size: cells, start, texel });
            let stamped = look.stamp(below, &place, &mut s.layers.stencils);
            bitmap(width, height, stamped.unwrap_or_else(|| padded(&look.change(texels(below), &place), cells, pad)))
        });
        if let Some(image) = &image {
            s.layers.held.insert(key.clone(), Held { image: Arc::clone(image), painted: true });
        }
        image
    };
    s.layers.put_scratch_key(key);
    image
}

fn casts_shadow(s: &Stage, look: &impl Look) -> bool {
    s.frame.items.last().is_some_and(|item| matches!(&item.shape, Shape::Shadow(bounds, ..) if *bounds == look.bounds()))
}

fn cut_shadow(s: &mut Stage, look: &impl Look) {
    let Some(Item { clip, shape: Shape::Shadow(bounds, radii, shadow), curve }) = s.frame.items.pop() else { return };
    let strips = match hidden::inside(&bounds, &look.radii(), CornerCurve::Circular, &clip, s.scale) {
        Some(inside) => hidden::around(clip, inside).collect(),
        None => vec![clip],
    };
    s.frame.items.extend(strips.into_iter().map(|clip| Item { clip, shape: Shape::Shadow(bounds, radii, shadow.clone()), curve }));
}

pub(in crate::desktop::stage) fn paint_below(s: &mut Stage, look: &impl Look) -> bool {
    let bounds = look.bounds();
    if s.layers.is_open() {
        return false;
    }
    let Some(clip) = s.visible_clip(Some(bounds)) else { return true };
    let Some(area) = area(bounds, s.scale) else { return true };
    let area = area.map(|edge| px(edge.as_f32() / s.scale)).intersect(&s.clips[0]);
    if area.intersect(&clip).is_empty() {
        return true;
    }
    let pixels = f32::from(area.size.width) * f32::from(area.size.height) * s.scale * s.scale;
    let mut step = look.step(s.scale).unwrap_or(1.);
    while look.step(s.scale).is_some() && pixels / (step * step) > MOST_TEXELS {
        step *= 2.;
    }
    if pixels / (step * step) > STILL_AREA {
        return false;
    }
    s.replay.lose();
    s.layers.read_areas[0].push(area);
    let Some(data) = read(s, area, step, look) else { return false };
    if look.opacity() < 1. && casts_shadow(s, look) {
        cut_shadow(s, look);
    }
    let [left, top, right, bottom] = edges(&area);
    let image = if step > 1. {
        let size = data.size(0);
        let [across, down] = [(right - left) / (size.width.0 - 2) as f32, (bottom - top) / (size.height.0 - 2) as f32];
        Bounds::from_corners(gpui::point(px(left - across), px(top - down)), gpui::point(px(right + across), px(bottom + down)))
    } else {
        area
    };
    s.push(Some(area), Shape::Image(media::Draw { bounds: area, image, radii: look.radii(), opacity: look.opacity(), data }));
    true
}

pub(in crate::desktop::stage) fn mix_below(s: &mut Stage, start: usize, bounds: Bounds<Pixels>, blend: Blend, opacity: f32) -> bool {
    let Some(mut group) = s.frame.items.get(start..).and_then(|items| Group::gather_within(&bounds, items, start, &s.frame.stops, &s.layers.drawn)) else { return false };
    if !is_drawable(&bounds, s.scale) {
        return false;
    }
    (group.bounds, group.is_sharp) = (bounds, is_on_grid(&bounds, s.scale));
    let Some(drawn) = picture(s, &group, bounds, None, &[]) else { return false };
    s.frame.items.truncate(start);
    s.layers.forget(start);
    s.layers.mix(start);
    paint_below(s, &Mixed { blend, bounds, opacity, drawn })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::desktop::{
        backdrop::{LoomBackdrop, loom_backdrop},
        blend::Pattern,
        glass::set_window_effects,
        media::tests::exclusive,
        stage::{
            STAGE, begin, end, expect_single_frame, pattern,
            layer::{loom_fade_begin, loom_fade_end, loom_mix_end, loom_round_begin, loom_round_end},
            loom_blend, loom_clip_pop, loom_clip_push, loom_group_begin, loom_group_end, loom_group_next, loom_path_again, loom_path_begin, loom_path_close, loom_path_fill, loom_path_kept, loom_path_line, loom_path_move, loom_path_name, loom_quad, loom_shadow, rect,
            replay::{LoomStretch, loom_record_begin, loom_record_end, loom_replay, loom_replay_number},
            reset,
        },
    };
    use gpui::{EffectContents, EffectFormat, EffectImage, EffectTexture};
    use std::rc::Rc;

    fn start() {
        reset();
        set_window_effects(false);
        frame();
    }

    fn frame() {
        begin(rect(0., 0., 200., 200.), 1.);
    }

    fn quad(x: f32, y: f32, w: f32, h: f32, color: u32) {
        loom_quad(x, y, w, h, 0., 0., 0., 0., color, 0., 0);
    }

    fn triangle(x: f32) {
        loom_path_begin();
        corners(x);
    }

    fn corners(x: f32) {
        loom_path_move(x, 0.);
        loom_path_line(x + 90., 0.);
        loom_path_line(x, 90.);
        loom_path_close();
        loom_path_fill(0x00ff00ff, false);
    }

    fn drop(x: f32, y: f32, w: f32, h: f32) -> bool {
        let look = LoomBackdrop { blur: 8., saturation: 1., opacity: 1., ..LoomBackdrop::default() };
        loom_backdrop(x, y, w, h, 6., 6., 6., 6., look, [].as_slice().into())
    }

    fn last() -> media::Draw {
        STAGE.with_borrow(|s| match &s.frame.items.last().unwrap().shape {
            Shape::Image(draw) => media::Draw { data: draw.data(), ..*draw },
            _ => panic!("no picture"),
        })
    }

    fn at(draw: &media::Draw, x: f32, y: f32) -> [u8; 4] {
        let (size, [left, top, right, bottom]) = (draw.data.size(0), edges(&draw.image));
        let [column, row] = [(x - left) / (right - left) * size.width.0 as f32, (y - top) / (bottom - top) * size.height.0 as f32].map(|v| v as usize);
        let [b, g, r, a] = draw.data.as_bytes(0).unwrap().as_chunks::<4>().0[row * size.width.0 as usize + column];
        [r, g, b, a]
    }

    fn asks_again() -> bool {
        STAGE.with_borrow_mut(|s| s.layers.asks_again())
    }

    #[test]
    fn a_backdrop_is_one_small_picture_until_what_is_below_changes() {
        let _guard = exclusive();
        start();
        let paint = |color: u32, far: u32| {
            quad(0., 0., 200., 200., 0xffffffff);
            quad(20., 40., 40., 40., color);
            quad(20., 150., 40., 40., far);
            assert!(drop(20., 20., 100., 80.));
            last()
        };
        let first = paint(0xff0000ff, 0x123456ff);
        let size = first.data.size(0);
        assert_eq!([size.width.0, size.height.0], [27, 22]);
        assert_eq!(edges(&first.bounds), [20., 20., 120., 100.]);
        assert_eq!(edges(&first.image), [16., 16., 124., 104.]);
        assert!(at(&first, 35., 60.)[1] < 90 && at(&first, 110., 60.)[1] > 250);
        frame();
        assert!(Arc::ptr_eq(&first.data, &paint(0xff0000ff, 0x654321ff).data));
        frame();
        assert!(!Arc::ptr_eq(&first.data, &paint(0x0000ffff, 0x123456ff).data));
        frame();
        quad(0., 0., 200., 200., 0xffffffff);
        loom_shadow(20., 20., 100., 80., 6., 6., 6., 6., 0., 0., 20., 0., false, 0x000000ff);
        assert!(drop(20., 20., 100., 80.));
        assert_eq!(at(&last(), 25., 60.), [255; 4]);
    }

    #[test]
    fn a_pattern_is_kept_only_while_what_is_below_it_changes() {
        let _guard = exclusive();
        start();
        let pixels = (0..64_u8).flat_map(|i| [0, 0, 0, i * 4]).collect();
        let texture = EffectTexture { size: [8, 8], format: EffectFormat::Rgba8Unorm, mip_levels: 1 };
        let picture = Rc::new(EffectImage { texture, contents: EffectContents::Pixels(pixels) });
        let area = rect(0., 0., 200., 200.);
        let mut paint = |color: u32| {
            quad(0., 0., 200., 200., color);
            let picture = Rc::clone(&picture);
            assert!(pattern(Pattern { blend: Blend::new(8, false).unwrap(), bounds: area, radii: Corners::default(), tile: area, columns: 1, opacity: 1., id: 1, picture }));
            let pixel = at(&last(), 199., 199.);
            let kept = STAGE.with_borrow_mut(|s| {
                s.layers.sweep(|_| {});
                s.layers.stencils.len()
            });
            frame();
            (pixel, kept)
        };
        assert_eq!(paint(0x808080ff), ([0x41, 0x41, 0x41, 255], 1));
        assert_eq!(paint(0xff8000ff), ([255, 0x41, 0, 255], 1));
        assert_eq!(paint(0xff8000ff), ([255, 0x41, 0, 255], 0));
    }

    #[test]
    fn a_path_below_appears_with_the_next_frame() {
        let _guard = exclusive();
        start();
        let mut greens = Vec::new();
        for _ in 0..3 {
            quad(0., 0., 200., 200., 0xffffffff);
            triangle(0.);
            triangle(110.);
            assert!(drop(0., 0., 60., 60.));
            greens.push((at(&last(), 10., 10.)[0], asks_again()));
            frame();
        }
        assert_eq!(greens[0], (255, true));
        assert!(greens[1].0 < 40 && !greens[1].1);
        assert_eq!(greens[1], greens[2]);
        assert_eq!(STAGE.with_borrow(|s| [rect(0., 0., 60., 60.), rect(110., 0., 90., 90.)].map(|area| s.layers.reads(&area))), [true, false]);
    }

    #[test]
    fn a_path_of_a_row_stays_below_a_backdrop() {
        let _guard = exclusive();
        start();
        let (mut rows, mut number) = ([0., 110.].map(|x| (x, LoomStretch::default())), 0);
        for step in 0..4 {
            quad(0., 0., 200., 200., 0xffffffff);
            let copied = rows.each_mut().map(|(x, row)| {
                *row = loom_replay(number, row.start, row.end, 0., 0.);
                let is_copied = row.whole;
                if !is_copied {
                    loom_record_begin();
                    triangle(*x);
                    *row = loom_record_end();
                }
                is_copied
            });
            number = loom_replay_number();
            assert!(rows.iter().all(|(_, row)| row.whole));
            assert!(drop(0., 0., 60., 60.));
            assert_eq!(at(&last(), 10., 10.)[0] < 40, step > 0, "frame {step}");
            assert_eq!(copied, [false, step > 0]);
            end();
            frame();
        }
    }

    #[test]
    fn a_window_edge_and_a_clip_keep_the_place_of_the_blur() {
        let _guard = exclusive();
        start();
        quad(0., 0., 200., 200., 0xffffffff);
        quad(0., 0., 40., 200., 0x000000ff);
        assert!(drop(-60., 50., 160., 60.));
        assert_eq!(edges(&last().bounds), [0., 50., 100., 110.]);
        assert!(at(&last(), 4., 80.)[0] < 10 && at(&last(), 90., 80.)[0] > 245);
        loom_clip_push(0., 0., 50., 200.);
        assert!(drop(0., 50., 100., 60.));
        assert_eq!(edges(&last().bounds), [0., 50., 100., 110.]);
        loom_clip_pop();
        let count = STAGE.with_borrow(|s| s.frame.items.len());
        assert!(drop(300., 0., 40., 40.));
        assert_eq!(STAGE.with_borrow(|s| s.frame.items.len()), count);
    }

    #[test]
    fn a_blend_in_a_fading_view_reads_only_that_view() {
        let _guard = exclusive();
        start();
        quad(0., 0., 200., 200., 0x808080ff);
        assert!(loom_fade_begin());
        quad(0., 0., 40., 40., 0xffffffff);
        loom_blend(1, false);
        quad(20., 0., 40., 40., 0x204060ff);
        assert_eq!([at(&last(), 30., 20.), at(&last(), 50., 20.)], [[0x20, 0x40, 0x60, 255]; 2]);
        assert!(loom_fade_end(0.5));
        assert!(loom_fade_begin());
        loom_blend(1, false);
        quad(0., 100., 40., 40., 0x204060ff);
        assert!(loom_fade_end(0.5));
        assert!(loom_fade_begin());
        assert!(drop(0., 0., 60., 60.));
        assert!(!loom_fade_end(0.5));
    }

    #[test]
    fn mixed_views_nest_with_their_rounded_clips() {
        let _guard = exclusive();
        start();
        quad(0., 0., 200., 200., 0x0000ffff);
        assert!(loom_fade_begin());
        loom_clip_push(10., 10., 60., 40.);
        loom_round_begin();
        assert!(loom_fade_begin());
        quad(0., 0., 90., 60., 0xff0000ff);
        quad(20., 20., 30., 20., 0x00ff00ff);
        assert!(loom_mix_end(1, true, 1.));
        loom_round_end(10., 10., 60., 40., 10., 10., 10., 10., false);
        loom_clip_pop();
        assert!(loom_mix_end(1, true, 0.5));
        let mixed = last();
        assert_eq!(at(&mixed, 15., 30.), [0, 0, 188, 255]);
        assert_eq!(at(&mixed, 10.5, 10.5)[3], 0);
    }

    #[test]
    fn a_kept_path_is_read_without_sending_its_steps_again() {
        let _guard = exclusive();
        for single in [false, true] {
            start();
            if single {
                expect_single_frame();
            }
            let mut greens = Vec::new();
            for index in 0..3 {
                quad(0., 0., 200., 200., 0xffffffff);
                if index == 0 {
                    loom_path_begin();
                    loom_path_name(7);
                    corners(0.);
                    assert_eq!(loom_path_kept(), 7);
                } else {
                    assert!(loom_path_again(7, 0x00ff00ff));
                }
                assert!(drop(0., 0., 60., 60.));
                greens.push(at(&last(), 20., 20.)[0]);
                if !single {
                    let _ = end();
                    frame();
                }
            }
            assert_eq!([greens[0] < 30, greens[1] < 30, greens[2] < 30], [single, true, true], "{greens:?}");
        }
        reset();
    }

    #[test]
    fn a_blend_in_a_masked_view_reads_what_is_below_the_mask() {
        let _guard = exclusive();
        start();
        quad(0., 0., 200., 200., 0x808080ff);
        assert!(loom_group_begin(0., 0., 40., 40., false));
        loom_blend(1, false);
        quad(0., 0., 40., 40., 0xff0000ff);
        assert_eq!(at(&last(), 20., 20.), [0x80, 0, 0, 255]);
        loom_group_next();
        quad(0., 0., 20., 40., 0x000000ff);
        assert!(loom_group_end(0, 1.));
        assert_eq!([at(&last(), 10., 20.), at(&last(), 30., 20.)], [[0x80, 0, 0, 255], [0; 4]]);
    }

    #[test]
    fn a_mixed_view_is_blended_as_one_picture() {
        let _guard = exclusive();
        start();
        quad(0., 0., 200., 200., 0x808080ff);
        assert!(loom_fade_begin());
        quad(10., 10., 40., 40., 0xff0000ff);
        quad(30., 10., 40., 40., 0x0000ffff);
        assert!(loom_mix_end(1, false, 1.));
        let mixed = last();
        assert_eq!([at(&mixed, 20., 20.), at(&mixed, 40., 20.)], [[0x80, 0, 0, 255], [0, 0, 0x80, 255]]);
        assert_eq!(STAGE.with_borrow(|s| s.frame.items.len()), 2);
        drop(0., 0., 4., 4.);
        let _ = end();
        assert!(!loom_path_again(1, 0));
    }
}
