use std::sync::Arc;
use x11rb::{
    NONE,
    connection::{Connection as _, RequestConnection as _},
    errors::{ReplyError, ReplyOrIdError},
    protocol::xproto::{
        Atom, AtomEnum, ChangeWindowAttributesAux, ConnectionExt as _, CreateWindowAux, EventMask, PropMode, PropertyNotifyEvent,
        SELECTION_NOTIFY_EVENT, SelectionNotifyEvent, SelectionRequestEvent, Window, WindowClass,
    },
    rust_connection::RustConnection,
    wrapper::ConnectionExt as _,
};

pub const CHUNK: usize = 1 << 18;
const PAIR_LIMIT: u32 = 256;

x11rb::atom_manager! {
    Atoms: AtomsCookie {
        ATOM_PAIR,
        INCR,
        MULTIPLE,
        TARGETS,
        TIMESTAMP,
    }
}

pub struct Owned {
    pub contents: Vec<(Atom, Arc<[u8]>)>,
    pub time: u32,
}

struct Transfer {
    requestor: Window,
    property: Atom,
    target: Atom,
    data: Arc<[u8]>,
    sent: usize,
}

pub struct Answers {
    atoms: Atoms,
    transfers: Vec<Transfer>,
}

pub fn connect() -> Option<(RustConnection, Window)> {
    let (connection, index) = RustConnection::connect(None).ok()?;
    let root = connection.setup().roots.get(index)?.root;
    let window = hidden_window(&connection, root).ok()?;
    Some((connection, window))
}

fn hidden_window(connection: &RustConnection, root: Window) -> Result<Window, ReplyOrIdError> {
    let window = connection.generate_id()?;
    let events = CreateWindowAux::new().event_mask(EventMask::PROPERTY_CHANGE);
    connection.create_window(0, window, root, -1, -1, 1, 1, 0, WindowClass::INPUT_ONLY, 0, &events)?.check()?;
    Ok(window)
}

impl Answers {
    pub fn new(connection: &RustConnection) -> Option<Self> {
        Some(Self { atoms: Atoms::new(connection).ok()?.reply().ok()?, transfers: Vec::new() })
    }

    fn convert(&mut self, connection: &RustConnection, own: &Owned, [requestor, target, property]: [u32; 3]) -> Result<bool, ReplyError> {
        let atoms = &self.atoms;
        if target == atoms.TARGETS {
            let known = [atoms.TARGETS, atoms.TIMESTAMP, atoms.MULTIPLE].into_iter();
            let targets: Vec<_> = known.chain(own.contents.iter().map(|(target, _)| *target)).collect();
            connection.change_property32(PropMode::REPLACE, requestor, property, AtomEnum::ATOM, &targets)?.check()?;
        } else if target == atoms.TIMESTAMP {
            connection.change_property32(PropMode::REPLACE, requestor, property, AtomEnum::INTEGER, &[own.time])?.check()?;
        } else {
            let Some((_, data)) = own.contents.iter().find(|(offered, _)| *offered == target) else { return Ok(false) };
            if data.len() <= CHUNK.min(connection.maximum_request_bytes() / 2) {
                connection.change_property8(PropMode::REPLACE, requestor, property, target, data)?.check()?;
            } else {
                let events = ChangeWindowAttributesAux::new().event_mask(EventMask::PROPERTY_CHANGE | EventMask::STRUCTURE_NOTIFY);
                connection.change_window_attributes(requestor, &events)?.check()?;
                let size = data.len().try_into().unwrap_or(u32::MAX);
                connection.change_property32(PropMode::REPLACE, requestor, property, atoms.INCR, &[size])?.check()?;
                self.transfers.retain(|transfer| (transfer.requestor, transfer.property) != (requestor, property));
                self.transfers.push(Transfer { requestor, property, target, data: Arc::clone(data), sent: 0 });
            }
        }
        Ok(true)
    }

    fn convert_all(&mut self, connection: &RustConnection, own: &Owned, requestor: Window, property: Atom) -> Result<bool, ReplyError> {
        let pair = self.atoms.ATOM_PAIR;
        let list = connection.get_property(false, requestor, property, pair, 0, PAIR_LIMIT * 2)?.reply()?;
        let mut pairs: Vec<u32> = list.value32().into_iter().flatten().collect();
        for [target, property] in pairs.as_chunks_mut::<2>().0 {
            if *target == self.atoms.MULTIPLE || *property == NONE || !self.convert(connection, own, [requestor, *target, *property])? {
                *property = NONE;
            }
        }
        connection.change_property32(PropMode::REPLACE, requestor, property, pair, &pairs)?.check()?;
        Ok(true)
    }

    pub fn answer(&mut self, connection: &RustConnection, own: Option<&Owned>, event: &SelectionRequestEvent) -> Result<(), ReplyError> {
        let property = if event.property == NONE { event.target } else { event.property };
        let converted = match own {
            None => Ok(false),
            Some(own) if event.target == self.atoms.MULTIPLE => self.convert_all(connection, own, event.requestor, property),
            Some(own) => self.convert(connection, own, [event.requestor, event.target, property]),
        };
        let reply = SelectionNotifyEvent {
            response_type: SELECTION_NOTIFY_EVENT,
            sequence: 0,
            time: event.time,
            requestor: event.requestor,
            selection: event.selection,
            target: event.target,
            property: if converted.unwrap_or(false) { property } else { NONE },
        };
        connection.send_event(false, event.requestor, EventMask::NO_EVENT, reply)?.check()
    }

    pub fn proceed(&mut self, connection: &RustConnection, event: &PropertyNotifyEvent) -> Result<(), ReplyError> {
        let waiting = |transfer: &Transfer| (transfer.requestor, transfer.property) == (event.window, event.atom);
        let Some(index) = self.transfers.iter().position(waiting) else { return Ok(()) };
        let transfer = &mut self.transfers[index];
        let end = transfer.data.len().min(transfer.sent + CHUNK.min(connection.maximum_request_bytes() / 2));
        let chunk = &transfer.data[transfer.sent..end];
        let written = connection.change_property8(PropMode::REPLACE, event.window, event.atom, transfer.target, chunk)?.check();
        let finished = chunk.is_empty() || written.is_err();
        transfer.sent = end;
        if finished {
            self.transfers.swap_remove(index);
        }
        written
    }

    pub fn are_sent(&self) -> bool {
        self.transfers.is_empty()
    }

    pub fn forget(&mut self, requestor: Window) {
        self.transfers.retain(|transfer| transfer.requestor != requestor);
    }
}
