use super::{Job, Media, Store, submit};

const SPAN: u8 = 16;

#[derive(Default)]
pub(super) struct Extent {
    pub(super) scales: bool,
    pub(super) whole: bool,
    pub(super) asked: u32,
    edge: u32,
    latest: u32,
    frames: u8,
}

impl Extent {
    pub(super) fn show(&mut self, edge: u32, longest: u32) {
        self.latest = self.latest.max(edge);
        if edge > self.edge {
            self.edge = if self.edge == 0 { edge } else { longest };
        }
    }

    pub(super) fn settle(&mut self) {
        self.frames += 1;
        if self.frames == SPAN {
            (self.edge, self.latest, self.frames) = (self.latest, 0, 0);
        }
    }
}

impl Media {
    fn longest(&self) -> u32 {
        self.size.0.max(self.size.1)
    }

    pub(super) fn show(&mut self, width: f32, height: f32, scale: f32) {
        if !self.extent.scales {
            return;
        }
        let longest = self.longest();
        let share = (width / self.size.0 as f32).max(height / self.size.1 as f32) * scale;
        let edge = (share * longest as f32 - 0.01).ceil() as u32;
        self.extent.show(if edge == 0 { longest } else { edge.min(longest) }, longest);
    }

    fn edge(&self) -> u32 {
        let extent = &self.extent;
        if !extent.scales || extent.whole || self.softens || extent.edge == 0 { self.longest() } else { extent.edge }
    }

    pub(super) fn is_coarse(&self) -> bool {
        self.extent.scales && self.extent.asked < self.edge()
    }
}

impl Store {
    pub(super) fn ask(&mut self, index: u32, tick: i64) {
        let generation = self.generation;
        let media = &mut self.items[index as usize];
        let edge = media.edge();
        media.wanted = Some(tick);
        media.extent.asked = edge;
        submit(Job::Frame(media.request(generation, index), media.handle, tick, edge, media.softens));
    }
}

#[cfg(test)]
mod tests {
    use super::super::{
        POOL, STORE, TICK, loom_image_keep, loom_image_paint, loom_image_width, open_path, pattern, reset, retire_idle, soft, still,
        tests::{exclusive, fixture, wait_until},
    };
    use super::*;
    use crate::desktop::stage::{self, rect};

    fn media<T>(id: u32, f: impl FnOnce(&mut Media) -> T) -> T {
        STORE.with_borrow_mut(|s| f(&mut s.items[id as usize - 1]))
    }

    fn held(id: u32) -> Option<(u32, u32)> {
        media(id, |media| media.pixels.as_ref().map(|pixels| (pixels.width, pixels.height)))
    }

    fn paint(id: u32, tick: i64, sides: &[f32], scale: f32) -> bool {
        stage::begin(rect(0., 0., 800., 600.), scale);
        for &side in sides {
            loom_image_paint(id, tick as f64 * TICK, 0., 0., side, side, 0., 0., side, side, 0., 0., 0., 0., 0, 1., 1.);
        }
        let asks = media(id, |media| media.wanted.is_some());
        stage::end();
        STORE.with_borrow_mut(retire_idle);
        asks
    }

    fn shown(id: u32, tick: i64, sides: &[f32], scale: f32) -> Option<(u32, u32)> {
        if paint(id, tick, sides, scale) {
            wait_until(|| media(id, |media| media.wanted.is_none()));
        }
        held(id)
    }

    fn sticker(name: &str) -> u32 {
        reset();
        let id = open_path(&fixture(name));
        wait_until(|| loom_image_width(id) > 0);
        id
    }

    fn finish() {
        wait_until(|| POOL.done.lock().unwrap().0 == 0);
        reset();
        stage::reset();
    }

    #[test]
    fn a_playing_sticker_renders_only_the_pixels_that_are_shown() {
        let _guard = exclusive();
        let id = sticker("plane.tgs");
        let mut rendered = 0;
        for tick in 0..50 {
            assert!(paint(id, tick, &[76.], 2.));
            wait_until(|| media(id, |media| media.wanted.is_none()));
            let (width, height) = held(id).unwrap();
            rendered += width * height;
        }
        assert_eq!(rendered, 50 * 152 * 152);
        assert_eq!(super::super::cpu_bytes(), 152 * 152 * 4);
        assert_eq!((loom_image_width(id), super::super::loom_image_height(id)), (512, 512));
        assert_eq!(shown(id, 50, &[76.], 1.25), Some((152, 152)));
        assert_eq!(shown(id, 51, &[600.], 2.), Some((512, 512)));
        finish();
    }

