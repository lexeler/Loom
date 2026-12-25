use super::{panes, window};
#[cfg(target_os = "windows")]
use super::processes;
#[cfg(target_os = "linux")]
use super::place;
use gpui::{App, Window};
#[cfg(target_os = "linux")]
use gpui::{Bounds, Pixels};
use raw_window_handle::{HasWindowHandle, RawWindowHandle};
use safer_ffi::prelude::*;
use std::{
    cell::{Cell, RefCell},
    sync::atomic::{AtomicBool, Ordering},
    time::Duration,
};
#[cfg(target_os = "windows")]
use winsafe::co;

#[cfg(target_os = "linux")]
mod x11;

pub const MAIN: u32 = 0;
const PATIENCE: Duration = Duration::from_secs(3);

enum Way {
    #[cfg(target_os = "linux")]
    X11(x11::Withdrawn),
    #[cfg(target_os = "linux")]
    Minimized,
    #[cfg(target_os = "windows")]
    Handle(u64),
    #[cfg(any(test, target_os = "macos"))]
    #[cfg_attr(not(test), allow(dead_code))]
    Test,
}

thread_local! {
    static WANTED: Cell<bool> = const { Cell::new(false) };
    static ASKED: Cell<bool> = const { Cell::new(false) };
    static TURN: Cell<u64> = const { Cell::new(0) };
    static WAITS: Cell<Option<u64>> = const { Cell::new(None) };
    static QUITS: Cell<bool> = const { Cell::new(false) };
    static HIDDEN: RefCell<Option<Way>> = const { RefCell::new(None) };
}

static ICON: AtomicBool = AtomicBool::new(false);

#[ffi_export]
pub fn loom_host_stay_in_tray(wanted: bool) {
    WANTED.set(wanted);
    window::loom_host_signal();
}

#[cfg_attr(target_os = "macos", allow(dead_code))]
pub fn icon_shown(shown: bool) {
    if ICON.swap(shown, Ordering::Relaxed) != shown {
        window::loom_host_signal();
    }
}

fn has_icon() -> bool {
    ICON.load(Ordering::Relaxed)
}

fn stays() -> bool {
    WANTED.get() && has_icon()
}

fn is_hidden() -> bool {
    HIDDEN.with_borrow(Option::is_some)
}

pub fn hides_current() -> bool {
    is_hidden() && panes::current() == MAIN
}

pub fn quits() {
    QUITS.set(true);
}

pub fn takes_close(pane: u32, window: &Window) -> bool {
    if pane != MAIN || !stays() || is_hidden() || QUITS.get() {
        return false;
    }
    let way = hide(window);
    HIDDEN.replace(way);
    is_hidden()
}

#[cfg(target_os = "linux")]
fn frame(window: &Window) -> Bounds<Pixels> {
    window.window_bounds().get_bounds()
}

fn hide(window: &Window) -> Option<Way> {
    #[cfg(test)]
    if HasWindowHandle::window_handle(window).is_err() {
        return Some(Way::Test);
    }
    match HasWindowHandle::window_handle(window).ok()?.as_raw() {
        #[cfg(target_os = "linux")]
        RawWindowHandle::Xcb(handle) => x11::withdraw(handle.window.get(), frame(window)).map(Way::X11),
        #[cfg(target_os = "linux")]
        RawWindowHandle::Xlib(handle) => x11::withdraw(handle.window as u32, frame(window)).map(Way::X11),
        #[cfg(target_os = "linux")]
        RawWindowHandle::Wayland(_) if window.window_controls().minimize => {
            window.minimize_window();
            Some(Way::Minimized)
        }
        #[cfg(target_os = "windows")]
        RawWindowHandle::Win32(handle) => {
            let handle = handle.hwnd.get() as u64;
            processes::find(handle)?.ShowWindowAsync(co::SW::HIDE).ok().map(|()| Way::Handle(handle))
        }
        _ => None,
    }
}

fn show(window: &Window, cx: &App, asked: bool) {
    #[cfg(not(target_os = "linux"))]
    let _ = cx;
    let Some(way) = HIDDEN.take() else { return };
    let comes = match &way {
        #[cfg(target_os = "linux")]
        Way::X11(withdrawn) => withdrawn.map(place::on_screen(withdrawn.frame, cx).to_device_pixels(window.scale_factor())),
        #[cfg(target_os = "linux")]
        Way::Minimized => {
            window.activate_window();
            true
        }
        #[cfg(target_os = "windows")]
        Way::Handle(handle) => processes::find(*handle).is_some_and(|window| {
            let way = match (window.IsIconic(), asked) {
                (true, true) => co::SW::RESTORE,
                (true, false) => co::SW::SHOWNOACTIVATE,
                (false, true) => co::SW::SHOW,
                (false, false) => co::SW::SHOWNA,
            };
            window.ShowWindowAsync(way).is_ok()
        }),
        #[cfg(any(test, target_os = "macos"))]
        Way::Test => true,
    };
    if !comes {
        HIDDEN.set(Some(way));
    } else if asked {
        activate(window);
    }
}

pub fn seen(pane: u32, window: &Window) {
    #[cfg(target_os = "linux")]
    if pane == MAIN && window.is_window_active() {
        HIDDEN.with_borrow_mut(|way| way.take_if(|way| matches!(way, Way::Minimized)));
    }
    #[cfg(not(target_os = "linux"))]
    let _ = (pane, window);
}

pub fn closed(pane: u32) {
    if pane == MAIN {
        HIDDEN.take();
    }
}

pub fn comes_back(of_main: bool) -> bool {
    ASKED.set(of_main && is_hidden());
    ASKED.get()
}

pub fn settle(cx: &mut App) {
    let asked = ASKED.take();
    if !is_hidden() || QUITS.get() || !asked && stays() {
        return WAITS.set(None);
    }
    if asked || !WANTED.get() {
        return come(cx, asked);
    }
    if WAITS.get().is_some() {
        return;
    }
    let turn = TURN.get() + 1;
    TURN.set(turn);
    WAITS.set(Some(turn));
    cx.spawn(async move |cx| {
        cx.background_executor().timer(PATIENCE).await;
        cx.update(|cx| {
            if WAITS.get() == Some(turn) && !stays() {
                come(cx, false);
            }
        });
    })
    .detach();
}

fn come(cx: &mut App, asked: bool) {
    WAITS.set(None);
    if let Some(handle) = panes::handle(MAIN) {
        let _ = handle.update(cx, |_, window, cx| show(window, cx, asked));
    }
}

fn activate(window: &Window) {
    #[cfg(target_os = "linux")]
    super::activation::activate(window);
    #[cfg(not(target_os = "linux"))]
    window.activate_window();
}

#[cfg(all(test, feature = "capture"))]
mod tests;
