use gpui::{App, DispatchPhase, MouseDownEvent, MouseMoveEvent, ScrollEvent, Window};
use safer_ffi::prelude::*;
use std::cell::Cell;

#[cfg(target_os = "linux")]
mod linux;
#[cfg(target_os = "linux")]
mod wayland;
#[cfg(target_os = "windows")]
mod windows;

thread_local! {
    static RECEIVED: Cell<Option<extern "C" fn()>> = const { Cell::new(None) };
}

pub fn received() {
    #[cfg(target_os = "linux")]
    super::activation::heard();
    if let Some(received) = RECEIVED.get() {
        received();
    }
}

fn captured<E>(_: &E, phase: DispatchPhase, _: &mut Window, _: &mut App) {
    if phase.capture() {
        received();
    }
}

pub fn listen(window: &mut Window) {
    window.on_mouse_event(captured::<MouseMoveEvent>);
    window.on_mouse_event(captured::<MouseDownEvent>);
    window.on_mouse_event(captured::<ScrollEvent>);
}

pub fn watch(cx: &mut App) {
    cx.intercept_keystrokes(|_, _, _| received()).detach();
}

#[ffi_export]
pub fn loom_input_observe(received: extern "C" fn()) {
    RECEIVED.set(Some(received));
}
