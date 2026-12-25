use super::*;
use crate::desktop::{media::tests::exclusive, stage::*};
use gpui::{AnyWindowHandle, RequestFrameOptions, TestAppContext, TestBackgroundExecutorExt as _};

const EVERY: f64 = 0.04;
const COLORS: [u32; 5] = [0xff3b30ff, 0x34c759cc, 0x007affff, 0xffcc0066, 0xffffff33];

#[derive(Clone, Copy, Debug, PartialEq)]
enum Content {
    Bare,
    Two,
    Cut,
    Round,
    RoundCut,
    Faded,
    Grouped,
    Blurred,
    Mixed,
    Behind,
    Covered,
    Apart,
    Cast,
    Other,
    Offbeat,
    Gone,
}

thread_local! {
    static CONTENT: Cell<Content> = const { Cell::new(Content::Bare) };
    static STAGED: Cell<u32> = const { Cell::new(0) };
    static PLAYED: Cell<bool> = const { Cell::new(false) };
    static LAST: Cell<f64> = const { Cell::new(0.) };
}

fn block(x: f32, y: f32, w: f32, h: f32, color: u32) {
    loom_quad(x, y, w, h, 6., 6., 6., 6., color, 0., 0);
}

fn wheel(x: f32, y: f32, time: f64, every: f64, colors: &[u32]) {
    let ring = [colors, colors].concat();
    let turn = (time / every).floor().rem_euclid(colors.len() as f64) as usize;
    for first in 0..colors.len() {
        loom_path_begin();
        loom_path_move(x + 7. * first as f32, y);
        loom_path_line(x + 7. * first as f32 + 3., y + 14.);
        PLAYED.set(PLAYED.get() & loom_path_cycle(ring[first..][..colors.len()].into(), time, every));
        loom_path_stroke(ring[first + turn], 3.3, 1, 1);
    }
}

extern "C" fn draw(_: f32, _: f32, _: f32, time: f64) {
    STAGED.set(STAGED.get() + 1);
    PLAYED.set(true);
    LAST.set(time);
    let content = CONTENT.get();
    loom_quad(0., 0., 120., 90., 0., 0., 0., 0., 0x1c2733ff, 0., 0);
    block(4., 4., 60., 40., 0x3390ecff);
    let ring = |x, y| wheel(x, y, time, EVERY, &COLORS);
    match content {
        Content::Bare => ring(10., 10.),
        Content::Two => {
            ring(10., 10.);
            (0..20).for_each(|at| block(5. * at as f32, 50., 4., 8., 0xffffff80));
            wheel(30.4, 60.3, time, 0.07, &COLORS[..3]);
        }
        Content::Cut => {
            loom_clip_push(12., 12., 20., 7.5);
            ring(10., 10.);
            loom_clip_pop();
        }
        Content::Round | Content::RoundCut => {
            loom_round_begin();
            ring(10., 10.);
            let (x, y, radius) = if content == Content::Round { (-10., -10., 4.) } else { (8., 8., 12.) };
            loom_round_end(x, y, 80., 50., radius, radius, radius, radius, false);
        }
        Content::Faded => {
            assert!(loom_fade_begin());
            block(4., 4., 60., 40., 0x208020ff);
            ring(10., 10.);
            loom_fade_end(0.4);
        }
        Content::Grouped => {
            if loom_group_begin(0., 0., 80., 60., true) {
                ring(10., 10.);
                loom_group_end(1, 0.5);
            }
        }
        Content::Blurred => {
            loom_blur_begin();
            ring(10., 10.);
            assert!(!PLAYED.get());
            assert!(loom_blur_end(3.));
        }
        Content::Mixed => {
            assert!(loom_fade_begin());
            ring(10., 10.);
            assert!(loom_mix_end(1, false, 1.));
        }
        Content::Behind => {
            ring(10., 10.);
            loom_blend(1, false);
            block(20., 4., 30., 30., 0xff8080ff);
        }
        Content::Covered => {
            ring(10., 10.);
            loom_path_stroke(0xffffffff, 1., 1, 1);
            block(20., 12., 30., 30., 0xffffff90);
        }
        Content::Apart => {
            loom_fade_begin();
            block(4., 4., 30., 40., 0x208020ff);
            block(24., 4., 30., 40., 0x802020ff);
            loom_fade_end(0.4);
            ring(10., 10.);
            loom_fade_begin();
            block(30., 14., 30., 40., 0x208020ff);
            block(24., 24., 30., 40., 0x802020ff);
            loom_fade_end(0.7);
        }
        Content::Cast => {
            ring(10., 10.);
            loom_shadow(30., 20., 50., 40., 6., 6., 6., 6., 0., 2., 12., 0., false, 0x000000a0);
            loom_quad(30., 20., 50., 40., 6., 6., 6., 6., 0xffffffff, 0., 0);
            ring(40., 30.);
        }
        Content::Other => wheel(10., 10., time, EVERY, &[0x00ff00ff, 0x0000ffff, 0xff0000ff]),
        Content::Offbeat => {
            loom_path_begin();
            loom_path_move(10., 10.);
            loom_path_line(30., 30.);
            PLAYED.set(loom_path_cycle(COLORS.as_slice().into(), time, EVERY));
            let turn = (time / EVERY).floor().rem_euclid(COLORS.len() as f64) as usize;
            loom_path_stroke(COLORS[turn] & 0xffffff00 | 0x40, 3.3, 1, 1);
        }
        Content::Gone => {}
    }
    if !PLAYED.get() {
        let every = if content == Content::Two { 0.01 } else { EVERY };
        loom_host_wake((time / every).floor() * every + every - time);
    }
    block(70., 4., 20., 20., 0xffffff30);
}

