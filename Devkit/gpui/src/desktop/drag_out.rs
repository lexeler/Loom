use super::{media, panes, window};
use gpui::{
    AnyElement, App, AppContext, Bounds, Context, Corners, ExternalDragPayload, FileDragPaths, FileDropEvent, InteractiveElement,
    IntoElement, Modifiers, MouseButton, MouseDownEvent, MouseMoveEvent, MouseUpEvent, ParentElement, Pixels, PlatformInput, Point, Render,
    RenderImage, StatefulInteractiveElement, Styled, Window, canvas, div, point, px, size,
};
use safer_ffi::prelude::*;
use std::{
    cell::{Cell, RefCell},
    path::PathBuf,
    rc::Rc,
    sync::Arc,
};

#[cfg(target_os = "linux")]
mod x11;
#[cfg(not(target_os = "linux"))]
mod x11 {
    use super::{PathBuf, Pixels, Point, Window};

    pub fn begin(_: &Window, _: &[PathBuf]) -> bool {
        false
    }

    pub fn moved() {}

    pub fn released(_: &Window, _: Point<Pixels>, _: bool) {}

    pub fn cancelled() {}
}

const THRESHOLD: f64 = 4.;
const REPLAY: f32 = 8.;

#[derive(Clone, Copy, Debug, PartialEq)]
enum Stage {
    Held,
    Armed,
    Gone,
    Outside,
}

#[derive(Clone, Copy)]
struct Press {
    pane: u32,
    at: Point<Pixels>,
    stage: Stage,
}

#[derive(Clone)]
struct Files(Rc<[PathBuf]>);

struct Picture {
    image: Arc<RenderImage>,
    frame: Bounds<Pixels>,
}

struct Carried {
    picture: Option<Rc<Picture>>,
    offset: Point<Pixels>,
}

thread_local! {
    static PRESS: Cell<Option<Press>> = const { Cell::new(None) };
    static FILES: RefCell<Vec<PathBuf>> = const { RefCell::new(Vec::new()) };
    static PICTURE: RefCell<Option<Rc<Picture>>> = const { RefCell::new(None) };
    static REPLAYING: Cell<bool> = const { Cell::new(false) };
}

impl Files {
    fn payload(&self) -> ExternalDragPayload {
        ExternalDragPayload::Files(FileDragPaths::new(self.0.iter().map(|path| (path.clone(), path.is_dir()))))
    }
}

impl Drop for Picture {
    fn drop(&mut self) {
        media::retire(Arc::clone(&self.image));
    }
}

impl Render for Carried {
    fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
        let offset = self.offset;
        div().children(self.picture.clone().map(|picture| {
            let (at, frame) = (offset + picture.frame.origin, picture.frame.size);
            canvas(
                |_, _, _| {},
                move |bounds, (), window, _| media::Draw::fitted(bounds, Corners::default(), Arc::clone(&picture.image)).paint(window),
            )
            .absolute()
            .left(at.x)
            .top(at.y)
            .w(frame.width)
            .h(frame.height)
        }))
    }
}

fn forget() {
    FILES.take();
    drop(PICTURE.take());
}

fn set_stage(stage: Stage) {
    PRESS.update(|press| press.map(|press| Press { stage, ..press }));
}

fn armed() -> bool {
    PRESS.get().is_some_and(|press| press.stage == Stage::Armed && press.pane == panes::current())
}

fn is_outside() -> bool {
    PRESS.get().is_some_and(|press| press.stage == Stage::Outside)
}

pub fn replaying() -> bool {
    REPLAYING.get()
}

pub fn takes_moves() -> bool {
    replaying() || is_outside()
}

fn cancel() -> bool {
    let cancels = is_outside();
    if cancels {
        x11::cancelled();
    }
    cancels
}

pub fn ends_with(key: &str) -> bool {
    key == "escape" && cancel()
}

