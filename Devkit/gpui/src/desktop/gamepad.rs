#[cfg(target_os = "linux")]
#[path = "gamepad/linux.rs"]
mod source;
#[cfg(target_os = "windows")]
#[path = "gamepad/windows.rs"]
mod source;

use super::{field, held_keys, panes};
use futures::{StreamExt, channel::mpsc};
use gpui::{App, KeyDownEvent, KeyUpEvent, Keystroke, Modifiers, PlatformInput};
use safer_ffi::prelude::*;
use std::{
    cell::{Cell, RefCell},
    collections::HashMap,
};

const NAMES: [&str; 9] = ["left", "right", "up", "down", "space", "escape", "x", "y", "enter"];
const PRESSED: f32 = 0.5;
const RELEASED: f32 = 0.35;

#[derive(Clone, Copy)]
enum Key {
    Left,
    Right,
    Up,
    Down,
    Space,
    Escape,
    X,
    Y,
    Enter,
}

#[derive(Clone, Copy)]
enum Axis {
    Across,
    Down,
}

#[derive(Default)]
struct Pad {
    buttons: u16,
    cross: u16,
    stick: u16,
}

impl Pad {
    fn button(&mut self, key: Key, is_down: bool) {
        set(&mut self.buttons, key, is_down);
    }

    fn cross(&mut self, axis: Axis, value: f32) {
        push(&mut self.cross, axis, value);
    }

    fn stick(&mut self, axis: Axis, value: f32) {
        push(&mut self.stick, axis, value);
    }
}

fn set(held: &mut u16, key: Key, is_down: bool) {
    let bit = 1 << key as u16;
    *held = if is_down { *held | bit } else { *held & !bit };
}

fn push(held: &mut u16, axis: Axis, value: f32) {
    let (low, high) = match axis {
        Axis::Across => (Key::Left, Key::Right),
        Axis::Down => (Key::Up, Key::Down),
    };
    for (key, value) in [(low, -value), (high, value)] {
        let is_held = *held & 1 << key as u16 != 0;
        set(held, key, value >= if is_held { RELEASED } else { PRESSED });
    }
}

struct Pads<Id> {
    pads: HashMap<Id, Pad>,
    keys: u16,
    changed: mpsc::UnboundedSender<u16>,
}

impl<Id: Eq + std::hash::Hash> Pads<Id> {
    fn new(changed: mpsc::UnboundedSender<u16>) -> Self {
        Self { pads: HashMap::new(), keys: 0, changed }
    }

    fn change(&mut self, id: Id, change: impl FnOnce(&mut Pad)) {
        change(self.pads.entry(id).or_default());
        self.report();
    }

    fn remove(&mut self, id: &Id) {
        self.pads.remove(id);
        self.report();
    }

    fn report(&mut self) {
        let keys = self.pads.values().fold(0, |keys, pad| keys | pad.buttons | pad.cross | pad.stick);
        if std::mem::replace(&mut self.keys, keys) != keys {
            let _ = self.changed.unbounded_send(keys);
        }
    }
}

struct Link {
    changed: mpsc::UnboundedSender<u16>,
    received: Option<mpsc::UnboundedReceiver<u16>>,
}

thread_local! {
    static PLAYS: Cell<Option<extern "C" fn() -> bool>> = const { Cell::new(None) };
    static KEYS: Cell<u16> = const { Cell::new(0) };
    static LINK: RefCell<Link> = RefCell::new({
        let (changed, received) = mpsc::unbounded();
        Link { changed, received: Some(received) }
    });
}

pub fn watch(cx: &mut App) {
    let Some(mut received) = LINK.with_borrow_mut(|link| link.received.take()) else { return };
    cx.spawn(async move |cx| {
        while let Some(keys) = received.next().await {
            cx.update(|cx| play(keys, cx));
        }
    })
    .detach();
}

fn play(keys: u16, cx: &mut App) {
    let changed = KEYS.replace(keys) ^ keys;
    let Some(window) = cx.active_window() else { return };
    let _ = window.update(cx, |_, window, cx| {
        panes::enter(window);
        let named = |bits: u16| NAMES.iter().enumerate().filter(move |(at, _)| bits & 1 << at != 0).map(|(_, name)| *name);
        for name in named(changed & !keys) {
            if held_keys::holds(name) {
                window.dispatch_event(PlatformInput::KeyUp(KeyUpEvent { keystroke: keystroke(name) }), cx);
            }
        }
        for name in named(changed & keys) {
            if !field::active() && !held_keys::holds(name) && PLAYS.get().is_some_and(|plays| plays()) {
                let press = KeyDownEvent { keystroke: keystroke(name), is_held: false, prefer_character_input: false };
                window.dispatch_event(PlatformInput::KeyDown(press), cx);
            }
        }
    });
}

fn keystroke(name: &str) -> Keystroke {
    let key_char = (name.len() == 1).then(|| name.to_owned());
    Keystroke { modifiers: Modifiers::none(), key: name.to_owned(), key_char }
}

#[ffi_export]
pub fn loom_host_on_gamepad(plays: extern "C" fn() -> bool) {
    if PLAYS.replace(Some(plays)).is_none() {
        let pads = Pads::new(LINK.with_borrow(|link| link.changed.clone()));
        let _ = std::thread::Builder::new().name("gamepads".into()).spawn(move || source::run(pads));
    }
}

#[cfg(all(test, feature = "capture"))]
mod tests {
    use super::*;
    use crate::desktop::{media, window};
    use gpui::{TestAppContext, VisualTestContext, px, size};