extern "C" fn tick() -> f64 {
    TEST_TIME.get().unwrap_or_default()
}

extern "C" fn mouse(_: u32, _: f32, _: f32, _: u32, _: u32, _: u32) {}
extern "C" fn scroll(_: f32, _: f32, _: f32, _: f32, _: bool) {}
extern "C" fn key(_: u32, _: u32, _: u32) {}

struct Stand {
    cx: TestAppContext,
    window: AnyWindowHandle,
}

impl Stand {
    fn new(content: Content, scale: f32) -> Self {
        forget();
        surface::recycle();
        TEST_TIME.set(Some(10.));
        CONTENT.set(content);
        install_hooks(draw, mouse, scroll, key);
        let cx = TestAppContext::builder().with_text_system(gpui_platform::current_text_system()).with_renderer_factory(gpui_platform::current_headless_renderer).build();
        let window: AnyWindowHandle = cx.open_headless_window(size(px(120.), px(90.)), screen).unwrap().into();
        cx.platform().window(window).unwrap().simulate_scale_factor_change(scale);
        let mut stand = Self { cx, window };
        stand.repaint();
        stand
    }

    fn pixels(&mut self) -> Vec<u8> {
        self.cx.update_window(self.window, |_, window, _| window.render_to_image().unwrap().into_bytes()).unwrap()
    }

    fn repaint(&mut self) {
        self.cx.update_window(self.window, |_, window, cx| {
            window.refresh();
            window.draw(cx).clear(cx);
        }).unwrap();
    }

    fn tick(&mut self, options: RequestFrameOptions) {
        self.cx.platform().window(self.window).unwrap().simulate_frame_request(options);
        self.cx.run_until_parked();
    }

    fn pass(&mut self, time: f64) {
        let before = TEST_TIME.replace(Some(time)).unwrap();
        self.cx.executor().advance_clock(Duration::from_secs_f64(time - before + 0.002));
        self.cx.run_until_parked();
        self.tick(RequestFrameOptions::default());
    }

    fn painted(&self) -> (u32, u32) {
        (STAGED.get(), surface::snapshot().frames)
    }
}

impl Drop for Stand {
    fn drop(&mut self) {
        TEST_TIME.set(None);
        forget();
        surface::recycle();
    }
}

fn fresh(content: Content, scale: f32, time: f64) -> Vec<u8> {
    let mut stand = Stand::new(content, scale);
    TEST_TIME.set(Some(time));
    stand.repaint();
    stand.pixels()
}

const PLAYING: [Content; 9] = [Content::Bare, Content::Two, Content::Cut, Content::Round, Content::Covered, Content::Apart, Content::Cast, Content::Other, Content::Behind];
const STAGING_AGAIN: [Content; 6] = [Content::RoundCut, Content::Faded, Content::Grouped, Content::Blurred, Content::Mixed, Content::Offbeat];

fn moment(step: u32) -> f64 {
    10.001 + f64::from(step) * EVERY
}

#[test]
fn a_step_shows_what_a_whole_frame_shows() {
    let _guard = exclusive();
    for scale in [1., 2.] {
        for content in PLAYING.into_iter().chain(STAGING_AGAIN) {
            let whole: Vec<_> = (1..=7).map(|step| fresh(content, scale, moment(step))).collect();
            assert!(whole.windows(2).all(|pair| pair[0] != pair[1]), "{content:?} turns");
            let mut stand = Stand::new(content, scale);
            let before = stand.painted();
            for (step, whole) in (1..).zip(&whole) {
                stand.pass(moment(step));
                assert!(stand.pixels() == *whole, "{content:?} at {scale}, step {step}");
            }
            let after = stand.painted();
            let staged = if STAGING_AGAIN.contains(&content) || content == Content::Behind && !glass::loom_glass_supported() { 7..=16 } else { 0..=0 };
            assert!(staged.contains(&(after.0 - before.0)), "{content:?} staged {} times", after.0 - before.0);
            assert!((7..=8).contains(&(after.1 - before.1)), "{content:?} painted {} times", after.1 - before.1);
        }
    }
}

#[test]
fn a_late_step_shows_the_turn_of_its_time() {
    let _guard = exclusive();
    let late = [1, 2, 9, 10, 33, 2000, 2001];
    let whole = late.map(|step| fresh(Content::Two, 1., moment(step)));
    let mut stand = Stand::new(Content::Two, 1.);
    let staged = stand.painted().0;
    for (step, whole) in late.into_iter().zip(whole) {
        stand.pass(moment(step));
        assert!(stand.pixels() == whole, "step {step}");
    }
    assert_eq!(stand.painted().0, staged);
}