pub fn pressed(at: Point<Pixels>) {
    cancel();
    forget();
    PRESS.set(Some(Press { pane: panes::current(), at, stage: Stage::Held }));
}

pub fn released() {
    forget();
    PRESS.set(None);
}

pub fn settle(window: &mut Window) {
    let Some(press) = held() else { return };
    if FILES.with_borrow(Vec::is_empty) || (window.mouse_position() - press.at).magnitude() <= THRESHOLD {
        return;
    }
    set_stage(Stage::Armed);
    window::cancel_press();
    window.refresh();
}

pub fn layer() -> Option<AnyElement> {
    let files = armed().then(|| Files(FILES.with_borrow(|files| files.as_slice().into())))?;
    let layer = div()
        .id("drag-out")
        .absolute()
        .top_0()
        .left_0()
        .size_full()
        .on_drag(files, |_, offset, _, cx| {
            let picture = PICTURE.take();
            cx.new(|_| Carried { picture, offset })
        })
        .external_drag_payload(|files: &Files, _, _| Some(files.payload()));
    Some(layer.into_any_element())
}

fn replay(window: &mut Window, cx: &mut App) {
    panes::enter(window);
    if !armed() {
        return;
    }
    let position = window.mouse_position();
    let inside = position.clamp(&Point::default(), &Bounds::new(Point::default(), window.viewport_size()).bottom_right());
    let step = if inside.x > px(REPLAY) { -REPLAY } else { REPLAY };
    let start = point(inside.x + px(step), inside.y.min(window.viewport_size().height - px(1.)));
    REPLAYING.set(true);
    let down = MouseDownEvent { button: MouseButton::Left, position: start, modifiers: Modifiers::default(), click_count: 1, first_mouse: false };
    window.dispatch_event(PlatformInput::MouseDown(down), cx);
    let step = MouseMoveEvent { position, pressed_button: Some(MouseButton::Left), modifiers: Modifiers::default() };
    window.dispatch_event(PlatformInput::MouseMove(step), cx);
    REPLAYING.set(false);
    drop(PICTURE.take());
    set_stage(Stage::Gone);
    leave(position, window, cx);
    window.refresh();
}

fn leave(position: Point<Pixels>, window: &mut Window, cx: &mut App) {
    let is_inside = Bounds::new(Point::default(), window.viewport_size()).contains(&position);
    let is_carried = PRESS.get().is_some_and(|press| press.stage == Stage::Gone && press.pane == panes::current()) && cx.has_active_drag();
    if !is_inside && is_carried && FILES.with_borrow(|files| x11::begin(window, files)) {
        cx.stop_active_drag(window);
        set_stage(Stage::Outside);
    }
}

fn carry(event: &MouseMoveEvent, window: &mut Window, cx: &mut App) {
    match (is_outside(), event.pressed_button) {
        (true, Some(MouseButton::Left)) => x11::moved(),
        (true, _) => {
            cancel();
            released();
        }
        (false, Some(MouseButton::Left)) => {
            panes::enter(window);
            leave(event.position, window, cx);
        }
        (false, _) => {}
    }
}

pub fn listen(window: &mut Window, cx: &mut App) {
    window.on_mouse_event(|event: &MouseMoveEvent, phase, window, cx| {
        if phase.capture() && !replaying() {
            carry(event, window, cx);
        }
    });
    window.on_mouse_event(|event: &MouseUpEvent, phase, window, cx| {
        if phase.capture() && event.button == MouseButton::Left && is_outside() {
            let again = cx.stop_active_drag(window);
            x11::released(window, event.position, again);
        }
    });
    window.on_mouse_event(|event: &FileDropEvent, phase, window, _| {
        if phase.bubble() && matches!(event, FileDropEvent::Ended) {
            panes::enter(window);
            released();
        }
    });
    if armed() {
        window.defer(cx, replay);
    }
}

fn held() -> Option<Press> {
    PRESS.get().filter(|press| press.stage == Stage::Held && press.pane == panes::current())
}

