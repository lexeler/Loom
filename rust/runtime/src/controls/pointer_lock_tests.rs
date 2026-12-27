use super::*;
use crate::controls::Point;
use std::cell::{Cell, RefCell};
use std::collections::VecDeque;
use std::rc::Rc;

const YES: &dyn Fn() -> bool = &|| true;
const NO: &dyn Fn() -> bool = &|| false;

#[derive(Default)]
struct State {
    moves: VecDeque<(f64, f64)>,
    locks: u32,
    unlocks: u32,
    locked: bool,
    refused: bool,
}

#[derive(Clone, Default)]
struct Mouse(Rc<RefCell<State>>);

impl Capture for Mouse {
    fn lock(&mut self) -> bool {
        let mut s = self.0.borrow_mut();
        if s.refused {
            return false;
        }
        s.locks += 1;
        s.locked = true;
        true
    }
    fn is_locked(&self) -> bool {
        self.0.borrow().locked
    }
    fn take_move(&mut self) -> (f64, f64) {
        self.0.borrow_mut().moves.pop_front().unwrap_or((0., 0.))
    }
    fn unlock(&mut self) {
        let mut s = self.0.borrow_mut();
        s.unlocks += 1;
        s.locked = false;
    }
}

fn pt(x: f64, y: f64) -> Point {
    Point { x, y }
}

fn look(dx: f64, dy: f64, locked: bool) -> Look {
    Look { dx, dy, locked }
}

fn locked() -> (PointerLock<Mouse>, Mouse) {
    let mouse = Mouse::default();
    let (lock, first) = PointerLock::begin(mouse.clone(), pt(50., 50.), 1., 1.).ok().unwrap();
    assert_eq!(first, look(0., 0., true));
    (lock, mouse)
}

fn begin(f: impl FnOnce(&mut BeginLock)) -> bool {
    let mut c = BeginLock {
        look_handlers: true,
        already_locked: false,
        kind: EventKind::PrimaryDown,
        has_capture_hint: true,
        has_disallowed_modifier: false,
        same_window: true,
        is_key_window: true,
        app_active: YES,
        has_modal: NO,
        playback_active: true,
        visible: YES,
        contains_point: YES,
    };
    f(&mut c);
    can_begin_lock(&c)
}

#[test]
fn can_begin_lock_requires_all_conditions() {
    assert!(begin(|_| {}));
    assert!(!begin(|c| c.already_locked = true));
    assert!(!begin(|c| c.has_modal = YES));
    assert!(!begin(|c| c.kind = EventKind::SecondaryDown));
    assert!(!begin(|c| c.look_handlers = false));
    assert!(!begin(|c| c.has_capture_hint = false));
    assert!(!begin(|c| c.has_disallowed_modifier = true));
    assert!(!begin(|c| c.same_window = false));
    assert!(!begin(|c| c.is_key_window = false));
    assert!(!begin(|c| c.app_active = NO));
    assert!(!begin(|c| c.playback_active = false));
    assert!(!begin(|c| c.visible = NO));
    assert!(!begin(|c| c.contains_point = NO));
}

#[test]
fn release_on_monitor_by_kind() {
    use EventKind::*;
    let r = |kind, code: u16, command, control, same| should_release_on_monitor(kind, || code, command, control, same);
    assert!(r(KeyDown, 53, false, false, true));
    assert!(r(KeyDown, 0, true, false, true));
    assert!(!r(KeyDown, 0, false, false, true));
    assert!(r(SecondaryDown, 0, false, false, true));
    assert!(r(PrimaryDown, 0, false, true, true));
    assert!(r(PrimaryDown, 0, false, false, false));
    assert!(!r(PrimaryDown, 0, false, false, true));
    assert!(!r(Moved, 0, true, true, false));
}

#[test]
fn captured_pointer_action_by_kind() {
    use CapturedPointerAction::*;
    use EventKind::*;
    assert_eq!(captured_pointer_action(Moved, || true), Accumulate);
    assert_eq!(captured_pointer_action(PrimaryDragged, || false), Release);
    assert_eq!(captured_pointer_action(Scroll, || false), ForwardGesture);
    assert_eq!(captured_pointer_action(Magnify, || false), ForwardGesture);
    assert_eq!(captured_pointer_action(KeyDown, || true), Ignore);
}

