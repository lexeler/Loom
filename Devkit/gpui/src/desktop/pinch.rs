use super::{panes, window::settle};
use gpui::{PinchEvent, TouchPhase, Window};
use safer_ffi::prelude::*;
use std::cell::Cell;

type Hook = extern "C" fn(u32, f32, f32, f32);

const BEGAN: u32 = 0;
const CHANGED: u32 = 1;
const ENDED: u32 = 2;
const CANCELLED: u32 = 3;

thread_local! {
    static HOOK: Cell<Option<Hook>> = const { Cell::new(None) };
    static TURN: Cell<Option<Hook>> = const { Cell::new(None) };
}

#[cfg(target_os = "linux")]
use super::activation::turned;

#[cfg(not(target_os = "linux"))]
fn turned(_: TouchPhase) -> Option<(TouchPhase, f32)> {
    None
}

fn code(phase: TouchPhase) -> u32 {
    match phase {
        TouchPhase::Started => BEGAN,
        TouchPhase::Moved => CHANGED,
        TouchPhase::Ended => ENDED,
        TouchPhase::Cancelled => CANCELLED,
    }
}

fn magnification(delta: f32) -> f32 {
    if delta.is_finite() && delta > -1. { delta } else { 0. }
}

pub fn listen(window: &mut Window) {
    window.on_mouse_event(|e: &PinchEvent, phase, window, cx| {
        let Some(hook) = HOOK.get().filter(|_| phase.bubble()) else { return };
        let turn = TURN.get().zip(turned(e.phase));
        panes::enter(window);
        hook(code(e.phase), e.position.x.into(), e.position.y.into(), magnification(e.delta));
        if let Some((hook, (phase, degrees))) = turn {
            hook(code(phase), e.position.x.into(), e.position.y.into(), degrees);
        }
        settle(window, cx);
    });
}

#[ffi_export]
pub fn loom_host_on_pinch(change: extern "C" fn(u32, f32, f32, f32)) {
    HOOK.set(Some(change));
}

#[ffi_export]
pub fn loom_host_on_turn(change: extern "C" fn(u32, f32, f32, f32)) {
    TURN.set(Some(change));
}

#[cfg(all(test, feature = "capture"))]
mod tests {
    use super::*;
    use crate::desktop::{media, window::screen_view};
    use gpui::{AppContext, PlatformInput, TestAppContext, point, px, size};
    use std::cell::RefCell;

    thread_local! {
        static STEPS: RefCell<Vec<(u32, f32)>> = RefCell::default();
    }

    extern "C" fn record(kind: u32, _: f32, _: f32, magnification: f32) {
        STEPS.with_borrow_mut(|steps| steps.push((kind, magnification)));
    }

    fn pinch(deltas: &[f32], last: TouchPhase) -> Vec<(u32, f32)> {
        let _guard = media::tests::exclusive();
        loom_host_on_pinch(record);
        let mut cx = TestAppContext::builder().with_text_system(gpui_platform::current_text_system()).build();
        let handle = cx.open_window(size(px(480.), px(320.)), screen_view);
        cx.update_window(handle.into(), |_, window, cx| {
            window.draw(cx).clear(cx);
            let moves = deltas.iter().map(|delta| (TouchPhase::Moved, *delta));
            for (phase, delta) in [(TouchPhase::Started, 0.)].into_iter().chain(moves).chain([(last, 0.)]) {
                let event = PinchEvent { position: point(px(30.), px(40.)), delta, phase, ..Default::default() };
                window.dispatch_event(PlatformInput::Pinch(event), cx);
            }
        })
        .unwrap();
        HOOK.set(None);
        STEPS.take()
    }

    #[test]
    fn every_step_is_the_change_since_the_last_event() {
        for scales in [[1., 4., 5., 2.5], [1., 0.5, 0.25, 0.125]] {
            let deltas: Vec<f32> = scales.windows(2).map(|scale| scale[1] / scale[0] - 1.).collect();
            let steps = pinch(&deltas, TouchPhase::Ended);
            assert_eq!(steps, [(BEGAN, 0.), (CHANGED, deltas[0]), (CHANGED, deltas[1]), (CHANGED, deltas[2]), (ENDED, 0.)]);
        }
    }

    #[test]
    fn a_step_to_nothing_or_without_a_number_changes_nothing() {
        let steps = pinch(&[-1., f32::NAN, f32::INFINITY, 0.5], TouchPhase::Cancelled);
        assert_eq!(steps, [(BEGAN, 0.), (CHANGED, 0.), (CHANGED, 0.), (CHANGED, 0.), (CHANGED, 0.5), (CANCELLED, 0.)]);
    }
}
