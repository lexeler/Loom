use safer_ffi::prelude::*;
use std::cell::Cell;

thread_local! {
    static CHANGED: Cell<Option<extern "C" fn()>> = const { Cell::new(None) };
}

#[cfg(target_os = "android")]
pub fn watch(cx: &gpui::App) {
    gpui_platform::open_missing_fonts(cx, tell);
}

#[cfg(any(test, target_os = "android"))]
fn tell(letters: &[String]) {
    super::text::outdate(letters);
    if let Some(changed) = CHANGED.get() {
        super::panes::enter_front();
        changed();
        super::panes::share_requests();
        super::window::loom_host_signal();
    }
}

#[ffi_export]
pub fn loom_host_on_fonts(changed: extern "C" fn()) {
    CHANGED.set(Some(changed));
}

#[cfg(test)]
mod tests {
    use super::super::text::{block, install, loom_text_begin, loom_text_end, loom_text_free, loom_text_is_outdated, loom_text_line, loom_text_span};
    use super::*;
    use gpui::TestAppContext;
    use std::rc::Rc;

    thread_local! {
        static TOLD: Cell<u32> = const { Cell::new(0) };
    }

    extern "C" fn told() {
        TOLD.set(TOLD.get() + 1);
    }

    #[test]
    fn new_fonts_are_told_and_only_the_texts_with_their_letters_are_shaped_again() {
        let mut cx = TestAppContext::builder().with_text_system(gpui_platform::current_text_system()).build();
        install(cx.add_empty_window().update(|window, _| window.text_system().clone()));
        loom_host_on_fonts(told);
        let build = |text: &std::ffi::CStr| {
            loom_text_begin();
            loom_text_span(text.into(), c".SystemUIFont".into(), 14., 400., 0, 0x111111ff, 0., 0.);
            loom_text_line(0, text.count_bytes() as u32, false, 0, 0);
            loom_text_end()
        };
        let texts = [c"first \u{e01}\u{e02}", c"second \u{e03}"];
        let before = texts.map(build);
        tell(&["\u{e02}".to_owned()]);
        let after = texts.map(build);
        let is_kept = |index: usize| Rc::ptr_eq(&block(before[index]).unwrap(), &block(after[index]).unwrap());
        assert_eq!([is_kept(0), is_kept(1)], [false, true]);
        assert_eq!(before.map(|id| loom_text_is_outdated(id)), [true, false]);
        assert_eq!(after.map(|id| loom_text_is_outdated(id)), [false, false]);
        assert_eq!(TOLD.get(), 1);
        for id in before.into_iter().chain(after) {
            loom_text_free(id);
        }
    }
}