fn probes<'a>(f: impl FnOnce(&mut GestureProbes<'a>)) -> GestureProbes<'a> {
    let mut p = GestureProbes {
        contains_point: true,
        has_scroll_handlers: true,
        has_scroll_handler_at_point: YES,
        has_swipe_at_point: YES,
        has_pinch_handlers: false,
        has_magnify_at_point: NO,
        has_rotate_at_point: NO,
    };
    f(&mut p);
    p
}

#[test]
fn gesture_capture_action_follows_the_handler_under_the_pointer() {
    use EventKind::*;
    use GestureCaptureAction as G;
    assert_eq!(gesture_capture_action(Scroll, &probes(|p| p.contains_point = false)), G::None);
    assert_eq!(gesture_capture_action(Scroll, &probes(|_| {})), G::Scroll);
    assert_eq!(gesture_capture_action(Scroll, &probes(|p| p.has_scroll_handler_at_point = NO)), G::Swipe);
    let pinch = probes(|p| {
        p.has_scroll_handlers = false;
        p.has_swipe_at_point = NO;
        p.has_pinch_handlers = true;
        p.has_magnify_at_point = YES;
    });
    assert_eq!(gesture_capture_action(Magnify, &pinch), G::Magnify);
    let rotate = probes(|p| {
        p.has_scroll_handlers = false;
        p.has_rotate_at_point = YES;
    });
    assert_eq!(gesture_capture_action(Rotate, &rotate), G::None);
}

#[test]
fn a_captured_scroll_delivers_at_one_point_and_falls_back_to_swipe() {
    let event = pt(20., 30.);
    let cases: [(bool, bool, &[&str]); 3] = [
        (true, true, &["scroll handlers", "scroll"]),
        (true, false, &["scroll handlers", "scroll", "swipe"]),
        (false, true, &["scroll handlers", "swipe"]),
    ];
    for locked in [Some(Point::default()), None] {
        for (has, consumes, expected) in cases {
            let calls = RefCell::new(vec![]);
            let at = |call: &'static str, p: Point, result: bool| {
                assert_eq!(p, locked.unwrap_or(event));
                calls.borrow_mut().push(call);
                result
            };
            deliver_captured_gesture(
                EventKind::Scroll,
                locked,
                || {
                    calls.borrow_mut().push("convert");
                    event
                },
                || {
                    calls.borrow_mut().push("scroll handlers");
                    has
                },
                |p| at("scroll", p, consumes),
                |p| at("swipe", p, false),
                |p| at("magnify", p, false),
                |p| at("rotate", p, false),
            );
            let want: Vec<_> = locked.is_none().then_some("convert").into_iter().chain(expected.iter().copied()).collect();
            assert_eq!(*calls.borrow(), want);
        }
    }
}

#[test]
fn captured_pinches_deliver_independently_and_other_events_are_ignored() {
    use EventKind::*;
    let at = pt(40., 50.);
    for (kind, expected) in [(Magnify, vec!["magnify"]), (Rotate, vec!["rotate"]), (Swipe, vec![]), (SmartMagnify, vec![]), (Moved, vec![])] {
        let got = RefCell::new(vec![]);
        let take = |name: &'static str, p: Point| {
            assert_eq!(p, at);
            got.borrow_mut().push(name);
            false
        };
        deliver_captured_gesture(
            kind,
            Some(at),
            || panic!("the lock point skips the conversion"),
            || panic!("only a scroll asks for scroll handlers"),
            |p| take("scroll", p),
            |p| take("swipe", p),
            |p| take("magnify", p),
            |p| take("rotate", p),
        );
        assert_eq!(*got.borrow(), expected, "{kind:?}");
    }
}

