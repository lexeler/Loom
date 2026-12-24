use super::audio::lock;
use safer_ffi::prelude::*;
use std::sync::Mutex;

#[cfg(target_os = "windows")]
mod windows;
#[cfg(target_os = "linux")]
mod x11;

#[cfg(target_os = "windows")]
use self::windows::{Event, Listener, is_down, scan_code};
#[cfg(target_os = "linux")]
use self::x11::{Event, Listener, is_down, scan_code};

static ACTIVE: Mutex<Option<(u32, Listener)>> = Mutex::new(None);

#[ffi_export]
pub fn loom_shortcuts_start(id: u32, key_changed: extern "C" fn(u32, u32, u32, u32), button_changed: extern "C" fn(u32, u32, u32)) -> bool {
    let mut active = lock(&ACTIVE);
    if active.is_some() {
        return false;
    }
    *active = Listener::listen(move |event| match event {
        Event::Key { key, scan_code, flags } => key_changed(id, key, scan_code, flags),
        Event::Button { message, data } => button_changed(id, message, data),
    })
    .map(|input| (id, input));
    active.is_some()
}

#[ffi_export]
pub fn loom_shortcuts_stop(id: u32) {
    lock(&ACTIVE).take_if(|(active, _)| *active == id);
}

#[ffi_export]
pub fn loom_shortcuts_scan_code(key: u32) -> u32 {
    scan_code(key)
}

#[ffi_export]
pub fn loom_shortcuts_key_down(key: u32) -> bool {
    is_down(key)
}
