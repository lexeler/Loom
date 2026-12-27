//! A game that asks for the pointer: when a click may lock it, what releases
//! it, which gestures reach the game while it is locked, and how the moves
//! gathered between two frames are handed over. This is `LoomPointerLockPolicy`
//! and `PointerLock.swift` without the window; the host supplies the lock
//! itself through `Capture`.

/// The kinds of window events the policy tells apart (`LoomEventKind`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EventKind {
    Moved,
    PrimaryDown,
    SecondaryDown,
    PrimaryDragged,
    SecondaryDragged,
    OtherDragged,
    Scroll,
    Magnify,
    Rotate,
    Swipe,
    SmartMagnify,
    KeyDown,
    KeyUp,
    Other,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CapturedPointerAction {
    Ignore,
    Release,
    Accumulate,
    ForwardGesture,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum GestureCaptureAction {
    None,
    Scroll,
    Swipe,
    Magnify,
    Rotate,
}

pub const ON_LOOK: u16 = 247;
pub const ESCAPE_KEY_CODE: u16 = 53;
/// The command bit of the modifiers a host passes with a key.
pub const COMMAND_BIT: u32 = 8;

/// The text shown while the pointer is locked: the one of the screen, else the
/// default, and nothing when it is empty.
pub fn resolved_capture_hint<'a>(screen_hint: Option<&'a str>, fallback: Option<&'a str>) -> Option<&'a str> {
    screen_hint.or(fallback).filter(|hint| !hint.is_empty())
}

pub struct BeginLock<'a> {
    pub look_handlers: bool,
    pub already_locked: bool,
    pub kind: EventKind,
    pub has_capture_hint: bool,
    pub has_disallowed_modifier: bool,
    pub same_window: bool,
    pub is_key_window: bool,
    pub app_active: &'a dyn Fn() -> bool,
    pub has_modal: &'a dyn Fn() -> bool,
    pub playback_active: bool,
    pub visible: &'a dyn Fn() -> bool,
    pub contains_point: &'a dyn Fn() -> bool,
}

/// Only a plain primary press on a game that listens to `onLook` locks. The
/// probes run in this order and stop at the first refusal.
pub fn can_begin_lock(c: &BeginLock) -> bool {
    c.look_handlers
        && !c.already_locked
        && c.kind == EventKind::PrimaryDown
        && c.has_capture_hint
        && !c.has_disallowed_modifier
        && c.same_window
        && c.is_key_window
        && (c.app_active)()
        && !(c.has_modal)()
        && c.playback_active
        && (c.visible)()
        && (c.contains_point)()
}

pub fn should_release_on_monitor(
    kind: EventKind,
    key_code: impl FnOnce() -> u16,
    has_command: bool,
    has_control: bool,
    same_window: bool,
) -> bool {
    match kind {
        EventKind::KeyDown => key_code() == ESCAPE_KEY_CODE || has_command,
        EventKind::SecondaryDown => true,
        EventKind::PrimaryDown => has_control || !same_window,
        _ => false,
    }
}

pub fn captured_pointer_action(kind: EventKind, has_valid_target: impl FnOnce() -> bool) -> CapturedPointerAction {
    match kind {
        EventKind::Moved | EventKind::PrimaryDragged | EventKind::SecondaryDragged | EventKind::OtherDragged => {
            if has_valid_target() {
                CapturedPointerAction::Accumulate
            } else {
                CapturedPointerAction::Release
            }
        }
        EventKind::Scroll | EventKind::Magnify | EventKind::Rotate | EventKind::Swipe => CapturedPointerAction::ForwardGesture,
        _ => CapturedPointerAction::Ignore,
    }
}

pub struct GestureProbes<'a> {
    pub contains_point: bool,
    pub has_scroll_handlers: bool,
    pub has_scroll_handler_at_point: &'a dyn Fn() -> bool,
    pub has_swipe_at_point: &'a dyn Fn() -> bool,
    pub has_pinch_handlers: bool,
    pub has_magnify_at_point: &'a dyn Fn() -> bool,
    pub has_rotate_at_point: &'a dyn Fn() -> bool,
}

pub fn gesture_capture_action(kind: EventKind, p: &GestureProbes) -> GestureCaptureAction {
    if !p.contains_point {
        return GestureCaptureAction::None;
    }
    route_gesture(
        kind,
        || p.has_scroll_handlers && (p.has_scroll_handler_at_point)(),
        || (p.has_swipe_at_point)(),
        || p.has_pinch_handlers && (p.has_magnify_at_point)(),
        || p.has_pinch_handlers && (p.has_rotate_at_point)(),
    )
}

