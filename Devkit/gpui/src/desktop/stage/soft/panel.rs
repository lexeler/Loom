use super::super::{Stage, rect, stage};
use super::{Capture, Group, boundless, finite};
use gpui::{Bounds, Pixels};
use safer_ffi::prelude::*;
use std::collections::HashMap;

const MAX_SIDE: f32 = 16_384.;
const FAILED: u32 = 0;
const UNCHANGED: u32 = 1;
const DRAWN: u32 = 2;

struct Panel {
    key: Vec<u32>,
    size: [u32; 2],
    pixels: Vec<u8>,
}

#[derive(Default)]
pub(super) struct Panels(HashMap<u32, Panel>);

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct LoomPanel {
    pub state: u32,
    pub width: u32,
    pub height: u32,
}

#[ffi_export]
pub fn loom_panel_begin(width: f32, height: f32) {
    stage(|s| {
        if s.scale == 0. {
            s.scale = 1.;
        }
        let outer = std::mem::replace(&mut s.clips, vec![rect(0., 0., width, height)]);
        s.layers.open.push(Capture { start: s.frame.items.len(), outer: Some(outer) });
        s.layers.open_panels += 1;
    });
}

fn draw(s: &mut Stage, start: usize, id: u32, region: Bounds<Pixels>, resolution: f32) -> Option<LoomPanel> {
    let longest = f32::from(region.size.width.max(region.size.height)) * resolution;
    if region.is_empty() || !(longest > 0. && longest <= MAX_SIDE) {
        return None;
    }
    let mut group = Group::collect(&boundless(), &s.frame.items[start..], start, &s.frame.stops, &s.layers.drawn, true)?;
    group.bounds = region;
    let mut key = Vec::new();
    group.write_key(&mut key, resolution, 0., &s.layers.drawn);
    if let Some(known) = s.layers.panels.0.get(&id).filter(|known| known.key == key) {
        return Some(LoomPanel { state: UNCHANGED, width: known.size[0], height: known.size[1] });
    }
    let map = group.draw(resolution, &s.layers.drawn, &mut s.layers.sources, &mut s.layers.glyphs, true)?;
    let size = [map.width(), map.height()];
    s.layers.panels.0.insert(id, Panel { key, size, pixels: map.take() });
    Some(LoomPanel { state: DRAWN, width: size[0], height: size[1] })
}

#[ffi_export]
pub fn loom_panel_end(id: u32, resolution: f32) -> LoomPanel {
    stage(|s| {
        let failed = LoomPanel { state: FAILED, width: 0, height: 0 };
        if !matches!(s.layers.open.last(), Some(Capture { outer: Some(_), .. })) {
            return failed;
        }
        let Some(Capture { start, outer: Some(outer) }) = s.layers.open.pop() else { return failed };
        s.layers.open_panels = s.layers.open_panels.saturating_sub(1);
        let region = std::mem::replace(&mut s.clips, outer).first().copied().unwrap_or_default();
        let drawn = draw(s, start, id, region, finite(resolution)).unwrap_or_else(|| {
            s.layers.panels.0.remove(&id);
            failed
        });
        s.frame.items.truncate(start);
        s.layers.forget(start);
        drawn
    })
}

#[ffi_export]
pub fn loom_panel_read(id: u32, mut rgba: c_slice::Mut<'_, u8>) -> bool {
    stage(|s| {
        let Some(panel) = s.layers.panels.0.get_mut(&id) else { return false };
        let pixels = std::mem::take(&mut panel.pixels);
        let fits = !pixels.is_empty() && pixels.len() == rgba.len();
        if fits {
            rgba.copy_from_slice(&pixels);
        }
        fits
    })
}

#[ffi_export]
pub fn loom_panel_close(id: u32) {
    stage(|s| s.layers.panels.0.remove(&id));
}

#[cfg(test)]
mod tests {
    use super::super::super::{STAGE, begin, layer::{loom_fade_begin, loom_fade_end}, loom_blend, loom_clip_pop, loom_clip_push, loom_group_begin, loom_group_end, loom_path_begin, loom_path_close, loom_path_fill, loom_path_line, loom_path_move, loom_quad, reset, soft::{loom_turn_begin, loom_turn_end}};
    use super::*;
    use crate::desktop::{glass::set_window_effects, media::tests::exclusive};

    fn square(x: f32, y: f32, color: u32) {
        loom_quad(x, y, 10., 10., 0., 0., 0., 0., color, 0., 0);
    }

    fn panel(id: u32, resolution: f32, draw: impl FnOnce()) -> LoomPanel {
        loom_panel_begin(20., 10.);
        draw();
        loom_panel_end(id, resolution)
    }

    fn pixels(id: u32, panel: LoomPanel) -> Option<Vec<[u8; 4]>> {
        let mut bytes = vec![0; (panel.width * panel.height * 4) as usize];
        loom_panel_read(id, bytes.as_mut_slice().into()).then(|| bytes.as_chunks::<4>().0.to_vec())
    }

