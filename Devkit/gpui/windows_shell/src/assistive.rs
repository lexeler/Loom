use super::APARTMENT;
use std::{
    cell::RefCell,
    rc::Rc,
    sync::{LazyLock, OnceLock, mpsc},
    thread::{self, JoinHandle},
};
use windows::{
    Win32::{
        Foundation::{ERROR_CLASS_ALREADY_EXISTS, GetLastError, HWND, LPARAM, LRESULT, WPARAM},
        System::Threading::GetCurrentProcessId,
        UI::{
            Accessibility::{
                NotificationKind_Other, NotificationProcessing_MostRecent, UiaHostProviderFromHwnd,
                UiaRaiseNotificationEvent,
            },
            WindowsAndMessaging::{
                CreateWindowExW, DefWindowProcW, DestroyWindow, DispatchMessageW, GetForegroundWindow,
                GetMessageW, GetWindowThreadProcessId, IsWindow, MSG, PostMessageW, PostQuitMessage,
                RegisterClassW, SPI_GETSCREENREADER, SPI_SETSCREENREADER,
                SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS, SystemParametersInfoW, WINDOW_STYLE, WM_CLOSE,
                WM_DESTROY, WM_SETTINGCHANGE, WNDCLASSW, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW,
            },
        },
    },
    core::{BOOL, BSTR, PCWSTR, w},
};

pub const MAX_ANNOUNCEMENT_UTF16: usize = 1024;

const ACTIVITY_ID: &str = "loom.announcement";
const WATCH_CLASS: PCWSTR = w!("LoomAssistiveWatch");

static CLASS_REGISTERED: OnceLock<bool> = OnceLock::new();

thread_local! {
    static ON_CHANGE: RefCell<Option<Rc<dyn Fn()>>> = const { RefCell::new(None) };
}

struct ClearHandler;

impl Drop for ClearHandler {
    fn drop(&mut self) {
        ON_CHANGE.with(|slot| *slot.borrow_mut() = None);
    }
}

pub fn screen_reader_flag() -> bool {
    let mut running = BOOL(0);
    let ok = unsafe {
        SystemParametersInfoW(
            SPI_GETSCREENREADER,
            0,
            Some((&mut running as *mut BOOL).cast()),
            SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0),
        )
    };
    ok.is_ok() && running.as_bool()
}

pub fn is_setting_change(wparam: usize) -> bool {
    wparam == SPI_SETSCREENREADER.0 as usize || wparam == 0
}

pub fn validate_announcement(text: &str) -> Option<&str> {
    if text.contains('\0') {
        return None;
    }
    let trimmed = text.trim();
    if trimmed.is_empty() || trimmed.encode_utf16().count() > MAX_ANNOUNCEMENT_UTF16 {
        return None;
    }
    Some(trimmed)
}

fn window_pid(window: HWND) -> u32 {
    let mut pid = 0u32;
    unsafe { GetWindowThreadProcessId(window, Some(&mut pid)) };
    pid
}

pub fn owned_window(requested: u64) -> Option<HWND> {
    let current = unsafe { GetCurrentProcessId() };
    let candidate = if requested != 0 {
        HWND(requested as _)
    } else {
        unsafe { GetForegroundWindow() }
    };
    if candidate.0.is_null() {
        return None;
    }
    if !unsafe { IsWindow(Some(candidate)) }.as_bool() || window_pid(candidate) != current {
        return None;
    }
    Some(candidate)
}

pub fn announce(window: u64, text: &str) -> bool {
    let Some(text) = validate_announcement(text) else {
        return false;
    };
    let Some(hwnd) = owned_window(window) else {
        return false;
    };
    LazyLock::force(&APARTMENT);
    let Ok(provider) = (unsafe { UiaHostProviderFromHwnd(hwnd) }) else {
        return false;
    };
    let message = BSTR::from(text);
    let activity = BSTR::from(ACTIVITY_ID);
    unsafe {
        UiaRaiseNotificationEvent(
            &provider,
            NotificationKind_Other,
            NotificationProcessing_MostRecent,
            &message,
            &activity,
        )
    }
    .is_ok()
}