    thread_local! {
        static HEARD: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
        static IS_GAME: Cell<bool> = const { Cell::new(true) };
    }

    extern "C" fn frame(_: f32, _: f32, _: f32, _: f64) {}
    extern "C" fn mouse(_: u32, _: f32, _: f32, _: u32, _: u32, _: u32) {}
    extern "C" fn scroll(_: f32, _: f32, _: f32, _: f32, _: bool) {}
    extern "C" fn key(_: u32, code: u32, _: u32) {
        HEARD.with_borrow_mut(|heard| heard.push(format!("+{code}")));
    }
    extern "C" fn released(_: char_p::Raw) {
        HEARD.with_borrow_mut(|heard| heard.push("-".to_owned()));
    }
    extern "C" fn plays() -> bool {
        IS_GAME.get()
    }

    fn bits(keys: &[Key]) -> u16 {
        keys.iter().fold(0, |bits, key| bits | 1 << *key as u16)
    }

    fn sent(received: &mut mpsc::UnboundedReceiver<u16>) -> Vec<u16> {
        std::iter::from_fn(|| received.try_recv().ok()).collect()
    }

    fn with_window(run: impl FnOnce(&mut VisualTestContext)) {
        let _guard = media::tests::exclusive();
        window::install_hooks(frame, mouse, scroll, key);
        held_keys::loom_host_on_key_up(released);
        PLAYS.set(Some(plays));
        KEYS.set(0);
        IS_GAME.set(true);
        HEARD.take();
        let mut cx = TestAppContext::builder().with_text_system(gpui_platform::current_text_system()).build();
        let handle = cx.open_window(size(px(480.), px(320.)), window::screen_view);
        let mut visual = VisualTestContext::from_window(handle.into(), &cx);
        visual.update(|window, cx| {
            window.activate_window();
            window.draw(cx).clear(cx);
        });
        visual.run_until_parked();
        run(&mut visual);
        held_keys::forget();
        PLAYS.set(None);
    }

    fn hear(visual: &mut VisualTestContext, keys: &[Key]) -> Vec<String> {
        visual.cx.update(|cx| play(bits(keys), cx));
        visual.run_until_parked();
        HEARD.take()
    }

    #[test]
    fn a_stick_presses_past_the_middle_and_releases_later() {
        let mut pad = Pad::default();
        let mut stick = |across, down| {
            pad.stick(Axis::Across, across);
            pad.stick(Axis::Down, down);
            pad.stick
        };
        assert_eq!(stick(0.49, -0.49), 0);
        assert_eq!(stick(0.5, 0.), bits(&[Key::Right]));
        assert_eq!(stick(0.36, 0.), bits(&[Key::Right]));
        assert_eq!(stick(0.34, 0.), 0);
        assert_eq!(stick(0.36, 0.), 0);
        assert_eq!(stick(-0.7, -0.7), bits(&[Key::Left, Key::Up]));
        assert_eq!(stick(1., f32::NAN), bits(&[Key::Right]));
    }

    #[test]
    fn a_key_stays_down_until_every_pad_and_every_part_lets_go() {
        let (changed, mut received) = mpsc::unbounded();
        let mut pads = Pads::new(changed);
        pads.change(1, |pad| pad.button(Key::Left, true));
        pads.change(1, |pad| pad.stick(Axis::Across, -1.));
        pads.change(2, |pad| pad.cross(Axis::Across, -1.));
        pads.change(1, |pad| pad.button(Key::Left, false));
        pads.change(1, |pad| pad.stick(Axis::Across, 0.));
        assert_eq!(sent(&mut received), [bits(&[Key::Left])]);
        pads.change(2, |pad| pad.button(Key::Space, true));
        pads.remove(&2);
        pads.remove(&2);
        assert_eq!(sent(&mut received), [bits(&[Key::Left, Key::Space]), 0]);
    }

    #[test]
    fn a_game_hears_a_pad_as_keys() {
        with_window(|visual| {
            assert_eq!(hear(visual, &[Key::Left, Key::Space]), ["+3", "+17"]);
            assert_eq!(hear(visual, &[Key::Right, Key::Space]), ["-", "+4"]);
            assert!(!held_keys::holds("left") && held_keys::holds("right") && held_keys::holds("space"));
            assert_eq!(hear(visual, &[]), ["-", "-"]);
            hear(visual, &[Key::X]);
            assert!(held_keys::holds("x"));
            assert_eq!(hear(visual, &[]), ["-"]);
        });
    }

    #[test]
    fn only_a_game_hears_a_press_and_every_press_is_released() {
        with_window(|visual| {
            IS_GAME.set(false);
            assert!(hear(visual, &[Key::Left]).is_empty());
            IS_GAME.set(true);
            assert!(hear(visual, &[]).is_empty());
            assert_eq!(hear(visual, &[Key::Left]), ["+3"]);
            IS_GAME.set(false);
            assert_eq!(hear(visual, &[Key::Up]), ["-"]);
        });
    }

    #[test]
    fn a_window_in_the_background_lets_go_and_hears_nothing() {
        with_window(|visual| {
            assert_eq!(hear(visual, &[Key::Left]), ["+3"]);
            visual.deactivate_window();
            assert_eq!(HEARD.take(), ["-"]);
            assert!(hear(visual, &[Key::Left, Key::Space]).is_empty());
            assert!(hear(visual, &[]).is_empty());
        });
    }
}
