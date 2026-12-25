use super::{panes, window};
use gpui::{
    AnyWindowHandle, App, Bounds, DisplayId, Pixels, Point, Size, TitlebarOptions, Window, WindowBounds, WindowKind,
    point,
    popup::{PopupAnchor, PopupConstraintAdjustment, PopupGravity, PopupOptions},
    px, size,
};
use safer_ffi::prelude::*;
use std::{
    cell::{Cell, RefCell},
    collections::HashMap,
    time::{Duration, Instant},
};

const PATIENCE: Duration = Duration::from_secs(1);
const GRIP: f32 = 80.;
const LEAST: f32 = 100.;
const MOST: f32 = 8192.;

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct LoomWindowPlace {
    pub state: u32,
    pub x: f32,
    pub y: f32,
    pub width: f32,
    pub height: f32,
}

#[derive(Clone, Copy, Default)]
struct Start {
    place: Option<LoomWindowPlace>,
    minimum: Option<Size<Pixels>>,
    buttons: Option<Point<Pixels>>,
    floats: bool,
}

#[derive(Default)]
pub struct Kept {
    last: Option<LoomWindowPlace>,
    corner: Option<Point<Pixels>>,
    turning: Option<(bool, Instant)>,
}

thread_local! {
    static CHANGED: Cell<Option<extern "C" fn(LoomWindowPlace)>> = const { Cell::new(None) };
    static MOVED: Cell<Option<extern "C" fn(f32, f32)>> = const { Cell::new(None) };
    static STARTS: RefCell<HashMap<u32, Start>> = RefCell::default();
    static MOVES: RefCell<HashMap<u32, LoomWindowPlace>> = RefCell::default();
    static LAST: Cell<Option<LoomWindowPlace>> = const { Cell::new(None) };
    static CORNER: Cell<Option<Point<Pixels>>> = const { Cell::new(None) };
    static TURNING: Cell<Option<(bool, Instant)>> = const { Cell::new(None) };
}

pub fn swap(kept: &mut Kept) {
    kept.last = LAST.replace(kept.last);
    kept.corner = CORNER.replace(kept.corner);
    kept.turning = TURNING.replace(kept.turning);
}

impl LoomWindowPlace {
    fn of(bounds: WindowBounds) -> Self {
        let state = match bounds {
            WindowBounds::Windowed(_) => 0,
            WindowBounds::Maximized(_) => 1,
            WindowBounds::Fullscreen(_) => 2,
        };
        let Bounds { origin, size } = bounds.get_bounds();
        Self { state, x: origin.x.into(), y: origin.y.into(), width: size.width.into(), height: size.height.into() }
    }

    fn frame(self) -> Option<Bounds<Pixels>> {
        let numbers = [self.x, self.y, self.width, self.height];
        (numbers.into_iter().all(f32::is_finite) && self.width > 0. && self.height > 0.)
            .then(|| Bounds::new(point(px(self.x), px(self.y)), size(px(self.width.min(MOST)), px(self.height.min(MOST)))))
    }
}

pub fn extent(width: f32, height: f32) -> Size<Pixels> {
    size(px(width.clamp(LEAST, MOST)), px(height.clamp(LEAST, MOST)))
}

fn reachable(frame: Bounds<Pixels>, screens: &[Bounds<Pixels>]) -> bool {
    let grip = px(GRIP);
    screens.iter().any(|screen| {
        let shared = frame.intersect(screen);
        shared.size.width >= grip && shared.size.height >= grip && frame.origin.y >= screen.origin.y
    })
}

fn settled(frame: Bounds<Pixels>, screens: &[Bounds<Pixels>]) -> Bounds<Pixels> {
    match screens.first() {
        Some(screen) if !reachable(frame, screens) => Bounds::centered_at(screen.center(), frame.size.min(&screen.size)),
        _ => frame,
    }
}

fn holder(frame: Bounds<Pixels>, screens: &[(DisplayId, Bounds<Pixels>)]) -> Option<DisplayId> {
    let shared = screens.iter().map(|(id, screen)| {
        let size = frame.intersect(screen).size;
        (*id, f32::from(size.width) * f32::from(size.height))
    });
    shared.filter(|(_, area)| *area > 0.).reduce(|most, next| if next.1 > most.1 { next } else { most }).map(|(id, _)| id)
}

pub fn title_bar(id: u32, title: String) -> TitlebarOptions {
    let buttons = STARTS.with_borrow(|starts| starts.get(&id).and_then(|start| start.buttons));
    TitlebarOptions { title: Some(title.into()), appears_transparent: buttons.is_some(), traffic_light_position: buttons }
}

