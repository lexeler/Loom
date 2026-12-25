use super::{
    super::{drag_out, field},
    loom_host_paste, loom_host_run,
};
use std::{
    env,
    sync::atomic::{AtomicBool, Ordering},
    thread,
    time::{Duration, Instant},
};
use x11rb::{
    CURRENT_TIME,
    connection::Connection as _,
    protocol::{
        Event,
        xproto::{
            Atom, AtomEnum, ChangeWindowAttributesAux, ClientMessageEvent, ConnectionExt as _, CreateWindowAux, EventMask, PropMode,
            SELECTION_NOTIFY_EVENT, SelectionNotifyEvent, SelectionRequestEvent, Window, WindowClass,
        },
    },
    rust_connection::RustConnection,
    wrapper::ConnectionExt as _,
};

const PATIENCE: Duration = Duration::from_secs(10);
const CELL: &str = "a cell of a table";

static PASTED: AtomicBool = AtomicBool::new(false);

x11rb::atom_manager! {
    Atoms: AtomsCookie {
        CLIPBOARD,
        TARGETS,
        UTF8_STRING,
        WM_DELETE_WINDOW,
        WM_PROTOCOLS,
        _NET_WM_NAME,
        _NET_WM_PING,
        PNG: b"image/png",
    }
}

pub struct Desktop {
    connection: RustConnection,
    root: Window,
    atoms: Atoms,
}

pub struct Opened<'a> {
    desktop: &'a Desktop,
    pub window: Window,
}

impl Drop for Opened<'_> {
    fn drop(&mut self) {
        self.desktop.ask(self.window, self.desktop.atoms.WM_DELETE_WINDOW);
    }
}

impl Desktop {
    fn connect() -> Self {
        assert_eq!(env::var("GPUI_TEST_ISOLATED_DISPLAY").unwrap(), env::var("DISPLAY").unwrap());
        let (connection, index) = RustConnection::connect(None).unwrap();
        let root = connection.setup().roots[index].root;
        let atoms = Atoms::new(&connection).unwrap().reply().unwrap();
        let events = ChangeWindowAttributesAux::new().event_mask(EventMask::SUBSTRUCTURE_NOTIFY);
        connection.change_window_attributes(root, &events).unwrap().check().unwrap();
        Self { connection, root, atoms }
    }

    fn event(&self, end: Instant) -> Option<Event> {
        while Instant::now() < end {
            if let Some(event) = self.connection.poll_for_event().unwrap() {
                return Some(event);
            }
            thread::sleep(Duration::from_millis(2));
        }
        None
    }

    pub fn window(&self, title: &str) -> Opened<'_> {
        let end = Instant::now() + PATIENCE;
        while Instant::now() < end {
            for window in self.connection.query_tree(self.root).unwrap().reply().unwrap().children {
                let name = self.connection.get_property(false, window, self.atoms._NET_WM_NAME, self.atoms.UTF8_STRING, 0, 64).unwrap().reply();
                if name.is_ok_and(|name| name.value == title.as_bytes()) {
                    return Opened { desktop: self, window };
                }
            }
            thread::sleep(Duration::from_millis(20));
        }
        panic!("no window {title}");
    }

    fn ask(&self, window: Window, protocol: Atom) {
        let request = ClientMessageEvent::new(32, window, self.atoms.WM_PROTOCOLS, [protocol, CURRENT_TIME, window, 0, 0]);
        self.connection.send_event(false, window, EventMask::NO_EVENT, request).unwrap().check().unwrap();
    }

    fn width(&self, window: Window) -> u16 {
        self.connection.get_geometry(window).unwrap().reply().unwrap().width
    }

    fn set_resources(&self, resources: &str) {
        let (root, connection) = (self.root, &self.connection);
        connection.change_property8(PropMode::REPLACE, root, AtomEnum::RESOURCE_MANAGER, AtomEnum::STRING, resources.as_bytes()).unwrap().check().unwrap();
    }

    fn copy_cell(&self) {
        let window = self.connection.generate_id().unwrap();
        self.connection.create_window(0, window, self.root, 0, 0, 1, 1, 0, WindowClass::INPUT_ONLY, 0, &CreateWindowAux::new()).unwrap().check().unwrap();
        self.connection.set_selection_owner(window, self.atoms.CLIPBOARD, CURRENT_TIME).unwrap().check().unwrap();
    }

    fn answer(&self, request: SelectionRequestEvent) {
        let (connection, atoms, property) = (&self.connection, &self.atoms, request.property);
        let offered = if request.target == atoms.TARGETS {
            connection.change_property32(PropMode::REPLACE, request.requestor, property, AtomEnum::ATOM, &[atoms.PNG, atoms.UTF8_STRING]).unwrap().check().is_ok()
        } else {
            let bytes = if request.target == atoms.PNG { b"\x89PNG".as_slice() } else { CELL.as_bytes() };
            connection.change_property8(PropMode::REPLACE, request.requestor, property, request.target, bytes).unwrap().check().is_ok()
        };
        let notice = SelectionNotifyEvent {
            response_type: SELECTION_NOTIFY_EVENT,
            sequence: 0,
            time: request.time,
            requestor: request.requestor,
            selection: request.selection,
            target: request.target,
            property: if offered { property } else { AtomEnum::NONE.into() },
        };
        connection.send_event(false, request.requestor, EventMask::NO_EVENT, notice).unwrap().check().unwrap();
    }
}