fn ensure_watch_class() -> bool {
    *CLASS_REGISTERED.get_or_init(|| {
        let class = WNDCLASSW {
            lpfnWndProc: Some(watch_wndproc),
            lpszClassName: WATCH_CLASS,
            ..Default::default()
        };
        let atom = unsafe { RegisterClassW(&class) };
        atom != 0 || unsafe { GetLastError() } == ERROR_CLASS_ALREADY_EXISTS
    })
}

unsafe extern "system" fn watch_wndproc(
    hwnd: HWND,
    msg: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    match msg {
        WM_SETTINGCHANGE if is_setting_change(wparam.0) => {
            let handler = ON_CHANGE.with(|slot| slot.borrow().clone());
            if let Some(handler) = handler {
                handler();
            }
            LRESULT(0)
        }
        WM_CLOSE => {
            let _ = unsafe { DestroyWindow(hwnd) };
            LRESULT(0)
        }
        WM_DESTROY => {
            unsafe { PostQuitMessage(0) };
            LRESULT(0)
        }
        _ => unsafe { DefWindowProcW(hwnd, msg, wparam, lparam) },
    }
}

pub struct AssistiveWatch {
    hwnd: usize,
    thread: Option<JoinHandle<()>>,
}

impl AssistiveWatch {
    pub fn start(on_change: impl Fn() + Send + 'static) -> Option<Self> {
        if !ensure_watch_class() {
            return None;
        }
        let (ready, started) = mpsc::channel();
        let thread = thread::Builder::new()
            .name("loom-assistive".into())
            .spawn(move || {
                let Ok(hwnd) = (unsafe {
                    CreateWindowExW(
                        WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW,
                        WATCH_CLASS,
                        PCWSTR::null(),
                        WINDOW_STYLE::default(),
                        0,
                        0,
                        0,
                        0,
                        None,
                        None,
                        None,
                        None,
                    )
                }) else {
                    let _ = ready.send(0);
                    return;
                };
                ON_CHANGE.with(|slot| *slot.borrow_mut() = Some(Rc::new(on_change)));
                let _clear = ClearHandler;
                if ready.send(hwnd.0 as usize).is_err() {
                    let _ = unsafe { DestroyWindow(hwnd) };
                    return;
                }
                let mut message = MSG::default();
                while unsafe { GetMessageW(&mut message, None, 0, 0) }.0 > 0 {
                    unsafe { DispatchMessageW(&message) };
                }
                if unsafe { IsWindow(Some(hwnd)) }.as_bool() {
                    let _ = unsafe { DestroyWindow(hwnd) };
                }
            })
            .ok()?;
        match started.recv().ok() {
            Some(hwnd) if hwnd != 0 => Some(Self {
                hwnd,
                thread: Some(thread),
            }),
            _ => {
                let _ = thread.join();
                None
            }
        }
    }

    #[cfg(test)]
    pub fn hwnd(&self) -> HWND {
        HWND(self.hwnd as _)
    }
}