#[ffi_export]
pub fn loom_host_drag_picture(id: u32, x: f32, y: f32, w: f32, h: f32) -> bool {
    let Some(press) = held() else { return false };
    let Some(image) = media::still(id) else { return false };
    let frame = Bounds::new(point(px(x), px(y)) - press.at, size(px(w), px(h)));
    drop(PICTURE.replace(Some(Rc::new(Picture { image, frame }))));
    true
}

#[ffi_export]
pub fn loom_host_drag_file(path: char_p::Ref<'_>) -> bool {
    let held = held().is_some();
    if held {
        let path = PathBuf::from(path.to_str());
        FILES.with_borrow_mut(|files| {
            if !files.contains(&path) {
                files.push(path);
            }
        });
        window::loom_host_redraw();
        window::loom_host_signal();
    }
    held
}

#[cfg(all(test, feature = "capture"))]
mod tests {
    use super::*;
    use crate::desktop::{drops, media::tests::exclusive, window::screen_view};
    use gpui::{ExternalPaths, TestAppContext, VisualTestContext, size};

    const HELD: Option<MouseButton> = Some(MouseButton::Left);

    fn ask(path: &str) -> bool {
        loom_host_drag_file(char_p::new(path).as_ref())
    }

    fn with_window(check: impl FnOnce(&mut VisualTestContext)) {
        let _guard = exclusive();
        released();
        let mut cx = TestAppContext::builder().with_text_system(gpui_platform::current_text_system()).build();
        let handle = cx.open_window(size(px(480.), px(320.)), screen_view);
        let mut cx = VisualTestContext::from_window(handle.into(), &cx);
        cx.run_until_parked();
        check(&mut cx);
        cx.update(|window, _| window.remove_window());
        cx.run_until_parked();
        panes::closed(0);
        released();
    }

    fn press(cx: &mut VisualTestContext) {
        cx.simulate_mouse_down(point(px(100.), px(100.)), MouseButton::Left, Modifiers::default());
    }

    fn drags(cx: &mut VisualTestContext) -> bool {
        cx.run_until_parked_with_frame();
        cx.update(|_, cx| cx.has_active_drag())
    }

    #[test]
    fn files_need_a_held_button() {
        with_window(|cx| {
            assert!(!ask("/tmp/a.png"));
            press(cx);
            assert!(ask("/tmp/a.png"));
            cx.simulate_event(MouseUpEvent { button: MouseButton::Left, position: point(px(100.), px(100.)), ..Default::default() });
            assert!(!ask("/tmp/a.png"));
            assert!(FILES.with_borrow(Vec::is_empty));
        });
    }

    #[test]
    fn a_drag_starts_after_the_pointer_moved_and_ends_with_the_button() {
        with_window(|cx| {
            press(cx);
            assert!(ask("/tmp/a.png"));
            cx.simulate_mouse_move(point(px(102.), px(100.)), HELD, Modifiers::default());
            assert!(!drags(cx));
            cx.simulate_mouse_move(point(px(130.), px(100.)), HELD, Modifiers::default());
            assert!(drags(cx));
            assert!(!ask("/tmp/a.png"));
            cx.simulate_mouse_up(point(px(130.), px(100.)), MouseButton::Left, Modifiers::default());
            assert!(!drags(cx));
            assert!(PRESS.get().is_none());
        });
    }

    #[test]
    fn a_file_that_comes_late_starts_at_the_edge() {
        with_window(|cx| {
            for (x, y) in [(0., 0.), (479., 319.), (-20., 100.), (500., 400.)] {
                press(cx);
                cx.simulate_mouse_move(point(px(x), px(y)), HELD, Modifiers::default());
                assert!(!drags(cx));
                assert!(ask("/tmp/a.png"));
                cx.update(|window, cx| window::settle(window, cx));
                assert!(drags(cx), "{x} {y}");
                cx.simulate_mouse_up(point(px(x), px(y)), MouseButton::Left, Modifiers::default());
                assert!(!drags(cx));
            }
        });
    }