fn anchored(frame: Bounds<Pixels>, parent: AnyWindowHandle, origin: Point<Pixels>) -> WindowKind {
    WindowKind::AnchoredPopup(PopupOptions {
        parent,
        anchor_rect: Bounds::new(frame.origin - origin, size(px(1.), px(1.))),
        anchor: PopupAnchor::TopLeft,
        gravity: PopupGravity::BottomRight,
        constraint_adjustment: PopupConstraintAdjustment::empty(),
        offset: point(px(0.), px(0.)),
        grab: false,
    })
}

#[cfg(target_os = "linux")]
fn is_wayland(window: &Window) -> bool {
    use raw_window_handle::{HasWindowHandle, RawWindowHandle};
    HasWindowHandle::window_handle(window).is_ok_and(|handle| matches!(handle.as_raw(), RawWindowHandle::Wayland(_)))
}

#[cfg(not(target_os = "linux"))]
fn is_wayland(_: &Window) -> bool {
    false
}

pub fn floating(id: u32, cx: &mut App) -> Option<(Bounds<Pixels>, WindowKind)> {
    let start = STARTS.with_borrow_mut(|starts| if starts.get(&id)?.floats { starts.remove(&id) } else { None })?;
    let place = start.place.unwrap_or_default();
    let frame = LoomWindowPlace { width: place.width.max(1.), height: place.height.max(1.), ..place }.frame()?;
    let parent = panes::front(cx, |window| (window.window_handle(), window.bounds().origin, is_wayland(window)));
    Some(match parent {
        Some((parent, origin, true)) => (frame, anchored(frame, parent, origin)),
        _ => (frame, WindowKind::PopUp),
    })
}

pub fn opening(id: u32, extent: Size<Pixels>, near: Option<DisplayId>, cx: &App) -> (WindowBounds, Option<Size<Pixels>>, Option<DisplayId>) {
    let start = STARTS.with_borrow_mut(|starts| starts.remove(&id)).unwrap_or_default();
    let least = start.minimum.unwrap_or_default();
    let saved = start.place.and_then(|place| Some((place.state, place.frame()?)));
    let Some((state, mut frame)) = saved else {
        return (WindowBounds::Windowed(Bounds::centered(near, extent.max(&least), cx)), start.minimum, near);
    };
    frame.size = frame.size.max(&least).max(&size(px(LEAST), px(LEAST)));
    let screens: Vec<_> = cx.primary_display().into_iter().chain(cx.displays()).map(|display| (display.id(), display.bounds())).collect();
    let frame = settled(frame, &screens.iter().map(|(_, screen)| *screen).collect::<Vec<_>>());
    let display = if cfg!(target_os = "windows") { holder(frame, &screens) } else { None };
    let bounds = match state {
        1 => WindowBounds::Maximized(frame),
        2 => WindowBounds::Fullscreen(frame),
        _ => WindowBounds::Windowed(frame),
    };
    (bounds, start.minimum, display)
}

#[cfg(target_os = "linux")]
pub fn on_screen(frame: Bounds<Pixels>, cx: &App) -> Bounds<Pixels> {
    let screens: Vec<_> = cx.primary_display().into_iter().chain(cx.displays()).map(|display| display.bounds()).collect();
    settled(frame, &screens)
}

pub fn move_asked(cx: &mut App) {
    let moves = MOVES.take();
    if moves.is_empty() {
        return;
    }
    panes::each_open(cx, |id, window| {
        let Some(place) = moves.get(&id) else { return };
        let Some(mut frame) = place.frame() else { return };
        frame.size = frame.size + window.bounds().size - window.viewport_size();
        window.set_bounds(frame, None);
    });
}

pub fn report(window: &Window) {
    if TURNING.get().is_some_and(|(wanted, _)| wanted == window.is_fullscreen()) {
        TURNING.set(None);
    }
    if super::stay::hides_current() {
        return;
    }
    let corner = window.bounds().origin;
    if let Some(moved) = MOVED.get()
        && CORNER.replace(Some(corner)) != Some(corner)
    {
        moved(corner.x.into(), corner.y.into());
    }
    let Some(changed) = CHANGED.get() else { return };
    let place = LoomWindowPlace::of(window.window_bounds());
    if LAST.replace(Some(place)) != Some(place) {
        changed(place);
    }
}

#[cfg(all(test, feature = "capture"))]
pub fn forget() {
    CHANGED.set(None);
    LAST.set(None);
    MOVED.set(None);
    CORNER.set(None);
}

pub fn turn(window: &Window, asked: Option<bool>) {
    let coming = TURNING.get().filter(|(_, since)| since.elapsed() < PATIENCE).map(|(wanted, _)| wanted);
    let current = coming.unwrap_or(window.is_fullscreen());
    let wanted = asked.unwrap_or(!current);
    if wanted != current {
        TURNING.set(Some((wanted, Instant::now())));
        window.toggle_fullscreen();
    }
}

