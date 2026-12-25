use super::*;
use crate::desktop::{media, panes::loom_host_open_window, place};
use gpui::{AnyWindowHandle, AppContext, QuitMode, TestAppContext, TestBackgroundExecutorExt as _, VisualTestContext, px, size};

struct Kept;

impl Drop for Kept {
    fn drop(&mut self) {
        HIDDEN.take();
        WANTED.set(false);
        QUITS.set(false);
        ASKED.set(false);
        WAITS.set(None);
        ICON.store(false, Ordering::Relaxed);
    }
}

fn open(run: impl FnOnce(&mut TestAppContext, AnyWindowHandle)) {
    let _guard = media::tests::exclusive();
    let _kept = Kept;
    let mut cx = TestAppContext::builder().with_text_system(gpui_platform::current_text_system()).build();
    cx.update(|cx| cx.set_quit_mode(QuitMode::LastWindowClosed));
    let first = cx.open_window(size(px(480.), px(320.)), window::screen_view).into();
    cx.run_until_parked();
    (WANTED.set(true), ICON.store(true, Ordering::Relaxed));
    run(&mut cx, first);
}

fn closes(cx: &mut TestAppContext, window: AnyWindowHandle) -> bool {
    VisualTestContext::from_window(window, cx).simulate_close()
}

fn ask(cx: &mut TestAppContext, window: AnyWindowHandle) {
    cx.update_window(window, |_, window, cx| {
        panes::enter(window);
        window::settle(window, cx);
    })
    .unwrap();
    cx.update(settle);
    cx.run_until_parked();
}

#[test]
fn the_main_window_hides_only_when_wanted_and_with_an_icon() {
    for (wanted, icon) in [(false, false), (true, false), (false, true), (true, true)] {
        open(|cx, main| {
            (WANTED.set(wanted), ICON.store(icon, Ordering::Relaxed));
            assert_eq!(closes(cx, main), !(wanted && icon));
            assert_eq!(is_hidden(), wanted && icon);
        });
    }
}

#[test]
fn a_hidden_window_that_is_asked_again_closes() {
    open(|cx, main| {
        assert!(!closes(cx, main));
        assert!(closes(cx, main));
    });
}

#[test]
fn another_window_closes_and_the_main_one_stays_hidden() {
    open(|cx, main| {
        loom_host_open_window(1, c"Other".into(), 200., 100.);
        cx.update(window::open_asked);
        cx.run_until_parked();
        let other = panes::handle(1).unwrap();
        assert!(!closes(cx, main));
        assert!(closes(cx, other));
        assert!(is_hidden());
    });
}

#[test]
fn activating_the_program_brings_the_window_back() {
    for from_other in [false, true] {
        open(|cx, main| {
            loom_host_open_window(1, c"Other".into(), 200., 100.);
            cx.update(window::open_asked);
            cx.run_until_parked();
            let asked = if from_other { panes::handle(1).unwrap() } else { main };
            assert!(!closes(cx, main));
            cx.update_window(asked, |_, window, _| panes::enter(window)).unwrap();
            window::loom_host_activate_main();
            ask(cx, asked);
            assert!(!is_hidden());
            assert!(cx.update_window(main, |_, window, _| window.is_window_active()).unwrap());
        });
    }
}

#[test]
fn activating_a_second_window_leaves_the_main_one_in_the_tray() {
    open(|cx, main| {
        loom_host_open_window(1, c"Other".into(), 200., 100.);
        cx.update(window::open_asked);
        cx.run_until_parked();
        let other = panes::handle(1).unwrap();
        assert!(!closes(cx, main));
        cx.update_window(other, |_, window, _| panes::enter(window)).unwrap();
        window::loom_host_activate();
        ask(cx, other);
        assert!(is_hidden());
        assert!(cx.update_window(other, |_, window, _| window.is_window_active()).unwrap());
        cx.update_window(main, |_, window, _| panes::enter(window)).unwrap();
        window::loom_host_activate();
        ask(cx, main);
        assert!(!is_hidden());
    });
}

#[test]
fn the_window_comes_back_when_the_setting_goes() {
    open(|cx, main| {
        assert!(!closes(cx, main));
        ask(cx, main);
        assert!(is_hidden());
        loom_host_stay_in_tray(false);
        ask(cx, main);
        assert!(!is_hidden());
        assert!(closes(cx, main));
    });
}

#[test]
fn a_panel_may_start_again_but_without_an_icon_the_window_comes_back() {
    for returns in [true, false] {
        open(|cx, main| {
            assert!(!closes(cx, main));
            icon_shown(false);
            ask(cx, main);
            assert!(is_hidden());
            if returns {
                icon_shown(true);
                ask(cx, main);
            }
            cx.executor().advance_clock(PATIENCE);
            cx.run_until_parked();
            assert_eq!(is_hidden(), returns);
        });
    }
}

#[test]
fn an_activation_that_arrives_late_does_not_show_a_hidden_window() {
    open(|cx, main| {
        assert!(!closes(cx, main));
        cx.update_window(main, |_, window, _| {
            window.activate_window();
            seen(MAIN, window);
        })
        .unwrap();
        cx.run_until_parked();
        assert!(is_hidden());
        window::loom_host_activate();
        ask(cx, main);
        assert!(!is_hidden());
    });
}

#[test]
fn a_program_that_quits_lets_its_window_close() {
    open(|cx, main| {
        window::loom_host_quit();
        assert!(closes(cx, main));
        assert!(!is_hidden());
    });
}

#[cfg(target_os = "linux")]
#[test]
fn a_window_whose_screen_went_comes_back_on_another() {
    open(|cx, _| {
        cx.update(|cx| {
            let screen = cx.primary_display().unwrap().visible_bounds();
            let kept = Bounds::new(screen.origin, size(px(300.), px(200.)));
            let lost = Bounds::new(gpui::point(screen.right() + px(50.), px(40.)), kept.size);
            assert_eq!(place::on_screen(kept, cx), kept);
            assert_eq!(place::on_screen(lost, cx), Bounds::centered_at(screen.center(), kept.size));
        });
    });
}

#[test]
fn a_program_that_quits_does_not_show_its_window_again() {
    open(|cx, main| {
        assert!(!closes(cx, main));
        window::loom_host_quit();
        icon_shown(false);
        cx.update(settle);
        assert!(is_hidden());
        ask(cx, main);
    });
}

#[test]
fn a_hidden_window_keeps_the_place_it_had() {
    thread_local! {
        static GOT: Cell<u32> = const { Cell::new(0) };
    }
    extern "C" fn changed(_: place::LoomWindowPlace) {
        GOT.update(|got| got + 1);
    }
    open(|cx, main| {
        place::loom_host_on_place(changed);
        assert!(!closes(cx, main));
        GOT.set(0);
        for (shown, reports) in [(false, 0), (true, 1)] {
            if shown {
                HIDDEN.take();
            }
            cx.update_window(main, |_, window, cx| {
                window.toggle_fullscreen();
                place::report(window, cx);
            })
            .unwrap();
            assert_eq!(GOT.get(), reports);
        }
        place::forget();
    });
}