    #[test]
    fn a_growing_paused_sticker_is_rendered_only_once_more() {
        let _guard = exclusive();
        let id = sticker("plane.tgs");
        assert_eq!(shown(id, 3, &[40.], 2.), Some((80, 80)));
        for _ in 0..3 * SPAN {
            assert!(!paint(id, 3, &[40.], 2.));
        }
        assert_eq!(shown(id, 3, &[41.], 2.), Some((512, 512)));
        for step in 0..120 {
            assert!(!paint(id, 3, &[41. + step as f32], 2.));
        }
        for _ in 0..3 * SPAN {
            assert!(!paint(id, 3, &[40.], 2.));
        }
        assert_eq!(held(id), Some((512, 512)));
        assert_eq!(shown(id, 4, &[40.], 2.), Some((80, 80)));
        finish();
    }

    #[test]
    fn a_playing_sticker_that_changes_its_size_renders_each_frame_once() {
        let _guard = exclusive();
        let id = sticker("plane.tgs");
        assert_eq!(shown(id, 0, &[40.], 2.), Some((80, 80)));
        for tick in 1..50 {
            let side = 40. + tick as f32;
            assert!(paint(id, tick, &[side], 2.));
            wait_until(|| media(id, |media| media.wanted.is_none()));
            assert_eq!(held(id), Some((512, 512)));
            assert!(!paint(id, tick, &[side], 2.));
        }
        let widths: Vec<_> = (0..50).map(|tick| shown(id, tick, &[89. - tick as f32], 2.).unwrap().0).collect();
        assert!(widths.is_sorted_by(|a, b| a >= b));
        assert!(widths[2 * SPAN as usize] <= 178 && widths[49] <= 178 - SPAN as u32);
        finish();
    }

    #[test]
    fn a_sticker_shown_twice_keeps_the_larger_size() {
        let _guard = exclusive();
        let id = sticker("plane.tgs");
        for sides in [[20., 76.], [76., 20.]] {
            for tick in 0..2 * i64::from(SPAN) {
                shown(id, tick, &sides, 2.);
                shown(id, tick, &sides, 2.);
            }
            for tick in 0..2 * i64::from(SPAN) {
                assert_eq!(shown(id, tick, &sides, 2.), Some((152, 152)));
                assert!(!paint(id, tick, &sides[..1], 2.));
                assert!(!paint(id, tick, &sides[1..], 2.));
            }
        }
        finish();
    }

    #[test]
    fn a_kept_sticker_is_not_rendered_again_when_its_row_is_painted() {
        let _guard = exclusive();
        let id = sticker("plane.tgs");
        assert_eq!(shown(id, 3, &[76.], 2.), Some((152, 152)));
        for _ in 0..3 * SPAN {
            assert_ne!(loom_image_keep(id), 0);
            STORE.with_borrow_mut(retire_idle);
        }
        assert!(!paint(id, 3, &[76.], 2.));
        finish();
    }

    #[test]
    fn reading_blurring_and_tiling_a_sticker_use_its_whole_size() {
        let _guard = exclusive();
        let mut pixels = vec![0; 512 * 512 * 4];
        let mut read = |id| still::loom_image_read(id, pixels.as_mut_slice().into());
        let mut blur = |id| soft::loom_image_blur(id, 0., 0., 0., 40., 40., 0., 0., 40., 40., 0., 0., 40., 40., 0., 0., 0., 0., 4., 0, 1.);
        let mut tile = |id| pattern::loom_pattern_paint(id, 1, false, 0., 0., 40., 40., 0., 0., 40., 40., 1, 0., 0., 0., 0., 1.);
        for (uses, reads) in [(&mut read as &mut dyn FnMut(u32) -> bool, true), (&mut blur, false), (&mut tile, false)] {
            let id = sticker("plane.tgs");
            assert_eq!(shown(id, 0, &[40.], 2.), Some((80, 80)));
            let drawn = uses(id);
            assert!(!reads || !drawn);
            wait_until(|| media(id, |media| media.wanted.is_none()));
            assert_eq!(held(id), Some((512, 512)));
            assert!(media(id, |media| media.soft.is_empty() && media.texture.is_none()));
            assert!(uses(id));
            assert_eq!(shown(id, 1, &[40.], 2.), Some((512, 512)));
        }
        finish();
    }

    #[test]
    fn other_pictures_keep_their_size() {
        let _guard = exclusive();
        for name in ["sample.gif", "sample.png"] {
            let id = sticker(name);
            assert_eq!(shown(id, 0, &[8.], 1.), Some((64, 48)));
            assert!(!paint(id, 0, &[64.], 2.));
        }
        finish();
    }
}
