use super::{Canvas, FLAT_AREA_PER_FRAME, Group, Held, MAX_TURNED_SIDE, STILL_AREA, TURNING_AREA, bitmap, blended, edges, projected, rounded, seen};
use crate::desktop::{
    media,
    stage::{Shape, Stage, layer::{is_on_grid, touches, whole_pixels}, rect},
    turn::Placement,
};
use gpui::{Bounds, Pixels, RenderImage, px};
use std::sync::Arc;
use tiny_skia::{FillRule, FilterQuality, Mask, Paint, PathBuilder, Pattern, Pixmap, Rect, SpreadMode, Transform};

pub(super) type RoundedArea = (Bounds<Pixels>, [f32; 4]);

fn cut_mask(size: [u32; 2], clips: &[RoundedArea], view: Transform) -> Option<Mask> {
    let mut mask: Option<Mask> = None;
    for (clip, radii) in clips {
        let mut path = PathBuilder::new();
        rounded(&mut path, edges(clip), *radii);
        let path = path.finish()?;
        match &mut mask {
            Some(mask) => mask.intersect_path(&path, FillRule::Winding, true, view),
            None => mask.insert(Mask::new(size[0], size[1])?).fill_path(&path, FillRule::Winding, true, view),
        }
    }
    mask
}

fn output_size(place: &Bounds<Pixels>, resolution: f32) -> [u32; 2] {
    [place.size.width, place.size.height].map(|side| (f32::from(side) * resolution).round().max(1.) as u32)
}

fn sign_turn(key: &mut Vec<u32>, resolution: f32, [width, height]: [u32; 2], turn: Placement) {
    key.extend([u32::MAX - 2, resolution.to_bits(), width, height]);
    key.extend(turn.bits());
}

pub(super) fn picture(s: &mut Stage, group: &Group, place: Bounds<Pixels>, turn: Option<Placement>, clips: &[RoundedArea]) -> Option<Arc<RenderImage>> {
    let (scale, [left, top, ..]) = (s.scale, edges(&place));
    let [width, height] = output_size(&place, scale);
    let size = if turn.is_some() { group.size(scale) } else { [width, height] };
    let turned = if turn.is_some() { [width, height] } else { [0; 2] };
    let pixels = [size, turned].map(|[w, h]| w as usize * h as usize).iter().sum::<usize>() + s.layers.flat_pixels;
    if pixels > FLAT_AREA_PER_FRAME {
        return None;
    }
    s.layers.flat_pixels = pixels;
    let mut key = std::mem::take(&mut s.layers.scratch_key);
    group.write_key(&mut key, scale, 0., &s.layers.drawn);
    let content = key.len();
    for (clip, radii) in clips {
        let [l, t, r, b] = edges(clip);
        key.push(u32::MAX - 3);
        key.extend([l - left, t - top, r - left, b - top].map(f32::to_bits));
        key.extend(radii.map(f32::to_bits));
    }
    let (mut resolution, mut output) = (scale, [width, height]);
    if let Some(t) = turn {
        let [x, y, ..] = edges(&group.bounds);
        let (t, cut) = (t.on_grid(x, y, 1.).moved(-left, -top), key.len());
        sign_turn(&mut key, scale, output, t);
        if !s.is_single && !s.layers.held.contains_key(key.as_slice()) {
            let coarse = scale.min((TURNING_AREA / (f32::from(place.size.width) * f32::from(place.size.height))).sqrt());
            if coarse < scale && s.layers.turns[1] {
                let fine = key.split_off(cut);
                sign_turn(&mut key, coarse, output_size(&place, coarse), t);
                if s.layers.held.contains_key(key.as_slice()) {
                    key.truncate(cut);
                    key.extend(fine);
                } else {
                    (resolution, output) = (coarse, output_size(&place, coarse));
                    s.layers.is_moving = true;
                    s.replay.lose();
                }
            }
            s.layers.turns[0] = true;
        }
    }
    let [width, height] = output;
    if let Some(held) = s.layers.held.get_mut(key.as_slice()) {
        held.painted = true;
        let image = Arc::clone(&held.image);
        if turn.is_some() && let Some(canvas) = s.layers.canvases.get_mut(&key[..content]) {
            canvas.used = true;
        }
        s.layers.stay(&key);
        s.layers.put_scratch_key(key);
        return Some(image);
    }
    let known = turn.and_then(|_| s.layers.canvases.remove(&key[..content])).map(|canvas| canvas.map);
    let is_kept = turn.is_none() && clips.is_empty() && !s.is_single;
    let map = known.or_else(|| match is_kept {
        true => s.layers.draw_kept(group, &key, scale, size),
        false => group.draw_sized(size, scale, &s.layers.drawn, &mut s.layers.sources, &mut s.layers.glyphs, true),
    });
    let image = map.and_then(|mut map| {
        let view = Transform::from_row(resolution, 0., 0., resolution, -left * resolution, -top * resolution);
        let mask = if clips.is_empty() { None } else { Some(cut_mask([width, height], clips, view)?) };
        let Some(t) = turn else {
            if let Some(mask) = &mask {
                map.apply_mask(mask);
            }
            return bitmap(map.width(), map.height(), map.take());
        };
        let [x, y, ..] = edges(&group.bounds);
        let t = t.on_grid(x, y, scale);
        let turned = if t.is_flat() {
            let mut turned = Pixmap::new(width, height)?;
            let paint = Paint { shader: Pattern::new(map.as_ref(), SpreadMode::Pad, FilterQuality::Bilinear, 1., blended(t.flat)), anti_alias: true, ..Paint::default() };
            let path = PathBuilder::from_rect(Rect::from_xywh(0., 0., map.width() as f32, map.height() as f32)?).transform(t.flat)?;
            turned.fill_path(&path, &paint, FillRule::Winding, view, mask.as_ref());
            turned
        } else {
            let (mut turned, _) = projected(&t, map.as_ref(), &place, [left, top], [resolution; 2], [width, height])?;
            if let Some(mask) = &mask {
                turned.apply_mask(mask);
            }
            turned
        };
        let canvas = Canvas { map, resolution: scale, sigma: 0., used: true, marks: Vec::new(), is_patched: false };
        s.layers.canvases.insert(key[..content].to_vec(), canvas);
        bitmap(width, height, turned.take())
    });
    if let Some(image) = &image {
        s.layers.held.insert(key.clone(), Held { image: Arc::clone(image), painted: true });
    }
    s.layers.put_scratch_key(key);
    image
}