#[test]
fn a_short_circuit_skips_the_expensive_probes() {
    let probes_run = Cell::new(0);
    let probe = |value: bool| {
        probes_run.set(probes_run.get() + 1);
        value
    };
    let (yes, no) = (|| probe(true), || probe(false));
    assert!(!can_begin_lock(&BeginLock {
        look_handlers: false,
        already_locked: false,
        kind: EventKind::PrimaryDown,
        has_capture_hint: true,
        has_disallowed_modifier: false,
        same_window: true,
        is_key_window: true,
        app_active: &yes,
        has_modal: &no,
        playback_active: true,
        visible: &yes,
        contains_point: &yes,
    }));
    // A magnify never looks at the scroll, swipe or rotate probes; a scroll
    // that is taken never looks at the swipe or the pinches.
    let magnify = GestureProbes {
        contains_point: true,
        has_scroll_handlers: true,
        has_scroll_handler_at_point: &yes,
        has_swipe_at_point: &yes,
        has_pinch_handlers: true,
        has_magnify_at_point: YES,
        has_rotate_at_point: &yes,
    };
    assert_eq!(gesture_capture_action(EventKind::Magnify, &magnify), GestureCaptureAction::Magnify);
    let scroll = GestureProbes { has_scroll_handler_at_point: YES, has_swipe_at_point: &yes, has_magnify_at_point: &yes, ..magnify };
    assert_eq!(gesture_capture_action(EventKind::Scroll, &scroll), GestureCaptureAction::Scroll);
    assert_eq!(probes_run.get(), 0);
}

#[test]
fn travel_adds_up_until_it_is_taken() {
    let mut travel = Travel::default();
    assert!(travel.is_empty());
    travel.add(3., -1.);
    travel.add(1., 5.);
    assert_eq!(travel.arguments(true, 2.), look(2., 2., true));
    assert_eq!(travel.take().arguments(false, 1.), look(4., 4., false));
    assert!(travel.is_empty());
    travel.add(2., 0.);
    travel.add(-2., 0.);
    assert!(travel.is_empty());
}

#[test]
fn the_capture_hint_is_the_screens_or_the_default() {
    assert_eq!(resolved_capture_hint(Some("Mine"), Some("Esc")), Some("Mine"));
    assert_eq!(resolved_capture_hint(None, Some("Esc")), Some("Esc"));
    assert_eq!(resolved_capture_hint(Some(""), Some("Esc")), None);
    assert_eq!(resolved_capture_hint(None, Some("")), None);
    assert_eq!(resolved_capture_hint(None, None), None);
}

#[test]
fn a_refused_lock_gives_the_capture_back() {
    let mouse = Mouse::default();
    mouse.0.borrow_mut().refused = true;
    assert!(PointerLock::begin(mouse.clone(), pt(1., 1.), 0., 1.).is_err());
    assert_eq!(mouse.0.borrow().locks, 0);
}

/// `testTheMouseTurnsTheViewOncePerFrame`
#[test]
fn the_mouse_turns_the_view_once_per_frame() {
    let (mut lock, mouse) = locked();
    assert_eq!(mouse.0.borrow().locks, 1);
    mouse.0.borrow_mut().moves = [(30., -8.), (10., 2.)].into();
    // Moves between frames are only gathered, the window redraws.
    for _ in 0..2 {
        let routed = lock.route(Phase::Moved, false, pt(100., 100.));
        assert_eq!((routed.point, routed.redraw, routed.released), (None, true, None));
    }
    assert_eq!(lock.frame(2., true), Frame { look: Some(look(20., -3., true)), ended: false });
    assert_eq!(lock.frame(2., true), Frame::default());
    mouse.0.borrow_mut().moves = [(3., 0.)].into();
    assert_eq!(lock.frame(1., true), Frame { look: Some(look(3., 0., true)), ended: false });
}

/// `testClicksLandWhereTheLockBegan`
#[test]
fn clicks_land_where_the_lock_began() {
    let (mut lock, _) = locked();
    // The press that locked has no release of its own to send on.
    assert_eq!(lock.route(Phase::Up, false, pt(50., 50.)).point, None);
    assert_eq!(lock.route(Phase::Down, false, pt(100., 180.)).point, Some(pt(50., 50.)));
    assert_eq!(lock.route(Phase::Up, false, pt(100., 180.)).point, Some(pt(50., 50.)));
    assert!(lock.is_held());
}

