use loom_win32_shell::assistive::{AssistiveWatch, announce, screen_reader_is_running};
use safer_ffi::prelude::*;
use std::sync::{Mutex, MutexGuard, PoisonError};

type Changed = extern "C" fn();

static CALLBACK: Mutex<Option<Changed>> = Mutex::new(None);
static WATCH: Mutex<Option<AssistiveWatch>> = Mutex::new(None);

fn lock<T>(mutex: &'static Mutex<T>) -> MutexGuard<'static, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

fn emit_change() {
    let callback = *lock(&CALLBACK);
    if let Some(callback) = callback {
        callback();
    }
}

pub fn notify_access_changed() {
    emit_change();
}

#[ffi_export]
pub fn loom_assistive_screen_reader() -> bool {
    screen_reader_is_running() || super::access::is_active()
}

#[ffi_export]
pub fn loom_assistive_observe(changed: extern "C" fn()) -> bool {
    let previous = lock(&WATCH).take();
    drop(previous);
    *lock(&CALLBACK) = Some(changed);
    let Some(watch) = AssistiveWatch::start(emit_change) else {
        *lock(&CALLBACK) = None;
        return false;
    };
    *lock(&WATCH) = Some(watch);
    true
}

#[ffi_export]
pub fn loom_assistive_stop() {
    *lock(&CALLBACK) = None;
    let previous = lock(&WATCH).take();
    drop(previous);
}

#[ffi_export]
pub fn loom_assistive_announce(window: u64, text: char_p::Ref<'_>) -> bool {
    announce(window, text.to_str())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use winsafe::HWND;

    static CHANGES: AtomicUsize = AtomicUsize::new(0);

    extern "C" fn on_change() {
        CHANGES.fetch_add(1, Ordering::SeqCst);
    }

    #[test]
    fn screen_reader_and_observer_follow_access_activity() {
        let _guard = crate::desktop::media::tests::exclusive();
        CHANGES.store(0, Ordering::SeqCst);
        super::super::access::set_active_for_test(false);
        assert!(loom_assistive_observe(on_change));
        super::super::access::set_active_for_test(true);
        assert!(loom_assistive_screen_reader());
        assert_eq!(CHANGES.load(Ordering::SeqCst), 1);
        super::super::access::set_active_for_test(true);
        assert_eq!(CHANGES.load(Ordering::SeqCst), 1);
        super::super::access::set_active_for_test(false);
        assert_eq!(CHANGES.load(Ordering::SeqCst), 2);
        loom_assistive_stop();
        super::super::access::set_active_for_test(true);
        assert_eq!(CHANGES.load(Ordering::SeqCst), 2);
        super::super::access::set_active_for_test(false);
    }

    #[test]
    fn announce_refuses_foreign_and_invalid_windows() {
        let desktop = HWND::GetDesktopWindow().ptr() as u64;
        let text = char_p::Box::try_from("Unread message".to_owned()).unwrap();
        assert!(!loom_assistive_announce(desktop, text.as_ref()));
        assert!(!loom_assistive_announce(0xDEAD_BEEF, text.as_ref()));
    }
}