extern "C" fn frame(_: f32, _: f32, _: f32, _: f64) {}
extern "C" fn mouse(kind: u32, _: f32, _: f32, _: u32, _: u32, _: u32) {
    if kind == 1 {
        drag_out::loom_host_drag_file(c"/tmp/a b.png".into());
    }
}
extern "C" fn scroll(_: f32, _: f32, _: f32, _: f32, _: bool) {}
extern "C" fn key(_: u32, _: u32, _: u32) {}

pub fn run<T: Send>(title: &str, check: impl FnOnce(&Desktop, Window) -> T + Send) -> T {
    let desktop = Desktop::connect();
    thread::scope(|scope| {
        let checked = scope.spawn(|| {
            let opened = desktop.window(title);
            check(&desktop, opened.window)
        });
        assert!(loom_host_run(std::ffi::CString::new(title).unwrap().as_c_str().into(), 480., 320., frame, mouse, scroll, key));
        checked.join().unwrap()
    })
}

#[test]
#[ignore = "requires a private X11 server and GPUI_TEST_ISOLATED_DISPLAY=$DISPLAY"]
fn a_window_follows_the_scale_of_the_desktop() {
    let widths = run("Scale", |desktop, window| {
        let before = desktop.width(window);
        desktop.set_resources("Xft.dpi:\t192\n");
        let end = Instant::now() + PATIENCE;
        while desktop.width(window) == before && Instant::now() < end {
            thread::sleep(Duration::from_millis(20));
        }
        let after = desktop.width(window);
        desktop.set_resources("Xft.dpi:\t96\n");
        (before, after)
    });
    assert_eq!(widths, (480, 960));
}

#[test]
#[ignore = "requires a private X11 server and GPUI_TEST_ISOLATED_DISPLAY=$DISPLAY"]
fn a_window_tells_the_window_manager_that_it_still_responds() {
    let answered = run("Ping", |desktop, window| {
        desktop.ask(window, desktop.atoms._NET_WM_PING);
        let end = Instant::now() + PATIENCE;
        std::iter::from_fn(|| desktop.event(end)).any(|event| {
            matches!(event, Event::ClientMessage(answer) if answer.window == desktop.root && answer.data.as_data32()[..3] == [desktop.atoms._NET_WM_PING, CURRENT_TIME, window])
        })
    });
    assert!(answered);
}

#[test]
#[ignore = "requires a private X11 server and GPUI_TEST_ISOLATED_DISPLAY=$DISPLAY"]
fn a_copied_cell_is_pasted_as_text_and_not_as_its_picture() {
    extern "C" fn edited(kind: u32, _: u32, _: u32, _: u32, _: safer_ffi::prelude::char_p::Raw, _: u32, _: u32) {
        PASTED.fetch_or(kind == 4, Ordering::Relaxed);
    }
    extern "C" fn rect(_: u32, _: u32, _: u32) -> field::LoomHostRect {
        field::LoomHostRect::default()
    }
    extern "C" fn index(_: u32, _: f32, _: f32) -> u32 {
        0
    }
    field::loom_host_text_input(edited, rect, index);
    field::loom_host_field(1, c"".into(), false, 0, 0, u32::MAX, u32::MAX, 0., 0., 1., 16.);
    let table = Desktop::connect();
    table.copy_cell();
    loom_host_paste();
    let asked = run("Paste", |_, _| {
        let (mut asked, end) = (Vec::new(), Instant::now() + PATIENCE);
        while !PASTED.load(Ordering::Relaxed) && Instant::now() < end {
            if let Some(Event::SelectionRequest(request)) = table.event(Instant::now() + Duration::from_millis(50)) {
                asked.push(request.target);
                table.answer(request);
            }
        }
        asked
    });
    assert_eq!(asked, [table.atoms.TARGETS, table.atoms.UTF8_STRING]);
    assert!(PASTED.load(Ordering::Relaxed));
}