/// `testEscapeReleasesAndStillReachesTheDocument` and
/// `testTheLastMoveArrivesInPointsOfTheScreen`
#[test]
fn escape_releases_and_still_reaches_the_document_once() {
    let (mut lock, mouse) = locked();
    assert_eq!(lock.takes_key("left", 0), None);
    mouse.0.borrow_mut().moves = [(4., 6.)].into();
    let routed = lock.route(Phase::Moved, false, pt(100., 100.));
    assert!(routed.redraw);
    let out = lock.takes_key("escape", 0).unwrap();
    assert_eq!(out, KeyOutcome { released: Some(look(4., 6., false)), forward: true });
    assert_eq!(mouse.0.borrow().unlocks, 1);
    assert!(!lock.is_held());
    assert_eq!(lock.takes_key("escape", 0), None);
    assert_eq!(lock.release(), None);

    let (mut lock, mouse) = locked();
    lock.frame(2., true);
    mouse.0.borrow_mut().moves = [(20., 0.), (0., 6.)].into();
    lock.route(Phase::Moved, false, pt(100., 100.));
    let released = lock.takes_key("escape", 0).unwrap().released;
    // The route read the first move, the release reads the second.
    assert_eq!(released, Some(look(10., 3., false)));
}

/// `testInputAfterALostLockGoesWhereItPoints`
#[test]
fn input_after_a_lost_lock_goes_where_it_points() {
    let (mut lock, mouse) = locked();
    mouse.0.borrow_mut().locked = false;
    assert_eq!(lock.frame(1., true), Frame { look: Some(look(0., 0., false)), ended: true });
    assert_eq!(mouse.0.borrow().unlocks, 1);
    assert!(!lock.is_held());
    assert_eq!(lock.frame(1., true), Frame::default());
}

/// `testARightClickAndASystemShortcutRelease`
#[test]
fn a_right_click_and_a_system_shortcut_release() {
    let (mut lock, _) = locked();
    let routed = lock.route(Phase::Down, true, pt(100., 180.));
    assert_eq!(routed.released, Some(look(0., 0., false)));
    assert!(!lock.is_held());

    let (mut lock, _) = locked();
    // Control and option with a letter are not the lock's shortcuts.
    assert_eq!(lock.takes_key("left", 2 | 16), None);
    assert!(lock.is_held());
    let out = lock.takes_key("left", COMMAND_BIT).unwrap();
    assert_eq!(out, KeyOutcome { released: Some(look(0., 0., false)), forward: false });
}

/// `testTheLockEndsWithItsWindowItsViewAndItsPage`: a view that is gone, a
/// disabled one, or another page ends the lock on the next frame.
#[test]
fn the_lock_ends_when_its_view_or_page_stops_allowing_it() {
    let (mut lock, mouse) = locked();
    assert_eq!(lock.frame(1., false), Frame { look: Some(look(0., 0., false)), ended: true });
    assert!(!mouse.0.borrow().locked);
}

/// `testTheNoticeFadesInWaitsAndLeaves`
#[test]
fn the_notice_fades_in_waits_and_leaves() {
    let (mut lock, _) = locked();
    let at = |lock: &PointerLock<Mouse>, elapsed| lock.shown_hint(None, Some("Press Esc to exit"), 1. + elapsed).map(|(_, e)| e);
    assert!((at(&lock, 0.1).unwrap() - 0.1).abs() < 1e-9);
    assert!(at(&lock, 2.6).is_some());
    assert_eq!(at(&lock, 2.9), None);
    assert_eq!(lock.shown_hint(Some("Mine"), None, 1.).map(|(t, _)| t), Some("Mine"));
    assert_eq!(lock.shown_hint(None, None, 1.), None);
    lock.release();
    // A screen that asks for the notice itself counts from its own start.
    assert_eq!(shown_hint(Some(0.), Some("Look"), None, 1.), Some(("Look", 1.)));
    assert_eq!(shown_hint(None, Some("Look"), None, 1.), None);
}
