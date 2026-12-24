use super::audio::lock;
use loom_win32_shell::raw_input::{Event, RawInput, is_down};
use safer_ffi::prelude::*;
use std::sync::Mutex;
use winsafe::{MapVirtualKey, co};

const EXTENDED: u32 = 0xE000;

static ACTIVE: Mutex<Option<(u32, RawInput)>> = Mutex::new(None);

#[ffi_export]
pub fn loom_shortcuts_start(id: u32, key_changed: extern "C" fn(u32, u32, u32, u32), button_changed: extern "C" fn(u32, u32, u32)) -> bool {
    let mut active = lock(&ACTIVE);
    if active.is_some() {
        return false;
    }
    *active = RawInput::listen(move |event| match event {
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
    let code = MapVirtualKey(key, co::MAPVK::VK_TO_VSC_EX);
    match key {
        0x13 => 0x45,
        0x21..=0x28 | 0x2D | 0x2E | 0x90 => code | EXTENDED,
        _ => code,
    }
}

#[ffi_export]
pub fn loom_shortcuts_key_down(key: u32) -> bool {
    is_down(key)
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_win32_shell::raw_input::{lifts_shift, translate};

    fn key_event(virtual_key: u16, scan_code: u16, prefix: u16) -> Vec<u8> {
        let mut input = vec![0; 40];
        input[0] = 1;
        input[24..26].copy_from_slice(&scan_code.to_ne_bytes());
        input[26..28].copy_from_slice(&prefix.to_ne_bytes());
        input[30..32].copy_from_slice(&virtual_key.to_ne_bytes());
        input
    }

    fn mouse_event(changes: u16, data: u16) -> Vec<u8> {
        let mut input = vec![0; 48];
        input[28..30].copy_from_slice(&changes.to_ne_bytes());
        input[30..32].copy_from_slice(&data.to_ne_bytes());
        input
    }

    #[test]
    fn keys_get_their_side_and_the_flags_of_a_hook() {
        let cases = [
            ("a", (0x41, 0x1E, 0), (0x41, 0x1E, 0)),
            ("a up", (0x41, 0x1E, 1), (0x41, 0x1E, 0x80)),
            ("up arrow", (0x26, 0x48, 2), (0x26, 0x48, 0x01)),
            ("up arrow up", (0x26, 0x48, 3), (0x26, 0x48, 0x81)),
            ("8 on the number pad", (0x68, 0x48, 0), (0x68, 0x48, 0)),
            ("8 without num lock", (0x26, 0x48, 0), (0x26, 0x48, 0)),
            ("enter", (0x0D, 0x1C, 0), (0x0D, 0x1C, 0)),
            ("enter on the number pad", (0x0D, 0x1C, 2), (0x0D, 0x1C, 0x01)),
            ("left shift", (0x10, 0x2A, 0), (0xA0, 0x2A, 0)),
            ("right shift", (0x10, 0x36, 0), (0xA1, 0x36, 0)),
            ("right shift up", (0x10, 0x36, 1), (0xA1, 0x36, 0x80)),
            ("left control", (0x11, 0x1D, 0), (0xA2, 0x1D, 0)),
            ("right control", (0x11, 0x1D, 2), (0xA3, 0x1D, 0x01)),
            ("left alt", (0x12, 0x38, 0), (0xA4, 0x38, 0)),
            ("right alt", (0x12, 0x38, 2), (0xA5, 0x38, 0x01)),
            ("right alt up", (0x12, 0x38, 3), (0xA5, 0x38, 0x81)),
            ("left win", (0x5B, 0x5B, 2), (0x5B, 0x5B, 0x01)),
            ("shift without a scan code", (0x10, 0, 0), (0x10, 0, 0)),
            ("right control without a scan code", (0x11, 0, 2), (0xA3, 0, 0x01)),
            ("caps lock as control", (0x11, 0x3A, 0), (0x11, 0x3A, 0)),
            ("f18 without a scan code", (0x81, 0, 0), (0x81, 0, 0)),
            ("num lock", (0x90, 0x45, 0), (0x90, 0x45, 0x01)),
            ("pause", (0x13, 0x1D, 4), (0x13, 0x45, 0)),
            ("pause up", (0x13, 0x1D, 5), (0x13, 0x45, 0x80)),
            ("control and pause", (0x03, 0x46, 2), (0x03, 0x46, 0x01)),
            ("print screen", (0x2C, 0x37, 2), (0x2C, 0x37, 0x01)),
            ("alt and print screen", (0x2C, 0x54, 0), (0x2C, 0x54, 0)),
        ];
        for (name, (virtual_key, scan_code, prefix), (key, code, flags)) in cases {
            assert_eq!(translate(&key_event(virtual_key, scan_code, prefix)), [Event::Key { key, scan_code: code, flags }], "{name}");
        }
    }

    #[test]
    fn keys_that_nobody_pressed_are_left_out() {
        let cases = [
            ("shift around an arrow", (0xFF, 0x2A, 2)),
            ("its end", (0xFF, 0x2A, 3)),
            ("the same without a virtual key", (0, 0x2A, 2)),
            ("second half of pause", (0xFF, 0x45, 0)),
            ("too many keys", (0xFF, 0xFF, 0)),
            ("control of alt gr", (0x11, 0x38, 2)),
            ("its end", (0x11, 0x38, 3)),
            ("shift of the number pad", (0x10, 0x47, 0)),
            ("shift pressed again for w", (0x10, 0x11, 0)),
            ("the same when w goes up", (0x10, 0x11, 1)),
        ];
        for (name, (virtual_key, scan_code, prefix)) in cases {
            assert!(translate(&key_event(virtual_key, scan_code, prefix)).is_empty(), "{name}");
        }
    }

    #[test]
    fn the_number_pad_lifts_shift_until_it_is_pressed_again() {
        let lifts = |virtual_key, scan_code, prefix, message: u32| {
            let mut input = key_event(virtual_key, scan_code, prefix);
            input[32..36].copy_from_slice(&message.to_ne_bytes());
            lifts_shift(&input)
        };
        assert_eq!(lifts(0x10, 0x47, 0, 0x101), Some(true));
        assert_eq!(lifts(0x10, 0x53, 0, 0x105), Some(true));
        assert_eq!(lifts(0x10, 0x47, 1, 0x100), Some(false));
        assert_eq!(lifts(0x10, 0x11, 0, 0x100), Some(false));
        assert_eq!(lifts(0x10, 0x2A, 1, 0x101), Some(false));
        assert_eq!(lifts(0x24, 0x47, 1, 0x101), None);
        assert_eq!(lifts_shift(&mouse_event(0x10, 0)), None);
    }

    #[test]
    fn each_changed_button_is_an_event() {
        let button = |message, button: u32| Event::Button { message, data: button << 16 };
        assert_eq!(translate(&mouse_event(0x10, 0)), [button(0x207, 0)]);
        assert_eq!(translate(&mouse_event(0x20, 0)), [button(0x208, 0)]);
        assert_eq!(translate(&mouse_event(0x40, 0)), [button(0x20B, 1)]);
        assert_eq!(translate(&mouse_event(0x80, 0)), [button(0x20C, 1)]);
        assert_eq!(translate(&mouse_event(0x100, 0)), [button(0x20B, 2)]);
        assert_eq!(translate(&mouse_event(0x200, 0)), [button(0x20C, 2)]);
        assert_eq!(translate(&mouse_event(0x01 | 0x10 | 0x80 | 0x100 | 0x400, 120)), [button(0x207, 0), button(0x20C, 1), button(0x20B, 2)]);
        for other in [0, 0x01, 0x02, 0x04, 0x08, 0x400, 0x800] {
            assert!(translate(&mouse_event(other, 120)).is_empty());
        }
    }

    #[test]
    fn unknown_and_short_events_are_empty() {
        let mut other_device = key_event(0x41, 0x1E, 0);
        other_device[0] = 2;
        assert!(translate(&other_device).is_empty());
        assert!(translate(&mouse_event(0x10, 0)[..28]).is_empty());
        assert!(translate(&[]).is_empty());
    }

    #[test]
    fn scan_codes_tell_the_arrows_from_the_number_pad() {
        let codes = [0x20, 0x26, 0x68, 0xA3, 0x13, 0x90, 0xFF].map(|key| loom_shortcuts_scan_code(key));
        assert_eq!(codes, [0x39, 0xE048, 0x48, 0xE01D, 0x45, 0xE045, 0]);
    }
}