pub(super) fn is_drawable(area: &Bounds<Pixels>, scale: f32) -> bool {
    let [w, h] = [area.size.width, area.size.height].map(|side| f32::from(side) * scale);
    w.max(h) <= MAX_TURNED_SIDE && w * h <= STILL_AREA
}

pub(in crate::desktop::stage) fn flatten(s: &mut Stage, start: usize, turn: Option<Placement>, clips: &[RoundedArea], opacity: f32) -> bool {
    let Some(mut group) = s.frame.items.get(start..).and_then(|items| Group::gather(items, start, &s.frame.stops, &s.layers.drawn)) else { return false };
    let (scale, Some(&clip)) = (s.scale, s.clips.last()) else { return false };
    let whole = match turn {
        Some(t) => t.area(edges(&if t.is_flat() { group.bounds } else { whole_pixels(group.bounds, scale).dilate(px(1. / scale)) })).unwrap_or(clip),
        None => group.bounds,
    };
    let whole = whole_pixels(whole, scale);
    s.replay.cut(&whole, &clip);
    let place = whole.intersect(&whole_pixels(clip, scale));
    if !place.is_empty() {
        group.bounds = match turn {
            Some(t) => {
                let shown = if is_drawable(&group.bounds, scale) { Some(group.bounds) } else { seen(t.flat, &clip).filter(|_| t.is_flat()).map(|seen| group.bounds.intersect(&seen)) };
                let Some(shown) = shown.filter(|shown| !shown.is_empty() && is_drawable(shown, scale)) else { return false };
                whole_pixels(shown, scale).dilate(px(1. / scale))
            }
            None => place,
        };
        group.is_sharp = true;
        if !is_drawable(&place, scale) {
            return false;
        }
        let Some(data) = picture(s, &group, place, turn, clips) else { return false };
        s.frame.items.truncate(start);
        s.layers.forget(start);
        s.push(Some(place), Shape::Image(media::Draw { opacity, ..media::Draw::whole(place, data) }));
        return true;
    }
    s.frame.items.truncate(start);
    s.layers.forget(start);
    true
}