#[test]
fn a_frame_between_two_steps_shows_the_turn_of_its_time() {
    let _guard = exclusive();
    let whole = fresh(Content::Two, 1., moment(1));
    let mut stand = Stand::new(Content::Two, 1.);
    stand.tick(RequestFrameOptions::default());
    TEST_TIME.set(Some(moment(1)));
    let staged = stand.painted().0;
    loom_host_redraw();
    stand.cx.update_window(stand.window, |_, window, cx| settle(window, cx)).unwrap();
    stand.tick(RequestFrameOptions { bypass_inactive_throttling: true, ..Default::default() });
    assert!(stand.painted().0 > staged);
    assert!(stand.pixels() == whole);
}

#[test]
fn a_step_is_shown_with_the_first_frame_of_its_turn() {
    let _guard = exclusive();
    let turn = |time: f64| (time / EVERY).floor();
    let mut stand = Stand::new(Content::Bare, 1.);
    TICK.set(Some(tick));
    let mut before = (turn(10.), stand.painted());
    for frame in 1..=240 {
        let time = 10. + f64::from(frame) / 120.;
        TEST_TIME.set(Some(time));
        stand.cx.update_window(stand.window, |_, window, cx| {
            STAGING.set(false);
            advance(window, cx);
            if NEXT.with_borrow(Option::is_some) {
                window.draw(cx).clear(cx);
            }
        }).unwrap();
        let after = (turn(time), stand.painted());
        let steps = after.1.1 - before.1.1;
        assert_eq!((after.1.0 - before.1.0, steps), (0, u32::from(after.0 != before.0)), "at {time}");
        before = after;
    }
}

#[test]
fn a_window_where_nothing_turns_draws_nothing() {
    let _guard = exclusive();
    let mut stand = Stand::new(Content::Gone, 1.);
    stand.pass(moment(1));
    let still = stand.painted();
    (2..=60).for_each(|step| stand.pass(moment(step)));
    assert_eq!(stand.painted(), still);
}

#[test]
fn a_changed_or_removed_wheel_leaves_nothing_behind() {
    let _guard = exclusive();
    for next in [Content::Other, Content::Gone, Content::Two, Content::Faded] {
        let whole = fresh(next, 2., moment(4));
        let mut stand = Stand::new(Content::Bare, 2.);
        (1..=3).for_each(|step| stand.pass(moment(step)));
        CONTENT.set(next);
        loom_host_redraw();
        stand.cx.update_window(stand.window, |_, window, cx| settle(window, cx)).unwrap();
        stand.pass(moment(4));
        assert!(stand.pixels() == whole, "{next:?}");
        let painted = stand.painted();
        stand.pass(moment(30));
        assert_eq!(stand.painted() == painted, next == Content::Gone);
    }
}

#[test]
fn a_hidden_window_takes_no_steps() {
    let _guard = exclusive();
    let whole = fresh(Content::Two, 2., moment(26));
    let mut stand = Stand::new(Content::Two, 2.);
    (1..=2).for_each(|step| stand.pass(moment(step)));
    let platform = stand.cx.platform().window(stand.window).unwrap();
    platform.simulate_visibility_change(gpui::WindowVisibility::Hidden);
    stand.pass(moment(3));
    let hidden = stand.painted();
    (4..=25).for_each(|step| stand.pass(moment(step)));
    assert_eq!(stand.painted(), hidden, "a hidden window draws no steps");
    platform.simulate_visibility_change(gpui::WindowVisibility::Visible);
    stand.pass(moment(26));
    assert!(stand.pixels() == whole, "after it was hidden");
}

#[test]
fn a_new_device_and_a_new_size_paint_everything_again() {
    let _guard = exclusive();
    let whole = fresh(Content::Two, 2., moment(28));
    let mut stand = Stand::new(Content::Two, 2.);
    (1..=27).for_each(|step| stand.pass(moment(step)));
    let staged = stand.painted().0;
    TEST_TIME.set(Some(moment(28)));
    stand.cx.executor().advance_clock(Duration::from_secs_f64(EVERY));
    stand.cx.run_until_parked();
    stand.tick(RequestFrameOptions { force_render: true, ..Default::default() });
    assert_eq!(stand.painted().0, staged);
    assert!(stand.pixels() == whole, "with a new graphics device");
    stand.cx.platform().window(stand.window).unwrap().simulate_resize(size(px(140.), px(90.)));
    stand.pass(moment(29));
    assert_eq!(stand.painted().0, staged + 1, "a new size is a new frame");
}

#[test]
fn every_step_is_staged_while_a_screen_reader_listens() {
    let _guard = exclusive();
    let mut stand = Stand::new(Content::Bare, 1.);
    let before = stand.painted();
    gpui::VisualTestContext::from_window(stand.window, &stand.cx).simulate_accessibility_activation();
    stand.repaint();
    (1..=4).for_each(|step| stand.pass(moment(step)));
    assert!(stand.painted().0 - before.0 >= 5);
}
