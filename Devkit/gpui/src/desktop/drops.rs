use super::{panes, window::settle};
use gpui::{App, DragMoveEvent, ExternalPaths, FileDropEvent, InteractiveElement, MouseButton, Pixels, Point, Window};
use safer_ffi::prelude::*;
use std::{cell::Cell, path::PathBuf};

#[derive(Clone, Copy)]
struct Hooks {
    path: extern "C" fn(char_p::Raw),
    change: extern "C" fn(u32, f32, f32),
}

const MOVED: u32 = 0;
const DROPPED: u32 = 1;
const LEFT: u32 = 2;

thread_local! {
    static HOOKS: Cell<Option<Hooks>> = const { Cell::new(None) };
    static INSIDE: Cell<bool> = const { Cell::new(false) };
}

#[derive(Default)]
pub struct Kept(bool);

pub fn swap(kept: &mut Kept) {
    kept.0 = INSIDE.replace(kept.0);
}

fn enter_paths(paths: &[PathBuf], hooks: Hooks) {
    if INSIDE.replace(true) {
        return;
    }
    for path in paths.iter().filter_map(|p| p.to_str()) {
        if let Ok(path) = char_p::Box::try_from(path.to_owned()) {
            (hooks.path)(path.as_ref().into());
        }
    }
}

fn enter(paths: &ExternalPaths, hooks: Hooks) {
    enter_paths(paths.paths(), hooks);
}

pub fn reset() {
    INSIDE.set(false);
}

fn change(kind: u32, at: Point<Pixels>, window: &mut Window, cx: &mut App) {
    if let Some(hooks) = HOOKS.get() {
        (hooks.change)(kind, at.x.into(), at.y.into());
        settle(window, cx);
    }
}

fn leave(window: &mut Window, cx: &mut App) {
    panes::enter(window);
    if INSIDE.replace(false) {
        change(LEFT, Point::default(), window, cx);
    }
}

pub fn accept<E: InteractiveElement>(element: E) -> E {
    element
        .on_mouse_up_out(MouseButton::Left, |_, window, cx| leave(window, cx))
        .on_drag_move(|event: &DragMoveEvent<ExternalPaths>, window, cx| {
            if let Some(hooks) = HOOKS.get() {
                panes::enter(window);
                enter(event.drag(cx), hooks);
                change(MOVED, event.event.position, window, cx);
            }
        })
        .on_drop(|paths: &ExternalPaths, window, cx| {
            if let Some(hooks) = HOOKS.get() {
                panes::enter(window);
                enter(paths, hooks);
                INSIDE.set(false);
                change(DROPPED, window.mouse_position(), window, cx);
            }
        })
}

pub fn listen(window: &mut Window) {
    window.on_mouse_event(|event: &FileDropEvent, phase, window, cx| {
        if phase.bubble() && matches!(event, FileDropEvent::Exited | FileDropEvent::Ended) {
            leave(window, cx);
        }
    });
}

#[ffi_export]
pub fn loom_host_on_drop(path: extern "C" fn(char_p::Raw), change: extern "C" fn(u32, f32, f32)) {
    HOOKS.set(Some(Hooks { path, change }));
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::desktop::surface;
    use std::sync::atomic::{AtomicUsize, Ordering};

    static PATH_CALLS: AtomicUsize = AtomicUsize::new(0);

    extern "C" fn record_path(_: char_p::Raw) {
        PATH_CALLS.fetch_add(1, Ordering::Relaxed);
    }

    extern "C" fn ignore_change(_: u32, _: f32, _: f32) {}

    #[cfg(feature = "capture")]
    #[test]
    fn a_missed_drop_does_not_keep_its_paths_for_the_next_drop() {
        use gpui::{AppContext, PlatformInput, TestAppContext, point, px, size};
        use std::cell::RefCell;

        thread_local! {
            static CHANGES: RefCell<Vec<(u32, usize)>> = RefCell::default();
        }
        extern "C" fn record_change(kind: u32, _: f32, _: f32) {
            CHANGES.with_borrow_mut(|changes| changes.push((kind, PATH_CALLS.load(Ordering::Relaxed))));
        }

        let _guard = crate::desktop::media::tests::exclusive();
        PATH_CALLS.store(0, Ordering::Relaxed);
        loom_host_on_drop(record_path, record_change);
        let mut cx = TestAppContext::builder().with_text_system(gpui_platform::current_text_system()).build();
        let handle = cx.open_window(size(px(480.), px(320.)), crate::desktop::window::screen_view);
        cx.update_window(handle.into(), |_, window, cx| {
            window.draw(cx).clear(cx);
            let inside = point(px(30.), px(40.));
            let outside = point(px(500.), px(40.));
            for (file, position) in [("/tmp/a.png", outside), ("/tmp/b.png", inside)] {
                let paths = ExternalPaths(vec![PathBuf::from(file)].into());
                window.dispatch_event(PlatformInput::FileDrop(FileDropEvent::Entered { position: inside, paths }), cx);
                window.dispatch_event(PlatformInput::FileDrop(FileDropEvent::Submit { position }), cx);
                assert!(!cx.has_active_drag());
            }
        })
        .unwrap();
        assert_eq!(CHANGES.take(), [(MOVED, 1), (LEFT, 1), (MOVED, 2), (DROPPED, 2)]);
    }

    #[test]
    fn surface_recycle_clears_active_drop_state() {
        let _guard = crate::desktop::media::tests::exclusive();
        PATH_CALLS.store(0, Ordering::Relaxed);
        let hooks = Hooks { path: record_path, change: ignore_change };
        let paths = [PathBuf::from("/tmp/photo.png")];
        surface::recycle();
        enter_paths(&paths, hooks);
        assert_eq!(PATH_CALLS.load(Ordering::Relaxed), 1);
        enter_paths(&paths, hooks);
        assert_eq!(PATH_CALLS.load(Ordering::Relaxed), 1);
        surface::recycle();
        enter_paths(&paths, hooks);
        assert_eq!(PATH_CALLS.load(Ordering::Relaxed), 2);
        surface::recycle();
    }
}
