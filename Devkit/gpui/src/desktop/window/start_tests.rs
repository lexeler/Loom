use super::{REFUSED, loom_host_run, open_asked, opened, panes, place, refuse, screen_view};
use crate::desktop::media;
use gpui::{Task, TestAppContext, px, size};
use std::{
    cell::Cell,
    env,
    io::Read as _,
    process::{Command, Stdio},
    rc::Rc,
    thread,
    time::{Duration, Instant},
};

const PATIENCE: Duration = Duration::from_secs(30);
const CHILD: &str = "LOOM_START_WITHOUT_DISPLAY";

extern "C" fn frame(_: f32, _: f32, _: f32, _: f64) {}
extern "C" fn mouse(_: u32, _: f32, _: f32, _: u32, _: u32, _: u32) {}
extern "C" fn scroll(_: f32, _: f32, _: f32, _: f32, _: bool) {}
extern "C" fn key(_: u32, _: u32, _: u32) {}

#[test]
fn a_start_without_a_display_ends_and_names_the_reason() {
    if env::var_os(CHILD).is_some() {
        assert!(!loom_host_run(c"Nobody sees it".into(), 480., 320., frame, mouse, scroll, key));
        return;
    }
    let (_, module) = module_path!().split_once("::").unwrap();
    let mut child = Command::new(env::current_exe().unwrap())
        .args(["--exact", "--nocapture"])
        .arg(format!("{module}::a_start_without_a_display_ends_and_names_the_reason"))
        .env(CHILD, "1")
        .env_remove("DISPLAY")
        .env_remove("WAYLAND_DISPLAY")
        .env_remove("WAYLAND_SOCKET")
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    let end = Instant::now() + PATIENCE;
    let status = loop {
        if let Some(status) = child.try_wait().unwrap() {
            break status;
        }
        if Instant::now() > end {
            child.kill().unwrap();
            child.wait().unwrap();
            panic!("the program still runs without a window");
        }
        thread::sleep(Duration::from_millis(20));
    };
    let mut said = String::new();
    child.stderr.take().unwrap().read_to_string(&mut said).unwrap();
    assert!(status.success(), "{said}");
    assert!(said.contains("Loom window: there is no display"), "{said}");
}

fn quits(cx: &TestAppContext) -> Rc<Cell<bool>> {
    let quits = Rc::new(Cell::new(false));
    let seen = quits.clone();
    cx.update(|cx| {
        cx.on_app_quit(move |_| {
            seen.set(true);
            async {}
        })
        .detach();
    });
    quits
}

fn no_graphics<T>() -> gpui::Result<T> {
    Err(std::io::Error::other("no graphics").into())
}

#[test]
fn a_window_that_fails_to_open_ends_the_run() {
    let cx = TestAppContext::builder().build();
    let quits = quits(&cx);
    REFUSED.set(false);
    let mut app = cx.to_async();
    assert!(cx.foreground_executor().block_on(opened(Task::ready(no_graphics()), &mut app)).is_none());
    cx.update(refuse);
    cx.run_until_parked();
    assert!(REFUSED.get() && quits.get());
}

#[test]
fn a_later_window_that_fails_to_open_ends_the_run_only_when_no_other_is_left() {
    let _guard = media::tests::exclusive();
    let broken = Rc::new(Cell::new(false));
    let breaks = broken.clone();
    let mut cx = TestAppContext::builder()
        .with_text_system(gpui_platform::current_text_system())
        .with_renderer_factory(move || if breaks.get() { no_graphics() } else { Ok(None) })
        .build();
    let quits = quits(&cx);
    REFUSED.set(false);
    cx.open_window(size(px(480.), px(320.)), screen_view);
    broken.set(true);
    let ask = |floats: bool| {
        panes::loom_host_open_window(7, c"Late".into(), 200., 100.);
        place::loom_host_place_window(7, place::LoomWindowPlace { state: 0, x: 10., y: 10., width: 200., height: 100. });
        if floats {
            place::loom_host_float_window(7);
        }
    };
    for floats in [false, true] {
        ask(floats);
        cx.update(open_asked);
        cx.run_until_parked();
        assert!(!panes::is_opening() && !panes::is_open(7));
        assert!(!REFUSED.get() && !quits.get());
    }
    ask(true);
    cx.update(|cx| {
        open_asked(cx);
        panes::each_open(cx, |_, window| window.remove_window());
    });
    cx.run_until_parked();
    assert!(panes::windows().is_empty());
    assert!(REFUSED.get() && quits.get());
}
