use super::super::notify_icon;
use image::RgbaImage;
use safer_ffi::prelude::*;
use std::{
    cell::{Cell, RefCell},
    collections::HashSet,
};
use winsafe::{HWND, co, guard::DestroyIconGuard, prelude::*};

type Send = extern "C" fn(u64, u32, u64);

thread_local! {
    static SEND: Cell<Option<Send>> = const { Cell::new(None) };
    static BARE: RefCell<HashSet<u64>> = RefCell::default();
    static LARGE: Cell<u64> = const { Cell::new(0) };
    static CLEAR: RefCell<Option<DestroyIconGuard>> = const { RefCell::new(None) };
}

const CLEAR_SIDE: usize = 16;

pub type Icons = [Option<DestroyIconGuard>; 2];

pub fn set(window: u64, icon: Option<&RgbaImage>, dpi: u32) -> Icons {
    let Some(send) = SEND.get() else { return Icons::default() };
    let icons = [notify_icon::icon_side(dpi), notify_icon::large_icon_side(dpi)].map(|side| {
        let pixels = super::square(icon?, side, super::straight)?;
        notify_icon::icon_from(pixels.into_iter().flat_map(u32::to_le_bytes).collect(), side)
    });
    let is_bare = BARE.with_borrow(|bare| bare.contains(&window));
    let default = if is_bare { LARGE.get() } else { 0 };
    for (size, icon) in (0..).zip(&icons) {
        let icon = if is_bare && size == 0 { clear() } else { icon.as_ref().map_or(default, |icon| icon.ptr() as u64) };
        send(window, size, icon);
    }
    icons
}

pub fn hide_in_caption(window: &HWND) {
    let id = window.ptr() as u64;
    let Some(send) = SEND.get() else { return };
    BARE.with_borrow_mut(|bare| bare.insert(id));
    LARGE.set(window.GetClassLongPtr(co::GCLP::HICON) as u64);
    if super::ICON.with_borrow(Option::is_none) {
        send(id, 1, LARGE.get());
    }
    send(id, 0, clear());
}

fn clear() -> u64 {
    CLEAR.with_borrow_mut(|clear| {
        if clear.is_none() {
            *clear = notify_icon::icon_from([0, 0, 0, 1].repeat(CLEAR_SIDE * CLEAR_SIDE), CLEAR_SIDE as u32);
        }
        clear.as_ref().map_or(0, |icon| icon.ptr() as u64)
    })
}

#[ffi_export]
pub fn loom_window_icon_sender(send: extern "C" fn(u64, u32, u64)) {
    SEND.set(Some(send));
}

#[cfg(test)]
mod tests {
    use super::*;

    thread_local! {
        static SENT: RefCell<Vec<(u64, u32, u64)>> = RefCell::default();
    }

    #[test]
    fn a_window_with_an_empty_caption_keeps_its_large_icon() {
        extern "C" fn sent(window: u64, size: u32, icon: u64) {
            SENT.with_borrow_mut(|all| all.push((window, size, icon)));
        }
        loom_window_icon_sender(sent);
        LARGE.set(7);
        BARE.with_borrow_mut(|bare| bare.insert(1));
        set(1, None, 96);
        set(2, None, 96);
        let icon = RgbaImage::from_pixel(32, 32, image::Rgba([255, 0, 0, 255]));
        let icons = set(1, Some(&icon), 96);
        let large = icons[1].as_ref().unwrap().ptr() as u64;
        assert_ne!(clear(), 0);
        assert_eq!(SENT.take(), [(1, 0, clear()), (1, 1, 7), (2, 0, 0), (2, 1, 0), (1, 0, clear()), (1, 1, large)]);
        BARE.take();
        SEND.set(None);
    }
}
