use gpui::{Bounds, DevicePixels, Pixels};
use x11rb::{
    connection::Connection,
    errors::ReplyError,
    properties::{WmSizeHints, WmSizeHintsSpecification},
    protocol::xproto::{Atom, AtomEnum, ConfigureWindowAux, ConnectionExt as _, EventMask, Gravity, PropMode, UNMAP_NOTIFY_EVENT, UnmapNotifyEvent, Window},
    rust_connection::RustConnection,
    wrapper::ConnectionExt as _,
};

const STATE_LIMIT: u32 = 64;
const KEPT_STATES: [&str; 5] = [
    "_NET_WM_STATE_MAXIMIZED_VERT", "_NET_WM_STATE_MAXIMIZED_HORZ", "_NET_WM_STATE_FULLSCREEN", "_NET_WM_STATE_ABOVE", "_NET_WM_STATE_STICKY",
];

pub struct Withdrawn {
    pub frame: Bounds<Pixels>,
    window: Window,
    states: Vec<Atom>,
}

fn connect() -> Option<(RustConnection, Window)> {
    let (connection, index) = RustConnection::connect(None).ok()?;
    let root = connection.setup().roots.get(index)?.root;
    Some((connection, root))
}

fn atom(connection: &RustConnection, name: &str) -> Result<Atom, ReplyError> {
    Ok(connection.intern_atom(false, name.as_bytes())?.reply()?.atom)
}

pub fn withdraw(window: Window, frame: Bounds<Pixels>) -> Option<Withdrawn> {
    let (connection, root) = connect()?;
    unmap(&connection, root, window).ok().map(|states| Withdrawn { frame, window, states })
}

fn unmap(connection: &RustConnection, root: Window, window: Window) -> Result<Vec<Atom>, ReplyError> {
    let states = connection.get_property(false, window, atom(connection, "_NET_WM_STATE")?, AtomEnum::ATOM, 0, STATE_LIMIT)?.reply()?;
    let mut kept = Vec::new();
    for name in KEPT_STATES {
        kept.push(atom(connection, name)?);
    }
    let states = states.value32().map(|states| states.filter(|state| kept.contains(state)).collect()).unwrap_or_default();
    connection.unmap_window(window)?.check()?;
    let gone = UnmapNotifyEvent { response_type: UNMAP_NOTIFY_EVENT, sequence: 0, event: root, window, from_configure: false };
    connection.send_event(false, root, EventMask::SUBSTRUCTURE_REDIRECT | EventMask::SUBSTRUCTURE_NOTIFY, gone)?.check()?;
    Ok(states)
}

impl Withdrawn {
    pub fn map(&self, frame: Bounds<DevicePixels>) -> bool {
        connect().is_some_and(|(connection, _)| self.put_back(&connection, frame).is_ok())
    }

    fn put_back(&self, connection: &RustConnection, frame: Bounds<DevicePixels>) -> Result<(), ReplyError> {
        let (x, y, width, height) = (frame.origin.x.0, frame.origin.y.0, frame.size.width.0.max(1) as u32, frame.size.height.0.max(1) as u32);
        let mut hints = WmSizeHints::get_normal_hints(connection, self.window)?.reply()?.unwrap_or_default();
        hints.position = Some((WmSizeHintsSpecification::UserSpecified, x, y));
        hints.win_gravity = Some(Gravity::STATIC);
        hints.set_normal_hints(connection, self.window)?.check()?;
        connection.configure_window(self.window, &ConfigureWindowAux::new().x(x).y(y).width(width).height(height))?.check()?;
        connection.change_property32(PropMode::REPLACE, self.window, atom(connection, "_NET_WM_STATE")?, AtomEnum::ATOM, &self.states)?.check()?;
        connection.map_window(self.window)?.check()?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use gpui::{point, px, size};
    use std::env;
    use x11rb::protocol::{
        Event,
        xproto::{ChangeWindowAttributesAux, CreateWindowAux, MapState, WindowClass},
    };

    #[test]
    #[ignore = "requires a private X11 server without a window manager and GPUI_TEST_ISOLATED_DISPLAY=$DISPLAY"]
    fn a_withdrawn_window_comes_back_at_its_place_and_maximized() {
        assert_eq!(env::var("GPUI_TEST_ISOLATED_DISPLAY").unwrap(), env::var("DISPLAY").unwrap());
        let (manager, root) = connect().unwrap();
        let window = manager.generate_id().unwrap();
        manager.create_window(0, window, root, 5, 6, 640, 480, 0, WindowClass::INPUT_OUTPUT, 0, &CreateWindowAux::new()).unwrap().check().unwrap();
        let (state, wide, hidden) = (atom(&manager, "_NET_WM_STATE").unwrap(), atom(&manager, KEPT_STATES[1]).unwrap(), atom(&manager, "_NET_WM_STATE_HIDDEN").unwrap());
        let set = |states: &[u32]| manager.change_property32(PropMode::REPLACE, window, state, AtomEnum::ATOM, states).unwrap().check().unwrap();
        let states = || manager.get_property(false, window, state, AtomEnum::ATOM, 0, STATE_LIMIT).unwrap().reply().unwrap().value32().unwrap().collect::<Vec<_>>();
        let is_mapped = || manager.get_window_attributes(window).unwrap().reply().unwrap().map_state != MapState::UNMAPPED;
        set(&[wide, hidden]);
        manager.map_window(window).unwrap().check().unwrap();
        let events = ChangeWindowAttributesAux::new().event_mask(EventMask::SUBSTRUCTURE_NOTIFY);
        manager.change_window_attributes(root, &events).unwrap().check().unwrap();

        let frame = |scale: i32| Bounds::new(point(DevicePixels(35 * scale), DevicePixels(40 * scale)), size(DevicePixels(150 * scale), DevicePixels(100 * scale)));
        let withdrawn = withdraw(window, Bounds::new(point(px(35.), px(40.)), size(px(150.), px(100.)))).unwrap();
        assert!(!is_mapped());
        for _ in 0..2 {
            let Event::UnmapNotify(gone) = manager.wait_for_event().unwrap() else { panic!("the manager heard nothing") };
            assert_eq!((gone.event, gone.window), (root, window));
        }
        set(&[]);
        assert!(withdrawn.map(frame(2)));
        assert!(is_mapped());
        assert_eq!(states(), [wide]);
        let place = manager.get_geometry(window).unwrap().reply().unwrap();
        assert_eq!((place.x, place.y, place.width, place.height), (70, 80, 300, 200));
        let hints = WmSizeHints::get_normal_hints(&manager, window).unwrap().reply().unwrap().unwrap();
        assert!(matches!(hints.position, Some((WmSizeHintsSpecification::UserSpecified, 70, 80))));
        assert_eq!(hints.win_gravity, Some(Gravity::STATIC));
        manager.destroy_window(window).unwrap().check().unwrap();
        assert!(withdraw(window, Bounds::default()).is_none());
        assert!(!withdrawn.map(frame(1)));
    }
}