#[ffi_export]
pub fn loom_host_on_place(changed: extern "C" fn(LoomWindowPlace)) {
    CHANGED.set(Some(changed));
}

#[ffi_export]
pub fn loom_host_on_corner(moved: extern "C" fn(f32, f32)) {
    MOVED.set(Some(moved));
}

#[ffi_export]
pub fn loom_host_place_window(id: u32, place: LoomWindowPlace) {
    if !panes::is_open(id) {
        STARTS.with_borrow_mut(|starts| starts.entry(id).or_default().place = Some(place));
    }
}

#[ffi_export]
pub fn loom_host_float_window(id: u32) {
    if !panes::is_open(id) {
        STARTS.with_borrow_mut(|starts| starts.entry(id).or_default().floats = true);
    }
}

#[ffi_export]
pub fn loom_host_reframe_window(id: u32, place: LoomWindowPlace) {
    if panes::is_open(id) {
        MOVES.with_borrow_mut(|moves| moves.insert(id, place));
        window::loom_host_signal();
    } else {
        loom_host_place_window(id, place);
    }
}

#[ffi_export]
pub fn loom_host_limit_window(id: u32, width: f32, height: f32) {
    if !panes::is_open(id) && width.is_finite() && height.is_finite() {
        STARTS.with_borrow_mut(|starts| starts.entry(id).or_default().minimum = Some(extent(width, height)));
    }
}

#[ffi_export]
pub fn loom_host_cover_title_bar(id: u32, x: f32, y: f32) {
    if !panes::is_open(id) && x.is_finite() && y.is_finite() {
        STARTS.with_borrow_mut(|starts| starts.entry(id).or_default().buttons = Some(point(px(x), px(y))));
    }
}

#[ffi_export]
pub fn loom_host_move_window(clicks: u32) {
    window::ask_move(clicks);
}