    #[test]
    fn a_picture_stays_at_its_place_under_the_pointer() {
        with_window(|cx| {
            let id = media::loom_image_create();
            assert!(!loom_host_drag_picture(id, 80., 90., 60., 40.));
            press(cx);
            assert!(!loom_host_drag_picture(id, 80., 90., 60., 40.));
            assert!(media::loom_image_push(id, 1, 1, Some([255, 0, 0, 255].as_slice().into())));
            assert!(loom_host_drag_picture(id, 80., 90., 60., 40.));
            media::loom_image_close(id);
            let kept = PICTURE.with_borrow(|picture| picture.clone()).unwrap();
            assert_eq!(kept.frame, Bounds::new(point(px(-20.), px(-10.)), size(px(60.), px(40.))));
            assert!(ask("/tmp/a.png"));
            cx.simulate_mouse_move(point(px(130.), px(100.)), HELD, Modifiers::default());
            assert!(drags(cx));
            assert!(PICTURE.with_borrow(Option::is_none));
            assert!(Rc::strong_count(&kept) > 1);
            cx.simulate_mouse_up(point(px(130.), px(100.)), MouseButton::Left, Modifiers::default());
            assert!(!drags(cx));
            assert_eq!(Rc::strong_count(&kept), 1);
        });
    }

    #[test]
    fn a_picture_without_a_drag_is_forgotten() {
        with_window(|cx| {
            let id = media::loom_image_create();
            assert!(media::loom_image_push(id, 1, 1, Some([255, 0, 0, 255].as_slice().into())));
            press(cx);
            assert!(loom_host_drag_picture(id, 0., 0., 10., 10.));
            released();
            assert!(PICTURE.with_borrow(Option::is_none));
            media::loom_image_close(id);
        });
    }

    #[test]
    fn a_drag_outside_keeps_the_pointer_and_escape_until_the_button_is_up() {
        with_window(|cx| {
            press(cx);
            assert!(!ends_with("escape"));
            set_stage(Stage::Outside);
            cx.simulate_mouse_move(point(px(500.), px(100.)), HELD, Modifiers::default());
            assert!(takes_moves());
            assert!(ends_with("escape"));
            assert!(!ends_with("a"));
            cx.simulate_mouse_move(point(px(130.), px(100.)), None, Modifiers::default());
            assert!(!takes_moves());
            assert!(PRESS.get().is_none());
        });
    }

    #[test]
    fn a_release_after_a_drag_outside_leaves_the_drop_to_the_system() {
        thread_local! {
            static CHANGES: RefCell<Vec<u32>> = RefCell::default();
        }
        extern "C" fn path(_: char_p::Raw) {}
        extern "C" fn change(kind: u32, _: f32, _: f32) {
            CHANGES.with_borrow_mut(|changes| changes.push(kind));
        }
        with_window(|cx| {
            drops::loom_host_on_drop(path, change);
            press(cx);
            set_stage(Stage::Outside);
            let position = point(px(130.), px(100.));
            cx.simulate_event(FileDropEvent::Entered { position, paths: ExternalPaths(vec!["/tmp/a.png".into()].into()) });
            assert!(drags(cx));
            cx.simulate_mouse_up(position, MouseButton::Left, Modifiers::default());
            assert!(!drags(cx));
            assert!(PRESS.get().is_none());
            assert_eq!(CHANGES.take(), [0]);
            drops::reset();
        });
    }

    #[test]
    fn folders_are_marked_for_the_system() {
        let folder = std::env::temp_dir();
        let file = folder.join("loom drag out.txt");
        let ExternalDragPayload::Files(paths) = Files([folder.clone(), file.clone()].into()).payload();
        assert_eq!(paths.entries(), [(folder, true), (file, false)]);
    }
}