/// A gesture that arrives while the pointer is locked goes to the place where
/// the lock began (or, with none, where the event is). A scroll that no
/// scroll handler takes falls through to a swipe.
pub fn deliver_captured_gesture(
    kind: EventKind,
    locked_point: Option<super::Point>,
    event_point: impl FnOnce() -> super::Point,
    has_scroll_handlers: impl FnOnce() -> bool,
    mut scroll: impl FnMut(super::Point) -> bool,
    mut swipe: impl FnMut(super::Point) -> bool,
    mut magnify: impl FnMut(super::Point) -> bool,
    mut rotate: impl FnMut(super::Point) -> bool,
) {
    let point = locked_point.unwrap_or_else(event_point);
    let mut has_scroll_handlers = Some(has_scroll_handlers);
    route_gesture(
        kind,
        || has_scroll_handlers.take().is_some_and(|f| f()) && scroll(point),
        || swipe(point),
        || magnify(point),
        || rotate(point),
    );
}

fn route_gesture(
    kind: EventKind,
    scroll: impl FnOnce() -> bool,
    swipe: impl FnOnce() -> bool,
    magnify: impl FnOnce() -> bool,
    rotate: impl FnOnce() -> bool,
) -> GestureCaptureAction {
    match kind {
        EventKind::Scroll => {
            if scroll() {
                GestureCaptureAction::Scroll
            } else if swipe() {
                GestureCaptureAction::Swipe
            } else {
                GestureCaptureAction::None
            }
        }
        EventKind::Magnify if magnify() => GestureCaptureAction::Magnify,
        EventKind::Rotate if rotate() => GestureCaptureAction::Rotate,
        _ => GestureCaptureAction::None,
    }
}

/// How far the mouse moved since the last report.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Travel {
    dx: f64,
    dy: f64,
}

impl Travel {
    pub fn is_empty(&self) -> bool {
        self.dx == 0. && self.dy == 0.
    }

    pub fn add(&mut self, dx: f64, dy: f64) {
        self.dx += dx;
        self.dy += dy;
    }

    pub fn take(&mut self) -> Travel {
        std::mem::take(self)
    }

    /// The arguments of `onLook`: `dx`, `dy` in points, and `locked`.
    pub fn arguments(&self, locked: bool, scale: f64) -> Look {
        Look { dx: self.dx / scale, dy: self.dy / scale, locked }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Look {
    pub dx: f64,
    pub dy: f64,
    pub locked: bool,
}

/// What the host gives the lock: the operating system's pointer capture.
pub trait Capture {
    fn lock(&mut self) -> bool;
    fn is_locked(&self) -> bool;
    /// The move since the last call, in pixels.
    fn take_move(&mut self) -> (f64, f64);
    fn unlock(&mut self);
}

/// The press, move and release of a mouse button as the window reports them.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Phase {
    Moved,
    Down,
    Up,
}

#[derive(Debug, PartialEq)]
pub struct Routed {
    /// Where the event lands: where the lock began, or `None` to drop it.
    pub point: Option<super::Point>,
    pub redraw: bool,
    pub released: Option<Look>,
}

#[derive(Debug, PartialEq)]
pub struct KeyOutcome {
    /// The report of the release, when the key ended the lock.
    pub released: Option<Look>,
    /// Escape ends the lock and still goes on to the game, once.
    pub forward: bool,
}

/// One held lock. `None` of it is a released lock.
pub struct PointerLock<C: Capture> {
    pub capture: C,
    pub scale: f64,
    started_at: f64,
    place: super::Point,
    spot: Option<super::Point>,
    awaits_release: bool,
    travel: Travel,
    held: bool,
}

impl<C: Capture> PointerLock<C> {
    /// Locks the pointer for a view clicked at `place`. The first report, with
    /// `locked: true`, is the second value.
    pub fn begin(mut capture: C, place: super::Point, time: f64, scale: f64) -> Result<(Self, Look), C> {
        if !capture.lock() {
            return Err(capture);
        }
        let lock = Self {
            capture,
            scale,
            started_at: time,
            place,
            spot: None,
            awaits_release: true,
            travel: Travel::default(),
            held: true,
        };
        let look = lock.travel.arguments(true, scale);
        Ok((lock, look))
    }