pub(in crate::desktop::stage) fn cut_corners(s: &mut Stage, start: usize, clip: Bounds<Pixels>, radii: [f32; 4]) {
    let (scale, Some(&outer)) = (s.scale, s.clips.last()) else { return };
    let [left, top, right, bottom] = edges(&clip);
    let up = ((top + radii[0].max(radii[1])) * scale).ceil() / scale;
    let down = ((bottom - radii[2].max(radii[3])) * scale).floor() / scale;
    let is_nested = s.frame.items[start..].iter().any(|item| matches!(item.shape, Shape::Group(..)));
    let bands = if is_nested || !is_on_grid(&clip, scale) || down <= up { vec![clip] } else { vec![rect(left, top, right - left, up - top), rect(left, down, right - left, bottom - down)] };
    let mut drawn = Vec::new();
    for band in &bands {
        let whole = whole_pixels(*band, scale);
        s.replay.cut(&whole, &outer);
        let place = whole.intersect(&whole_pixels(outer, scale));
        if place.is_empty() {
            continue;
        }
        if !is_drawable(&place, scale) {
            return;
        }
        let Some(mut group) = Group::gather_within(&place, &s.frame.items[start..], start, &s.frame.stops, &s.layers.drawn) else { return };
        if group.parts.is_empty() {
            continue;
        }
        group.bounds = place;
        group.is_sharp = true;
        let Some(data) = picture(s, &group, place, None, &[(clip, radii)]) else { return };
        drawn.push((place, data));
    }
    if is_nested {
        s.frame.items.truncate(start);
        s.layers.forget(start);
    }
    let middle = if bands.len() == 1 { Bounds::default() } else { rect(left, up, right - left, down - up) };
    for item in &mut s.frame.items[start..] {
        if touches(item, &clip) {
            item.clip = item.clip.intersect(&middle);
        }
    }
    for (place, data) in drawn {
        s.push(Some(place), Shape::Image(media::Draw::whole(place, data)));
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::desktop::{
        glass::set_window_effects,
        media::tests::exclusive,
        stage::{
            Item, OUTLINED, STAGE, begin, layer::{loom_fade_begin, loom_fade_end, loom_round_begin, loom_round_end}, loom_clip_pop, loom_clip_push, loom_group_begin, loom_group_end, loom_group_next,
            loom_path_again, loom_path_begin, loom_path_close, loom_path_dash, loom_path_fill, loom_path_stroke, loom_path_kept, loom_path_line, loom_path_move, loom_quad, loom_shadow, reset, stage, soft::{loom_blur_begin, loom_blur_end, loom_turn_begin, loom_turn_clip, loom_turn_depth, loom_turn_end},
        },
    };
    use std::cell::Cell;

    const RED: u32 = 0xff0000ff;
    const BLUE: u32 = 0x0000ffff;

    fn start(scale: f32) {
        reset();
        begin(rect(0., 0., 200., 200.), scale);
        set_window_effects(false);
    }

    fn quad(x: f32, y: f32, w: f32, h: f32, color: u32) {
        loom_quad(x, y, w, h, 0., 0., 0., 0., color, 0., 0);
    }

    fn shape(points: &[(f32, f32)], color: u32) {
        loom_path_begin();
        loom_path_move(points[0].0, points[0].1);
        for (x, y) in &points[1..] {
            loom_path_line(*x, *y);
        }
        loom_path_close();
        loom_path_fill(color, false);
    }

    fn block(x: f32, y: f32, w: f32, h: f32, color: u32) {
        shape(&[(x, y), (x + w, y), (x + w, y + h), (x, y + h)], color);
    }

    fn pictures() -> Vec<media::Draw> {
        STAGE.with_borrow(|s| s.frame.items.iter().filter_map(|item| if let Shape::Image(draw) = &item.shape { Some(media::Draw { data: draw.data(), ..*draw }) } else { None }).collect())
    }

    fn count() -> usize {
        STAGE.with_borrow(|s| s.frame.items.len())
    }

    fn color(draw: &media::Draw, x: f32, y: f32) -> [u8; 4] {
        let (size, [left, top, right, bottom]) = (draw.data.size(0), edges(&draw.image));
        let [width, height] = [size.width.0, size.height.0];
        let column = ((x - left) / (right - left) * width as f32) as i32;
        let row = ((y - top) / (bottom - top) * height as f32) as i32;
        let [b, g, r, a] = draw.data.as_bytes(0).unwrap().as_chunks::<4>().0[(row * width + column) as usize];
        [r, g, b, a]
    }

    #[test]
    fn a_mask_cuts_the_content_of_its_group() {
        let _guard = exclusive();
        for scale in [1., 1.5, 2.] {
            start(scale);
            quad(0., 0., 200., 200., 0xffffffff);
            assert!(loom_group_begin(10., 10., 80., 80., false));
            quad(0., 0., 200., 200., RED);
            loom_group_next();
            shape(&[(50., 20.), (80., 80.), (20., 80.)], 0x000000ff);
            assert!(loom_group_end(0, 1.));
            let [draw] = &pictures()[..] else { panic!() };
            assert_eq!(count(), 2);
            assert_eq!([color(draw, 50., 60.), color(draw, 14., 14.), color(draw, 24., 30.)], [[255, 0, 0, 255], [0; 4], [0; 4]]);
        }
    }

    #[test]
    fn a_cut_leaves_a_hole_in_the_group_around_it() {
        let _guard = exclusive();
        start(1.);
        assert!(loom_group_begin(0., 0., 60., 60., true));
        quad(0., 0., 60., 60., BLUE);
        assert!(loom_group_begin(20., 20., 20., 20., true));
        block(20., 20., 20., 20., RED);
        assert!(loom_group_end(2, 1.));
        assert!(loom_group_end(1, 1.));
        let [draw] = &pictures()[..] else { panic!() };
        assert_eq!([color(draw, 10., 10.), color(draw, 30., 30.)], [[0, 0, 255, 255], [0; 4]]);
        assert!(loom_group_begin(20., 20., 20., 20., true));
        block(20., 20., 20., 20., RED);
        assert!(!loom_group_end(2, 1.));
        assert_eq!(count(), 1);
    }

    #[test]
    fn overlapping_content_fades_as_one_picture() {
        let _guard = exclusive();
        start(1.);
        let paint = || {
            quad(10., 10., 40., 40., RED);
            quad(20., 20., 40., 40., BLUE);
        };
        assert!(loom_fade_begin());
        paint();
        assert!(loom_fade_end(0.5));
        let [draw] = &pictures()[..] else { panic!() };
        assert_eq!((draw.opacity, color(draw, 30., 30.), color(draw, 12., 12.)), (0.5, [0, 0, 255, 255], [255, 0, 0, 255]));
        let kept = Arc::clone(&draw.data);
        STAGE.with_borrow_mut(|s| s.layers.sweep(drop));
        begin(rect(0., 0., 200., 200.), 1.);
        assert!(loom_fade_begin());
        paint();
        assert!(loom_fade_end(0.25));
        assert!(Arc::ptr_eq(&pictures()[0].data, &kept));
        assert!(loom_fade_begin());
        quad(100., 100., 10., 10., RED);
        assert!(!loom_fade_end(0.5));
        assert_eq!(count(), 1);
    }

    #[test]
    fn a_rounded_clip_draws_only_its_corner_rows_in_software() {
        let _guard = exclusive();
        start(1.);
        loom_clip_push(20., 20., 100., 90.);
        loom_round_begin();
        block(0., 0., 200., 200., RED);
        loom_round_end(20., 20., 100., 90., 20., 20., 20., 20., false);
        loom_clip_pop();
        let drawn = pictures();
        assert_eq!(drawn.iter().map(|draw| draw.bounds).collect::<Vec<_>>(), [rect(20., 20., 100., 20.), rect(20., 90., 100., 20.)]);
        assert_eq!([color(&drawn[0], 21., 21.), color(&drawn[0], 70., 21.), color(&drawn[1], 118., 108.)], [[0; 4], [255, 0, 0, 255], [0; 4]]);
        assert_eq!(STAGE.with_borrow(|s| s.frame.items[0].clip), rect(20., 40., 100., 50.));
        start(1.);
        loom_clip_push(20., 20., 30., 30.);
        loom_round_begin();
        block(0., 0., 200., 200., RED);
        loom_round_end(20., 20., 30., 30., 15., 15., 15., 15., false);
        let [draw] = &pictures()[..] else { panic!() };
        assert_eq!(draw.bounds, rect(20., 20., 30., 30.));
        assert!(STAGE.with_borrow(|s| s.frame.items[0].clip.is_empty()));
        assert_eq!([color(draw, 21., 21.), color(draw, 35., 35.)], [[0; 4], [255, 0, 0, 255]]);
    }

    #[test]
    fn a_turned_view_becomes_a_picture_of_its_turned_content() {
        let _guard = exclusive();
        start(2.);
        assert!(loom_turn_begin());
        loom_shadow(0., 0., 20., 10., 0., 0., 0., 0., 0., 0., 0., 0., false, RED);
        loom_shadow(20., 0., 20., 10., 0., 0., 0., 0., 0., 0., 0., 0., false, BLUE);
        assert!(loom_turn_end(0., 1., -1., 0., 100., 50., 0.5));
        let [draw] = &pictures()[..] else { panic!() };
        assert_eq!((count(), draw.opacity), (1, 0.5));
        assert_eq!([color(draw, 95., 60.), color(draw, 95., 80.)], [[255, 0, 0, 255], [0, 0, 255, 255]]);
    }

    #[test]
    fn a_view_with_depth_is_a_trapezoid_in_software() {
        let _guard = exclusive();
        for scale in [1., 2., 4.] {
            let draw = |depth: f32, rounds: f32| {
                start(scale);
                assert!(loom_turn_begin());
                loom_shadow(0., 0., 100., 50., 0., 0., 0., 0., 0., 0., 0., 0., false, RED);
                loom_shadow(0., 50., 100., 50., 0., 0., 0., 0., 0., 0., 0., 0., false, BLUE);
                if rounds > 0. {
                    loom_turn_clip(20., 20., 100., 100., rounds, 0., 0., 0.);
                }
                loom_turn_depth(0., depth, 1.);
                assert!(loom_turn_end(1., 0., 0., 1., 20., 20., 1.));
                let [draw] = &pictures()[..] else { panic!() };
                media::Draw { data: draw.data(), ..*draw }
            };
            let flat = draw(0., 0.);
            assert_eq!([color(&flat, 22., 118.), color(&flat, 118., 118.), color(&flat, 60., 72.)], [[0, 0, 255, 255]; 3]);
            let deep = draw(0.01, 0.);
            let [left, top, right, bottom] = edges(&deep.bounds);
            assert!([10. - left, 20. - top, right - 120., bottom - 60.].iter().all(|soft| (0.0..4.).contains(soft)), "{:?}", deep.bounds);
            let shown = [(22., 21.), (112., 21.), (60., 50.), (12., 58.), (58., 58.), (66., 58.), (110., 50.)].map(|(x, y)| color(&deep, x, y));
            assert_eq!(shown, [[255, 0, 0, 255], [255, 0, 0, 255], [0, 0, 255, 255], [0, 0, 255, 255], [0, 0, 255, 255], [0; 4], [0; 4]]);
            let round = draw(0.01, 20.);
            assert_eq!([color(&round, 22., 21.), color(&round, 60., 30.), color(&round, 12., 58.)], [[0; 4], [255, 0, 0, 255], [0; 4]]);
        }
        reset();
    }

    #[test]
    fn a_view_that_reaches_the_eye_is_drawn_in_software() {
        let _guard = exclusive();
        for (view, depth, [sx, tx], (x, y)) in [([0., 0., 100., 100.], 0.125, [0.984375, -0.125], (7.2, 0.5)), ([-1000., 0., 2000., 100.], 0.0009989, [2., 0.], (80., 40.))] {
            start(1.);
            assert!(loom_turn_begin());
            loom_shadow(view[0], view[1], view[2], view[3], 0., 0., 0., 0., 0., 0., 0., 0., false, RED);
            loom_turn_depth(depth, 0., 1.);
            assert!(loom_turn_end(sx, 0., 0., 1., tx, 0., 1.));
            let [draw] = &pictures()[..] else { panic!("{depth}") };
            assert!(color(draw, x, y)[0] > 0, "{depth}");
        }
        reset();
    }

    #[test]
    fn a_kept_picture_belongs_to_one_depth_and_one_resolution() {
        let _guard = exclusive();
        reset();
        let mut turned = |depth: f32, side: f32, moves: bool| {
            begin(rect(0., 0., side, side), 1.);
            set_window_effects(false);
            STAGE.with_borrow_mut(|s| s.layers.turns[1] = moves);
            assert!(loom_turn_begin());
            loom_shadow(0., 0., 600., 600., 0., 0., 0., 0., 0., 0., 0., 0., false, RED);
            loom_turn_depth(depth, 0., 1.);
            assert!(loom_turn_end(4., 0., 0., 4., 0., 0., 1.));
            Arc::clone(&pictures()[0].data)
        };
        let coarse = turned(1. / 8192., 2048., true);
        let fine = turned(1. / 8192., 1024., false);
        assert_eq!(coarse.size(0), fine.size(0));
        assert!(!Arc::ptr_eq(&coarse, &fine));
        assert!(Arc::ptr_eq(&fine, &turned(1. / 8192., 1024., false)));
        assert!(!Arc::ptr_eq(&fine, &turned(1. / 4096., 1024., false)));
        reset();
    }

    #[test]
    fn what_cannot_be_drawn_in_software_is_taken_back() {
        let _guard = exclusive();
        start(1.);
        let paint = || {
            loom_shadow(10., 10., 40., 40., 0., 0., 0., 0., 0., 0., 4., 0., true, RED);
            block(10., 10., 40., 40., BLUE);
        };
        assert!(loom_group_begin(0., 0., 60., 60., false));
        paint();
        loom_group_next();
        block(10., 10., 40., 40., RED);
        assert!(!loom_group_end(0, 1.));
        assert!(loom_fade_begin());
        paint();
        assert!(!loom_fade_end(0.5));
        assert!(loom_turn_begin());
        paint();
        assert!(!loom_turn_end(0., 1., -1., 0., 100., 50., 1.));
        assert_eq!(count(), 0);
        loom_round_begin();
        paint();
        loom_round_end(10., 10., 40., 40., 9., 9., 9., 9., false);
        assert_eq!((count(), pictures().len()), (2, 0));
    }

    #[test]
    fn the_pictures_of_a_frame_have_a_limit() {
        let _guard = exclusive();
        reset();
        let side = 2048.;
        for _ in 0..2 {
            begin(rect(0., 0., 2. * side, side), 1.);
            set_window_effects(false);
            let fades = |w: f32| {
                assert!(loom_fade_begin());
                quad(0., 0., w, side, RED);
                quad(0., 0., 20., 20., BLUE);
                loom_fade_end(0.5)
            };
            assert!(!fades(side + 1.));
            assert_eq!([(); 5].map(|()| fades(side)), [true, true, true, true, false]);
            assert_eq!((count(), pictures().len()), (4, 4));
            STAGE.with_borrow_mut(|s| s.layers.sweep(drop));
        }
        reset();
    }

    #[test]
    fn a_large_view_is_coarser_only_while_it_turns() {
        let _guard = exclusive();
        for (side, moves) in [(1500., true), (400., false)] {
            reset();
            let mut turned = |angle: f32| {
                begin(rect(0., 0., 1600., 1600.), 1.);
                set_window_effects(false);
                assert!(loom_turn_begin());
                loom_shadow(0., 0., side, side, 0., 0., 0., 0., 0., 0., 0., 0., false, RED);
                let (sin, cos) = angle.sin_cos();
                assert!(loom_turn_end(cos, sin, -sin, cos, 0., 0., 1.));
                let (width, asks) = (pictures()[0].data.size(0).width.0, STAGE.with_borrow_mut(|s| std::mem::take(&mut s.layers.is_moving)));
                STAGE.with_borrow_mut(|s| s.layers.sweep(drop));
                (width, asks)
            };
            let first = turned(0.);
            assert!(!first.1 && first.0 >= side as i32);
            for angle in [0.02, 0.04, 0.06] {
                let (width, asks) = turned(angle);
                assert_eq!((width <= 1100, asks), (true, moves));
            }
            let rest = turned(0.06);
            assert!(!rest.1 && rest.0 >= side as i32 - 4);
            assert_eq!(turned(0.06), rest);
        }
        reset();
    }

    #[test]
    fn a_path_in_a_picture_is_traced_only_when_it_changes_and_never_outlined() {
        let _guard = exclusive();
        let faded: fn(&dyn Fn()) = |content| {
            assert!(loom_fade_begin());
            content();
            quad(0., 0., 50., 20., BLUE);
            assert!(loom_fade_end(0.5));
        };
        let masked: fn(&dyn Fn()) = |content| {
            assert!(loom_group_begin(0., 0., 100., 100., true));
            quad(0., 0., 100., 100., BLUE);
            loom_group_next();
            content();
            assert!(loom_group_end(0, 1.));
        };
        let blurred: fn(&dyn Fn()) = |content| {
            loom_blur_begin();
            content();
            assert!(loom_blur_end(2.));
        };
        let states = [(1., 10., RED), (1., 10., RED), (1., 10., BLUE), (2., 10., RED), (1., 10., RED), (1., 30., RED), (1., 10., RED)];
        for within in [faded, masked, blurred] {
            let play = |keeps: bool| {
                reset();
                let (mut known, mut frames) = (None, Vec::new());
                for (scale, x, color) in states {
                    begin(rect(0., 0., 200., 200.), scale);
                    set_window_effects(false);
                    let (kept, outlines) = (Cell::new(0), OUTLINED.get());
                    let is_traced = Cell::new(false);
                    within(&|| match known {
                        Some((place, name)) if keeps && place == x && loom_path_again(name, color) => kept.set(name),
                        _ => {
                            let points: Vec<_> = (0..64).map(|i| (x + i as f32, 10. + (i % 7) as f32 * 5.)).collect();
                            shape(&points, color);
                            is_traced.set(true);
                            kept.set(loom_path_kept());
                        }
                    });
                    known = Some((x, kept.get()));
                    assert_eq!(OUTLINED.get(), outlines);
                    let [draw] = &pictures()[..] else { panic!() };
                    frames.push((is_traced.get(), draw.bounds, draw.data.size(0), draw.data.as_bytes(0).unwrap().to_vec()));
                    stage(|s| {
                        s.layers.sweep(drop);
                        s.sweep_long_paths();
                    });
                }
                frames
            };
            let (kept, new) = (play(true), play(false));
            assert_eq!(kept.iter().map(|frame| frame.0).collect::<Vec<_>>(), [true, false, false, false, false, true, true]);
            assert!(new.iter().all(|frame| frame.0));
            for (kept, new) in kept.iter().zip(&new) {
                assert!((kept.1, kept.2, &kept.3) == (new.1, new.2, &new.3));
            }
            assert!((kept[3].2, &kept[3].3) != (kept[0].2, &kept[0].3) && (kept[5].1, &kept[5].3) != (kept[0].1, &kept[0].3));
        }
        reset();
    }

    #[test]
    fn a_path_leaves_a_picture_with_its_curves_and_is_forgotten_with_it() {
        let _guard = exclusive();
        reset();
        let points: Vec<_> = (0..64).map(|i| (10. + i as f32, 10. + (i % 7) as f32 * 5.)).collect();
        let outlines = OUTLINED.get();
        start(1.);
        loom_blur_begin();
        shape(&points, RED);
        let kept = loom_path_kept();
        assert!(!loom_blur_end(-1.));
        assert_eq!(OUTLINED.get(), outlines);
        STAGE.with_borrow(|s| {
            let Shape::Path(outline, _) = &s.frame.items[0].shape else { panic!() };
            assert!(outline.curves.path().is_some());
        });
        assert_eq!(OUTLINED.get(), outlines + 1);
        stage(|s| s.sweep_long_paths());
        begin(rect(0., 0., 200., 200.), 1.);
        assert!(loom_path_again(kept, RED));
        assert_eq!(OUTLINED.get(), outlines + 1);
        stage(|s| (s.sweep_long_paths(), s.sweep_long_paths()));
        assert!(stage(|s| s.long_paths.is_empty() && s.earlier_long_paths.is_empty()));
        assert!(!loom_path_again(kept, RED));
        reset();
    }

    #[test]
    fn a_path_that_gpui_cannot_build_changes_no_pixel_of_a_picture() {
        let _guard = exclusive();
        let faded: fn(&dyn Fn()) = |content| {
            assert!(loom_fade_begin());
            quad(0., 0., 50., 20., BLUE);
            content();
            assert!(loom_fade_end(0.5));
        };
        let masked: fn(&dyn Fn()) = |content| {
            assert!(loom_group_begin(0., 0., 100., 100., true));
            quad(0., 0., 100., 100., BLUE);
            loom_group_next();
            content();
            quad(0., 0., 40., 40., RED);
            assert!(loom_group_end(0, 1.));
        };
        let blurred: fn(&dyn Fn()) = |content| {
            loom_blur_begin();
            quad(0., 0., 50., 20., BLUE);
            content();
            assert!(loom_blur_end(2.));
        };
        let one_point: &dyn Fn() = &|| {
            loom_path_begin();
            loom_path_move(10., 10.);
            loom_path_fill(RED, false);
        };
        let huge: &dyn Fn() = &|| shape(&[(0., 0.), (3e38, 3e38), (-3e38, 3e38)], RED);
        let none: &dyn Fn() = &|| ();
        for within in [faded, masked, blurred] {
            let frame = |bad: &dyn Fn()| {
                start(1.);
                within(bad);
                let [draw] = &pictures()[..] else { panic!() };
                (draw.bounds, draw.data.size(0), draw.data.as_bytes(0).unwrap().to_vec())
            };
            let plain = frame(none);
            for bad in [one_point, huge] {
                assert!(frame(bad) == plain);
            }
        }
        reset();
    }

    #[test]
    fn a_path_under_an_empty_clip_is_outside_and_one_under_a_pixel_is_not() {
        let _guard = exclusive();
        start(1.);
        for (width, height) in [(0., 20.), (20., 0.), (1., 1.)] {
            loom_clip_push(10., 10., width, height);
            block(10., 10., 20., 20., RED);
            loom_clip_pop();
        }
        let outside = STAGE.with_borrow(|s| s.frame.items.iter().map(Item::is_outside).collect::<Vec<_>>());
        assert_eq!(outside, [true, true, false]);
        reset();
    }

    #[test]
    fn a_kept_dashed_stroke_is_sent_again_in_a_picture_with_its_dash() {
        let _guard = exclusive();
        let blurred: fn(&dyn Fn()) = |content| {
            loom_blur_begin();
            content();
            assert!(loom_blur_end(2.));
        };
        let masked: fn(&dyn Fn()) = |content| {
            assert!(loom_group_begin(0., 0., 100., 100., true));
            quad(0., 0., 100., 100., BLUE);
            loom_group_next();
            content();
            assert!(loom_group_end(0, 1.));
        };
        let line = |dash: f32| {
            let points: Vec<_> = (0..64).map(|i| (10. + i as f32, 20. + (i % 2) as f32)).collect();
            loom_path_begin();
            loom_path_move(points[0].0, points[0].1);
            for (x, y) in &points[1..] {
                loom_path_line(*x, *y);
            }
            if dash > 0. {
                loom_path_dash(dash);
                loom_path_dash(dash);
            }
            loom_path_stroke(RED, 4., 0, 0);
        };
        for within in [blurred, masked] {
            reset();
            let play = |again: Option<u64>, dash: f32| {
                begin(rect(0., 0., 200., 200.), 1.);
                set_window_effects(false);
                let (kept, sent) = (Cell::new(0), Cell::new(false));
                within(&|| {
                    if let Some(name) = again && loom_path_again(name, RED) {
                        (kept.set(name), sent.set(true));
                        return;
                    }
                    line(dash);
                    kept.set(loom_path_kept());
                });
                let [draw] = &pictures()[..] else { panic!() };
                let bytes = draw.data.as_bytes(0).unwrap().to_vec();
                stage(|s| {
                    s.layers.sweep(drop);
                    s.sweep_long_paths();
                });
                (kept.get(), bytes, sent.get())
            };
            let (name, first, _) = play(None, 6.);
            assert_ne!(name, 0);
            let (_, second, sent) = play(Some(name), 6.);
            assert!(sent && second == first);
            assert!(play(None, 0.).1 != first);
        }
        reset();
    }
}
