use super::{field, window};
use gpui::Modifiers;
use safer_ffi::prelude::*;
use std::cell::Cell;

pub const DOWN: u32 = 0;
pub const UP: u32 = 1;
pub const MODIFIERS: u32 = 2;

#[derive(Clone, Copy)]
struct Hooks {
    begin: extern "C" fn(u32, char_p::Raw, char_p::Raw, u32, bool) -> bool,
    end: extern "C" fn(),
    lost: extern "C" fn(),
}

thread_local! {
    static HOOKS: Cell<Option<Hooks>> = const { Cell::new(None) };
}

pub struct Scope {
    pub swallowed: bool,
    end: Option<extern "C" fn()>,
}

impl Drop for Scope {
    fn drop(&mut self) {
        if let Some(end) = self.end {
            end();
        }
    }
}

pub fn begin(kind: u32, key: &str, text: Option<&str>, modifiers: Modifiers, repeated: bool) -> Scope {
    let idle = Scope { swallowed: false, end: None };
    let Some(hooks) = HOOKS.get() else { return idle };
    let (Some(key), Some(text)) = (field::sanitized_c_box(key), field::sanitized_c_box(text.unwrap_or_default())) else { return idle };
    let swallowed = (hooks.begin)(kind, key.as_ref().into(), text.as_ref().into(), window::mask(modifiers), repeated);
    Scope { swallowed, end: Some(hooks.end) }
}

pub fn lost() {
    if let Some(hooks) = HOOKS.get() {
        (hooks.lost)();
    }
}

#[ffi_export]
pub fn loom_host_on_input(begin: extern "C" fn(u32, char_p::Raw, char_p::Raw, u32, bool) -> bool, end: extern "C" fn(), lost: extern "C" fn()) {
    HOOKS.set(Some(Hooks { begin, end, lost }));
}

#[cfg(all(test, feature = "capture"))]
mod tests {
    use super::*;
    use crate::desktop::{media, window};
    use gpui::{KeyDownEvent, KeyUpEvent, Keystroke, ModifiersChangedEvent, PlatformInput, TestAppContext, VisualTestContext, px, size};
    use std::cell::RefCell;

    #[derive(Debug, PartialEq)]
    enum Got {
        Begin(u32, u32, bool),
        Handled,
        End,
    }

    thread_local! {
        static GOT: RefCell<Vec<Got>> = RefCell::default();
        static SWALLOW: Cell<bool> = const { Cell::new(false) };
        static LOST: Cell<u32> = const { Cell::new(0) };
    }

    extern "C" fn frame(_: f32, _: f32, _: f32, _: f64) {}
    extern "C" fn mouse(_: u32, _: f32, _: f32, _: u32, _: u32, _: u32) {}
    extern "C" fn scroll(_: f32, _: f32, _: f32, _: f32, _: bool) {}
    extern "C" fn key(_: u32, _: u32, _: u32) {
        GOT.with_borrow_mut(|got| got.push(Got::Handled));
    }
    extern "C" fn begun(kind: u32, _: char_p::Raw, _: char_p::Raw, modifiers: u32, repeated: bool) -> bool {
        GOT.with_borrow_mut(|got| got.push(Got::Begin(kind, modifiers, repeated)));
        SWALLOW.get()
    }
    extern "C" fn ended() {
        GOT.with_borrow_mut(|got| got.push(Got::End));
    }
    extern "C" fn lost_focus() {
        LOST.set(LOST.get() + 1);
    }

    fn with_window(run: impl FnOnce(&mut VisualTestContext)) {
        let _guard = media::tests::exclusive();
        window::install_hooks(frame, mouse, scroll, key);
        loom_host_on_input(begun, ended, lost_focus);
        GOT.take();
        SWALLOW.set(false);
        let mut cx = TestAppContext::builder().with_text_system(gpui_platform::current_text_system()).build();
        let handle = cx.open_window(size(px(480.), px(320.)), window::screen_view);
        let mut visual = VisualTestContext::from_window(handle.into(), &cx);
        visual.update(|window, cx| {
            window.activate_window();
            window.draw(cx).clear(cx);
        });
        visual.run_until_parked();
        run(&mut visual);
        HOOKS.set(None);
    }

    fn send(visual: &mut VisualTestContext, input: PlatformInput) {
        visual.update(|window, cx| window.dispatch_event(input, cx));
    }

    fn down(stroke: &'static str, is_held: bool) -> PlatformInput {
        PlatformInput::KeyDown(KeyDownEvent { keystroke: Keystroke::parse(stroke).unwrap(), is_held, prefer_character_input: false })
    }

    #[test]
    fn a_key_is_offered_before_the_screen_and_the_scope_closes_after_it() {
        with_window(|visual| {
            send(visual, down("shift-left", false));
            send(visual, down("down", true));
            assert_eq!(GOT.take(), [Got::Begin(DOWN, 1, false), Got::Handled, Got::End, Got::Begin(DOWN, 0, true), Got::Handled, Got::End]);
        });
    }

    #[test]
    fn a_swallowed_key_never_reaches_the_screen() {
        with_window(|visual| {
            SWALLOW.set(true);
            send(visual, down("left", false));
            send(visual, PlatformInput::KeyUp(KeyUpEvent { keystroke: Keystroke::parse("left").unwrap() }));
            assert_eq!(GOT.take(), [Got::Begin(DOWN, 0, false), Got::End, Got::Begin(UP, 0, false), Got::End]);
        });
    }

    #[test]
    fn a_key_release_and_a_change_of_modifiers_are_offered_too() {
        with_window(|visual| {
            send(visual, PlatformInput::KeyUp(KeyUpEvent { keystroke: Keystroke::parse("ctrl-a").unwrap() }));
            send(visual, PlatformInput::ModifiersChanged(ModifiersChangedEvent { modifiers: Modifiers::control(), capslock: Default::default() }));
            assert_eq!(GOT.take(), [Got::Begin(UP, 18, false), Got::End, Got::Begin(MODIFIERS, 18, false), Got::End]);
        });
    }

    #[test]
    fn nothing_is_offered_without_hooks() {
        let _guard = media::tests::exclusive();
        HOOKS.set(None);
        let scope = begin(DOWN, "a", None, Modifiers::none(), false);
        assert!(!scope.swallowed);
        lost();
        assert_eq!(LOST.get(), 0);
    }

    #[test]
    fn losing_the_window_is_reported() {
        let _guard = media::tests::exclusive();
        loom_host_on_input(begun, ended, lost_focus);
        LOST.set(0);
        lost();
        assert_eq!(LOST.take(), 1);
        HOOKS.set(None);
    }
}