    pub fn is_held(&self) -> bool {
        self.held
    }

    pub fn place(&self) -> super::Point {
        self.place
    }

    pub fn started_at(&self) -> f64 {
        self.started_at
    }

    fn report(&mut self, locked: bool) -> Look {
        self.travel.take().arguments(locked, self.scale)
    }

    fn collect(&mut self) -> bool {
        let (dx, dy) = self.capture.take_move();
        self.travel.add(dx, dy);
        self.capture.is_locked()
    }

    /// Ends the lock: the last moves are reported with `locked: false` in
    /// points of the screen. A lock that is gone releases nothing twice.
    pub fn release(&mut self) -> Option<Look> {
        if !self.held {
            return None;
        }
        self.held = false;
        if self.capture.is_locked() {
            self.collect();
        }
        self.capture.unlock();
        Some(self.report(false))
    }

    /// Once per frame. `valid` is whether the view, its page and its window
    /// still allow the lock (shown, not disabled, no menu, no field editing).
    /// Returns what to report to the view, and whether the lock ended.
    pub fn frame(&mut self, scale: f64, valid: bool) -> Frame {
        self.scale = scale;
        if !self.held {
            return Frame::default();
        }
        if !valid || !self.capture.is_locked() {
            return Frame { look: self.release(), ended: true };
        }
        if !self.collect() {
            return Frame { look: self.release(), ended: true };
        }
        let look = (!self.travel.is_empty()).then(|| self.report(true));
        Frame { look, ended: false }
    }

    /// A mouse event while locked. A right button releases the lock; the first
    /// press waits for its own release so that the click that locked does not
    /// reach the game.
    pub fn route(&mut self, phase: Phase, secondary: bool, p: super::Point) -> Routed {
        match phase {
            Phase::Moved => {
                let redraw = !self.collect() || !self.travel.is_empty();
                Routed { point: None, redraw, released: None }
            }
            Phase::Down => {
                let kind = if secondary { EventKind::SecondaryDown } else { EventKind::PrimaryDown };
                let released = should_release_on_monitor(kind, || 0, false, false, true).then(|| self.release()).flatten();
                Routed { point: self.spot, redraw: false, released }
            }
            Phase::Up => {
                if !self.awaits_release {
                    return Routed { point: self.spot, redraw: false, released: None };
                }
                self.awaits_release = false;
                self.spot = self.spot.or(Some(p));
                Routed { point: None, redraw: false, released: None }
            }
        }
    }

    /// Where later clicks land when the lock began without a click of its own.
    pub fn start(&mut self, p: super::Point) {
        self.spot = self.spot.or(Some(p));
    }

    /// A key while locked: Escape and a command shortcut release. Escape then
    /// goes on to the game once; a shortcut is not delivered.
    pub fn takes_key(&mut self, name: &str, modifiers: u32) -> Option<KeyOutcome> {
        if !self.held {
            return None;
        }
        let code = if name == "escape" { ESCAPE_KEY_CODE } else { 0 };
        if !should_release_on_monitor(EventKind::KeyDown, || code, modifiers & COMMAND_BIT != 0, false, true) {
            return None;
        }
        let released = self.release();
        Some(KeyOutcome { released, forward: name == "escape" })
    }

    /// The notice and how far along it is, or `None` when it is gone.
    pub fn shown_hint<'a>(&self, screen_hint: Option<&'a str>, fallback: Option<&'a str>, time: f64) -> Option<(&'a str, f64)> {
        shown_hint(Some(self.started_at), screen_hint, fallback, time)
    }
}

#[derive(Debug, Default, PartialEq)]
pub struct Frame {
    pub look: Option<Look>,
    pub ended: bool,
}

/// The notice of a screen: counted from the start of the lock or, with none,
/// from when the screen asked for it. Nothing once it has faded.
pub fn shown_hint<'a>(
    start: Option<f64>,
    screen_hint: Option<&'a str>,
    fallback: Option<&'a str>,
    time: f64,
) -> Option<(&'a str, f64)> {
    let start = start?;
    let hint = resolved_capture_hint(screen_hint, fallback)?;
    let elapsed = time - start;
    super::capture_hint::is_visible(elapsed).then_some((hint, elapsed))
}

#[cfg(test)]
#[path = "pointer_lock_tests.rs"]
mod tests;