    #[test]
    fn a_panel_is_drawn_only_when_its_content_changes_and_leaves_the_frame_as_it_was() {
        let _guard = exclusive();
        reset();
        begin(rect(0., 0., 400., 400.), 1.);
        square(300., 300., 0xff0000ff);
        let first = panel(1, 2., || square(0., 0., 0x0000ffff));
        assert_eq!(first, LoomPanel { state: DRAWN, width: 40, height: 20 });
        let drawn = pixels(1, first).unwrap();
        assert_eq!([drawn[0], drawn[19], drawn[20], drawn[799]], [[0, 0, 255, 255], [0, 0, 255, 255], [0; 4], [0; 4]]);
        assert_eq!(pixels(1, first), None);
        assert_eq!(panel(1, 2., || square(0., 0., 0x0000ffff)).state, UNCHANGED);
        assert_eq!(panel(2, 2., || square(0., 0., 0x0000ffff)).state, DRAWN);
        assert_eq!(panel(1, 2., || square(1., 0., 0x0000ffff)).state, DRAWN);
        assert_eq!(panel(1, 1., || square(1., 0., 0x0000ffff)), LoomPanel { state: DRAWN, width: 20, height: 10 });
        STAGE.with_borrow(|s| assert_eq!((s.frame.items.len(), s.clips.len(), s.layers.open.len(), s.layers.drawn.len()), (1, 1, 0, 0)));
        loom_panel_close(1);
        assert_eq!(panel(1, 1., || square(1., 0., 0x0000ffff)).state, DRAWN);
        reset();
    }

    #[test]
    fn a_panel_drawn_before_the_first_frame_keeps_its_mirrored_part() {
        let _guard = exclusive();
        reset();
        let drawn = panel(1, 1., || {
            assert!(loom_turn_begin());
            loom_clip_push(0., 0., 5., 10.);
            square(0., 0., 0xff0000ff);
            loom_clip_pop();
            assert!(loom_turn_end(-1., 0., 0., 1., 20., 0., 1.));
        });
        let drawn = pixels(1, drawn).unwrap();
        assert_eq!([drawn[2], drawn[12], drawn[17]], [[0; 4], [0; 4], [255, 0, 0, 255]]);
        reset();
    }

    #[test]
    fn an_empty_panel_is_clear_and_an_impossible_one_fails() {
        let _guard = exclusive();
        reset();
        let empty = panel(1, 1., || {});
        assert!(pixels(1, empty).unwrap().iter().all(|pixel| *pixel == [0; 4]));
        for resolution in [0., -1., f32::NAN, f32::INFINITY, 1e6] {
            assert_eq!(panel(1, resolution, || {}).state, FAILED);
        }
        assert_eq!(loom_panel_end(1, 1.).state, FAILED);
        reset();
    }

    #[test]
    fn a_shape_cut_out_of_a_path_leaves_the_rest_of_the_path_in_any_window() {
        let _guard = exclusive();
        for effects in [true, false] {
            for scale in [None, Some(1.), Some(1.5)] {
                reset();
                if let Some(scale) = scale {
                    begin(rect(0., 0., 400., 400.), scale);
                }
                set_window_effects(effects);
                let drawn = panel(1, 1., || {
                    square(0., 0., 0xff0000ff);
                    assert!(loom_group_begin(0., 0., 20., 10., true));
                    loom_path_begin();
                    loom_path_move(5., 0.);
                    loom_path_line(20., 0.);
                    loom_path_line(20., 10.);
                    loom_path_line(5., 10.);
                    loom_path_close();
                    loom_path_fill(0x000000ff, false);
                    assert!(loom_group_begin(15., 0., 5., 10., true));
                    square(15., 0., 0x000000ff);
                    assert!(loom_group_end(2, 1.));
                    assert!(loom_group_end(1, 1.));
                    assert!(loom_fade_begin());
                    square(18., 0., 0xff0000ff);
                    square(18., 0., 0x0000ffff);
                    assert!(loom_fade_end(0.5));
                });
                let drawn = pixels(1, drawn).unwrap();
                assert_eq!([drawn[2], drawn[12], drawn[16], drawn[19]], [[255, 0, 0, 255], [0, 0, 0, 255], [0; 4], [0, 0, 128, 128]], "{effects} {scale:?}");
            }
        }
        reset();
    }

    #[test]
    fn a_blend_mode_over_nothing_keeps_its_color_and_a_faded_view_fades() {
        let _guard = exclusive();
        reset();
        begin(rect(0., 0., 400., 400.), 1.);
        let drawn = panel(1, 1., || {
            loom_blend(1, false);
            square(0., 0., 0xff0000ff);
            loom_blend(0, false);
            assert!(loom_fade_begin());
            square(10., 0., 0xff0000ff);
            square(10., 0., 0x0000ffff);
            assert!(loom_fade_end(0.5));
        });
        let drawn = pixels(1, drawn).unwrap();
        assert_eq!([drawn[5], drawn[15]], [[255, 0, 0, 255], [0, 0, 128, 128]]);
        reset();
    }
}