#[ffi_export]
pub fn loom_host_full_screen(wanted: u32) {
    window::ask_full_screen(match wanted {
        0 => Some(false),
        1 => Some(true),
        _ => None,
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use gpui::{AppContext, TestAppContext};

    fn bounds(x: f32, y: f32, width: f32, height: f32) -> Bounds<Pixels> {
        Bounds::new(point(px(x), px(y)), size(px(width), px(height)))
    }

    #[test]
    fn a_window_off_every_screen_comes_back() {
        let screens = [bounds(0., 0., 1000., 800.), bounds(1000., 0., 1000., 800.)];
        let kept = [bounds(1200., 100., 400., 300.), bounds(-300., 100., 400., 300.), bounds(1900., 700., 400., 300.)];
        for frame in kept {
            assert_eq!(settled(frame, &screens), frame);
        }
        for frame in [bounds(2500., 100., 400., 300.), bounds(-390., 100., 400., 300.), bounds(100., -50., 400., 300.)] {
            assert_eq!(settled(frame, &screens), bounds(300., 250., 400., 300.));
        }
        assert_eq!(settled(bounds(5000., 0., 3000., 300.), &screens), bounds(0., 250., 1000., 300.));
        assert_eq!(settled(bounds(5000., 0., 300., 300.), &[]), bounds(5000., 0., 300., 300.));
    }

    #[test]
    fn a_window_belongs_to_the_screen_that_holds_most_of_it() {
        let [main, side] = [DisplayId::new(1), DisplayId::new(2)];
        let screens = [(main, bounds(0., 0., 1920., 1080.)), (side, bounds(-1080., -509., 1080., 1920.))];
        assert_eq!(holder(bounds(100., 100., 500., 400.), &screens), Some(main));
        assert_eq!(holder(bounds(-790., 227., 500., 400.), &screens), Some(side));
        assert_eq!(holder(bounds(-300., 100., 500., 400.), &screens), Some(side));
        assert_eq!(holder(bounds(-250., 100., 500., 400.), &screens), Some(main));
        assert_eq!(holder(bounds(5000., 100., 500., 400.), &screens), None);
    }

    #[test]
    fn a_window_covers_its_title_bar_only_when_asked() {
        assert!(!title_bar(91, "Loom".into()).appears_transparent);
        loom_host_cover_title_bar(91, 19., 18.);
        loom_host_cover_title_bar(92, f32::NAN, 18.);
        let bar = title_bar(91, "Loom".into());
        assert_eq!((bar.title.as_deref(), bar.appears_transparent, bar.traffic_light_position), (Some("Loom"), true, Some(point(px(19.), px(18.)))));
        assert!(!title_bar(92, "Loom".into()).appears_transparent);
    }

    #[test]
    fn a_start_is_used_once_and_keeps_the_minimum() {
        TestAppContext::single().update(|cx| {
            loom_host_place_window(90, LoomWindowPlace { state: 1, x: 10., y: 20., width: 300., height: 200. });
            loom_host_limit_window(90, 320., 150.);
            let (first, least, _) = opening(90, extent(500., 400.), None, cx);
            assert_eq!(first, WindowBounds::Maximized(bounds(10., 20., 320., 200.)));
            assert_eq!(least, Some(extent(320., 150.)));
            let (second, least, _) = opening(90, extent(500., 400.), None, cx);
            assert_eq!((second.get_bounds().size, least), (extent(500., 400.), None));
            loom_host_place_window(90, LoomWindowPlace { state: 0, x: f32::NAN, y: 0., width: 300., height: 200. });
            assert_eq!(opening(90, extent(500., 400.), None, cx).0, second);
        });
    }

    #[test]
    fn a_floating_window_keeps_its_small_frame_and_never_takes_the_focus() {
        TestAppContext::single().update(|cx| {
            loom_host_place_window(91, LoomWindowPlace { state: 0, x: -5., y: 20., width: 60., height: 24. });
            assert!(floating(91, cx).is_none());
            loom_host_float_window(91);
            assert_eq!(floating(91, cx), Some((bounds(-5., 20., 60., 24.), WindowKind::PopUp)));
            assert!(floating(91, cx).is_none());
        });
    }

    #[test]
    fn a_floating_window_without_a_size_still_floats() {
        TestAppContext::single().update(|cx| {
            for (id, width) in [(92, 0.), (93, f32::NAN)] {
                loom_host_place_window(id, LoomWindowPlace { state: 0, x: 30., y: 20., width, height: 0. });
                loom_host_float_window(id);
                assert_eq!(floating(id, cx), Some((bounds(30., 20., 1., 1.), WindowKind::PopUp)));
            }
        });
    }

    #[test]
    fn a_floating_window_is_anchored_to_its_parent() {
        let mut cx = TestAppContext::single();
        let window = cx.add_window(|_, _| gpui::Empty);
        let WindowKind::AnchoredPopup(options) = anchored(bounds(130., 70., 60., 24.), window.into(), point(px(100.), px(50.))) else { panic!("not anchored") };
        assert_eq!(options.anchor_rect.origin, point(px(30.), px(20.)));
        assert!(!options.grab);
    }

    #[test]
    fn the_corner_of_a_window_is_told_apart_from_the_place_it_returns_to() {
        thread_local! {
            static CORNERS: RefCell<Vec<(f32, f32)>> = RefCell::default();
            static PLACES: RefCell<Vec<(u32, f32, f32)>> = RefCell::default();
        }
        extern "C" fn moved(x: f32, y: f32) {
            CORNERS.with_borrow_mut(|corners| corners.push((x, y)));
        }
        extern "C" fn changed(place: LoomWindowPlace) {
            PLACES.with_borrow_mut(|places| places.push((place.state, place.x, place.y)));
        }
        LAST.set(None);
        CORNER.set(None);
        MOVED.set(Some(moved));
        let mut cx = TestAppContext::single();
        let window = cx.add_window(|_, _| gpui::Empty);
        cx.update_window(window.into(), |_, window, _| {
            window.set_bounds(bounds(30., -400., 400., 300.), None);
            report(window);
            report(window);
            CHANGED.set(Some(changed));
            window.set_bounds(bounds(1920., -400., 400., 300.), None);
            window.toggle_fullscreen();
            report(window);
            window.toggle_fullscreen();
            report(window);
        })
        .unwrap();
        CHANGED.set(None);
        MOVED.set(None);
        LAST.set(None);
        CORNER.set(None);
        assert_eq!(CORNERS.take(), [(30., -400.), (1920., -400.)]);
        assert_eq!(PLACES.take(), [(2, 1920., -400.), (0, 1920., -400.)]);
    }

    #[test]
    fn full_screen_turns_once_for_repeated_requests() {
        thread_local! {
            static GOT: RefCell<Vec<u32>> = RefCell::default();
        }
        extern "C" fn changed(place: LoomWindowPlace) {
            GOT.with_borrow_mut(|got| got.push(place.state));
        }
        TURNING.set(None);
        LAST.set(None);
        CHANGED.set(Some(changed));
        let mut cx = TestAppContext::single();
        let window = cx.add_window(|_, _| gpui::Empty);
        cx.update_window(window.into(), |_, window, _| {
            report(window);
            turn(window, Some(false));
            assert!(!window.is_fullscreen());
            turn(window, Some(true));
            turn(window, Some(true));
            assert!(window.is_fullscreen());
            report(window);
            report(window);
            turn(window, None);
            assert!(!window.is_fullscreen());
            report(window);
        })
        .unwrap();
        CHANGED.set(None);
        LAST.set(None);
        assert_eq!(GOT.take(), [0, 2, 0]);
    }
}