impl Drop for AssistiveWatch {
    fn drop(&mut self) {
        let hwnd = HWND(self.hwnd as _);
        let _ = unsafe { PostMessageW(Some(hwnd), WM_CLOSE, WPARAM(0), LPARAM(0)) };
        if let Some(thread) = self.thread.take()
            && thread.thread().id() != thread::current().id()
        {
            let _ = thread.join();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{
        sync::{
            Arc,
            atomic::{AtomicUsize, Ordering},
        },
        time::Duration,
    };
    use windows::Win32::UI::WindowsAndMessaging::{
        GetDesktopWindow, SPI_SETDESKWALLPAPER, SendMessageW,
    };

    struct TestWindow(HWND);

    impl TestWindow {
        fn new() -> Self {
            let hwnd = unsafe {
                CreateWindowExW(
                    WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW,
                    w!("STATIC"),
                    w!("Loom assistive test"),
                    WINDOW_STYLE::default(),
                    0,
                    0,
                    64,
                    64,
                    None,
                    None,
                    None,
                    None,
                )
            }
            .expect("create test window");
            Self(hwnd)
        }

        fn raw(&self) -> u64 {
            self.0.0 as u64
        }
    }

    impl Drop for TestWindow {
        fn drop(&mut self) {
            let _ = unsafe { DestroyWindow(self.0) };
        }
    }

    #[test]
    fn setting_change_filter_accepts_screen_reader_and_generic_broadcasts() {
        assert!(is_setting_change(SPI_SETSCREENREADER.0 as usize));
        assert!(is_setting_change(0));
        assert!(!is_setting_change(SPI_SETDESKWALLPAPER.0 as usize));
    }

    #[test]
    fn announcement_validation_rejects_empty_nul_and_oversized_text() {
        assert_eq!(validate_announcement("  Message sent \n"), Some("Message sent"));
        assert_eq!(validate_announcement(""), None);
        assert_eq!(validate_announcement("   \t\r\n"), None);
        assert_eq!(validate_announcement("bad\0text"), None);
        let at_limit = "a".repeat(MAX_ANNOUNCEMENT_UTF16);
        assert_eq!(validate_announcement(&at_limit), Some(at_limit.as_str()));
        let over_limit = "a".repeat(MAX_ANNOUNCEMENT_UTF16 + 1);
        assert_eq!(validate_announcement(&over_limit), None);
        let emoji_limit = "😀".repeat(MAX_ANNOUNCEMENT_UTF16 / 2);
        assert_eq!(validate_announcement(&emoji_limit), Some(emoji_limit.as_str()));
        let emoji_over = "😀".repeat(MAX_ANNOUNCEMENT_UTF16 / 2 + 1);
        assert_eq!(validate_announcement(&emoji_over), None);
    }

    #[test]
    fn owned_window_accepts_self_and_refuses_foreign_windows() {
        let own = TestWindow::new();
        assert_eq!(owned_window(own.raw()), Some(own.0));
        let desktop = unsafe { GetDesktopWindow() }.0 as u64;
        assert_eq!(owned_window(desktop), None);
        assert_eq!(owned_window(0xDEAD_BEEF), None);
    }

    #[test]
    fn announce_succeeds_for_owned_window_and_refuses_invalid_or_foreign() {
        let own = TestWindow::new();
        assert!(announce(own.raw(), "Message sent"));
        assert!(!announce(own.raw(), "   "));
        assert!(!announce(own.raw(), "bad\0text"));
        let desktop = unsafe { GetDesktopWindow() }.0 as u64;
        assert!(!announce(desktop, "Message sent"));
        assert!(!announce(0xDEAD_BEEF, "Message sent"));
    }

    #[test]
    fn watch_receives_screen_reader_setting_changes_and_stops_cleanly() {
        let (tx, rx) = mpsc::channel();
        let count = Arc::new(AtomicUsize::new(0));
        let seen = count.clone();
        let watch = AssistiveWatch::start(move || {
            let next = seen.fetch_add(1, Ordering::SeqCst) + 1;
            let _ = tx.send(next);
        })
        .expect("start assistive watch");
        let hwnd = watch.hwnd();
        unsafe {
            SendMessageW(
                hwnd,
                WM_SETTINGCHANGE,
                Some(WPARAM(SPI_SETDESKWALLPAPER.0 as usize)),
                Some(LPARAM(0)),
            );
        }
        assert_eq!(count.load(Ordering::SeqCst), 0);
        unsafe {
            SendMessageW(
                hwnd,
                WM_SETTINGCHANGE,
                Some(WPARAM(SPI_SETSCREENREADER.0 as usize)),
                Some(LPARAM(0)),
            );
        }
        assert_eq!(rx.recv_timeout(Duration::from_secs(5)), Ok(1));
        unsafe {
            SendMessageW(hwnd, WM_SETTINGCHANGE, Some(WPARAM(0)), Some(LPARAM(0)));
        }
        assert_eq!(rx.recv_timeout(Duration::from_secs(5)), Ok(2));
        drop(watch);
        assert!(!unsafe { IsWindow(Some(hwnd)) }.as_bool());
    }

    #[test]
    fn watch_handles_repeated_start_and_stop_cycles() {
        for _ in 0..10 {
            let watch = AssistiveWatch::start(|| {}).expect("start assistive watch");
            let hwnd = watch.hwnd();
            assert!(unsafe { IsWindow(Some(hwnd)) }.as_bool());
            drop(watch);
            assert!(!unsafe { IsWindow(Some(hwnd)) }.as_bool());
        }
    }
}
