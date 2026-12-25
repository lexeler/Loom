use super::{activation, stay};
use safer_ffi::prelude::*;
use std::{
    collections::HashMap,
    sync::{Mutex, MutexGuard, PoisonError},
    thread,
};
use zbus::{
    blocking::{Connection, MessageIterator, Proxy, fdo::DBusProxy},
    fdo, interface,
    message::{Message, Type},
    zvariant::{ObjectPath, OwnedValue, StructureBuilder, Value},
};

const WATCHER: &str = "org.kde.StatusNotifierWatcher";
const WATCHER_PATH: &str = "/StatusNotifierWatcher";
const ITEM: &str = "org.kde.StatusNotifierItem";
const ITEM_PATH: &str = "/StatusNotifierItem";
const MENU: &str = "com.canonical.dbusmenu";
const MENU_PATH: &str = "/StatusNotifierItem/Menu";
const COUNT_LIMIT: usize = 256;
const PICTURE_SIDE: usize = 256;

const APPEARED: u32 = 0;
const LOST: u32 = 1;
const ACTIVATED: u32 = 2;
const SECONDARY: u32 = 3;
const PICKED: u32 = 4;
const CLOSED: u32 = 5;
const LEFT: u32 = 6;

type Event = extern "C" fn(u32, i32);
type Pixmap = (i32, i32, Vec<u8>);
type Properties = HashMap<String, OwnedValue>;

#[derive(Clone, Debug, PartialEq)]
struct Row {
    id: i32,
    parent: i32,
    label: Option<String>,
    checked: bool,
    enabled: bool,
}

impl Row {
    fn number(&self) -> i32 {
        self.id << 1 | i32::from(self.checked)
    }
}

fn published_id(number: i32) -> i32 {
    number >> 1
}

#[derive(Clone, Debug, Default, PartialEq)]
struct Content {
    id: String,
    title: String,
    icon: String,
    tooltip: String,
    picture: Option<Pixmap>,
    rows: Vec<Row>,
}

struct Tray {
    connection: Connection,
    event: Event,
    name: Option<String>,
    place: Place,
    names: u32,
    revision: u32,
    staged: Vec<Row>,
    staged_picture: Option<Pixmap>,
    shown: Content,
}

static TRAY: Mutex<Option<Tray>> = Mutex::new(None);

fn lock() -> MutexGuard<'static, Option<Tray>> {
    TRAY.lock().unwrap_or_else(PoisonError::into_inner)
}

fn tray<T>(f: impl FnOnce(&mut Tray) -> T) -> Option<T> {
    lock().as_mut().map(f)
}

fn send(kind: u32, id: i32) {
    if let Some(event) = tray(|t| t.event) {
        event(kind, id);
    }
}

fn owned(value: impl Into<Value<'static>>) -> Option<OwnedValue> {
    value.into().try_into().ok()
}

fn replace_str(dst: &mut String, src: &str) -> bool {
    if dst == src {
        return false;
    }
    dst.clear();
    dst.push_str(src);
    true
}

impl Content {
    fn children(&self, parent: i32) -> impl Iterator<Item = &Row> {
        self.rows.iter().filter(move |row| row.parent == published_id(parent))
    }

    fn properties(&self, id: i32) -> Option<Properties> {
        let mut properties = Properties::with_capacity(6);
        let mut insert = |name: &str, value: Option<OwnedValue>| {
            if let Some(value) = value {
                properties.insert(name.to_owned(), value);
            }
        };
        if id != 0 {
            let row = self.rows.iter().find(|row| row.number() == id)?;
            match &row.label {
                None => insert("type", owned("separator")),
                Some(label) => {
                    insert("label", owned(label.clone()));
                    insert("enabled", owned(row.enabled));
                }
            }
            if row.checked {
                insert("toggle-type", owned("checkmark"));
                insert("toggle-state", owned(1i32));
            }
        }
        if id == 0 || self.children(id).next().is_some() {
            insert("children-display", owned("submenu"));
        }
        Some(properties)
    }

    fn layout(&self, parent: i32, depth: i32) -> Option<(i32, Properties, Vec<OwnedValue>)> {
        let own = self.properties(parent)?;
        let children = self.children(parent).filter(|_| depth != 0).filter_map(|row| {
            let (id, properties, children) = self.layout(row.number(), depth.saturating_sub(1).max(-1))?;
            let children: Vec<Value<'_>> = children.into_iter().map(Value::from).collect();
            Value::from(StructureBuilder::new().add_field(id).add_field(properties).add_field(children).build().ok()?).try_into().ok()
        });
        Some((parent, own, children.collect()))
    }
}

fn shown<T>(f: impl FnOnce(&Content) -> T) -> Option<T> {
    tray(|t| f(&t.shown))
}

fn missing(id: i32) -> fdo::Error {
    fdo::Error::InvalidArgs(format!("no menu item {id}"))
}

struct Item;

#[interface(name = "org.kde.StatusNotifierItem")]
impl Item {
    #[zbus(property)]
    fn category(&self) -> &str {
        "Communications"
    }

    #[zbus(property)]
    fn id(&self) -> String {
        shown(|c| c.id.clone()).unwrap_or_default()
    }

    #[zbus(property)]
    fn title(&self) -> String {
        shown(|c| c.title.clone()).unwrap_or_default()
    }

    #[zbus(property)]
    fn status(&self) -> &str {
        "Active"
    }

    #[zbus(property)]
    fn window_id(&self) -> i32 {
        0
    }

    #[zbus(property)]
    fn icon_name(&self) -> String {
        shown(|c| c.icon.clone()).unwrap_or_default()
    }

    #[zbus(property)]
    fn icon_pixmap(&self) -> Vec<Pixmap> {
        shown(|c| c.picture.clone()).flatten().into_iter().collect()
    }

    #[zbus(property)]
    fn overlay_icon_name(&self) -> &str {
        ""
    }

    #[zbus(property)]
    fn attention_icon_name(&self) -> &str {
        ""
    }

    #[zbus(property)]
    fn tool_tip(&self) -> (String, Vec<Pixmap>, String, String) {
        let (title, text) = shown(|c| (c.title.clone(), c.tooltip.clone())).unwrap_or_default();
        (String::new(), Vec::new(), title, text)
    }

    #[zbus(property)]
    fn item_is_menu(&self) -> bool {
        false
    }

    #[zbus(property)]
    fn menu(&self) -> ObjectPath<'static> {
        ObjectPath::from_static_str_unchecked(MENU_PATH)
    }

    fn activate(&self, _x: i32, _y: i32) {
        send(ACTIVATED, 0);
    }

    fn secondary_activate(&self, _x: i32, _y: i32) {
        send(SECONDARY, 0);
    }

    fn provide_xdg_activation_token(&self, token: &str) {
        activation::clicked(token);
    }

    fn context_menu(&self, _x: i32, _y: i32) {}

    fn scroll(&self, _delta: i32, _orientation: &str) {}
}

struct Menu;

#[interface(name = "com.canonical.dbusmenu")]
impl Menu {
    #[zbus(property)]
    fn version(&self) -> u32 {
        3
    }

    #[zbus(property)]
    fn text_direction(&self) -> &str {
        "ltr"
    }

    #[zbus(property)]
    fn status(&self) -> &str {
        "normal"
    }

    #[zbus(property)]
    fn icon_theme_path(&self) -> Vec<String> {
        Vec::new()
    }

    #[zbus(out_args("revision", "layout"))]
    fn get_layout(&self, parent_id: i32, recursion_depth: i32, _property_names: Vec<String>) -> fdo::Result<(u32, (i32, Properties, Vec<OwnedValue>))> {
        tray(|t| Some((t.revision, t.shown.layout(parent_id, recursion_depth)?))).flatten().ok_or_else(|| missing(parent_id))
    }

    fn get_group_properties(&self, ids: Vec<i32>, _property_names: Vec<String>) -> Vec<(i32, Properties)> {
        shown(|c| {
            let ids = if ids.is_empty() { std::iter::once(0).chain(c.rows.iter().map(Row::number)).collect() } else { ids };
            ids.into_iter().take(COUNT_LIMIT + 1).filter_map(|id| Some((id, c.properties(id)?))).collect()
        })
        .unwrap_or_default()
    }

    fn get_property(&self, id: i32, name: &str) -> fdo::Result<OwnedValue> {
        shown(|c| c.properties(id)?.remove(name)).flatten().ok_or_else(|| missing(id))
    }

    fn event(&self, id: i32, event_id: &str, _data: Value<'_>, _timestamp: u32) {
        if event_id == "clicked" {
            send(PICKED, published_id(id));
        }
    }

    #[zbus(out_args("id_errors"))]
    fn event_group(&self, events: Vec<(i32, String, OwnedValue, u32)>) -> Vec<i32> {
        for (id, name, _, _) in events.into_iter().take(COUNT_LIMIT) {
            if name == "clicked" {
                send(PICKED, published_id(id));
            }
        }
        Vec::new()
    }

    fn about_to_show(&self, _id: i32) -> bool {
        false
    }

    #[zbus(out_args("updates_needed", "id_errors"))]
    fn about_to_show_group(&self, _ids: Vec<i32>) -> (Vec<i32>, Vec<i32>) {
        Default::default()
    }
}

fn has_tray(connection: &Connection) -> bool {
    Proxy::new(connection, WATCHER, WATCHER_PATH, WATCHER).and_then(|watcher| watcher.get_property("IsStatusNotifierHostRegistered")).unwrap_or(false)
}

fn changes(message: &Message) -> &'static [u32] {
    let header = message.header();
    if message.message_type() != Type::Signal {
        return &[];
    }
    match (header.interface().map(|name| name.as_str()), header.member().map(|name| name.as_str())) {
        (Some(WATCHER), Some("StatusNotifierHostRegistered")) => &[APPEARED],
        (Some(WATCHER), Some("StatusNotifierHostUnregistered")) => &[LEFT],
        (Some("org.freedesktop.DBus"), Some("NameOwnerChanged")) if header.sender().is_some_and(|name| name.as_str() == "org.freedesktop.DBus") => {
            match message.body().deserialize::<(String, String, String)>() {
                Ok((name, _, new)) if name == WATCHER && new.is_empty() => &[LOST],
                Ok((name, _, _)) if name == WATCHER => &[LOST, APPEARED],
                _ => &[],
            }
        }
        _ => &[],
    }
}

#[derive(Default)]
struct Place {
    registered: bool,
    panel: bool,
    turn: u64,
}

impl Place {
    fn shown(&self) -> bool {
        self.registered && self.panel
    }

    fn hears(&mut self, change: u32, has_tray: bool) -> bool {
        self.panel = has_tray;
        self.registered &= change != LOST;
        self.turn += u64::from(!has_tray);
        change == LOST || change == APPEARED && has_tray
    }

    fn registers(&mut self, turn: u64) {
        if self.turn == turn {
            (self.registered, self.panel) = (true, true);
        }
    }

    fn leaves(&mut self) {
        self.registered = false;
        self.turn += 1;
    }
}

fn change_place<T>(change: impl FnOnce(&mut Place) -> T) -> Option<T> {
    tray(|t| {
        let changed = change(&mut t.place);
        stay::icon_shown(t.place.shown());
        changed
    })
}

fn connect(connection: Connection, event: Event) -> zbus::Result<()> {
    let messages = MessageIterator::from(&connection);
    let bus = DBusProxy::new(&connection)?;
    let rules = [
        format!("type='signal',sender='{WATCHER}',path='{WATCHER_PATH}',interface='{WATCHER}',member='StatusNotifierHostRegistered'"),
        format!("type='signal',sender='{WATCHER}',path='{WATCHER_PATH}',interface='{WATCHER}',member='StatusNotifierHostUnregistered'"),
        format!("type='signal',sender='org.freedesktop.DBus',interface='org.freedesktop.DBus',member='NameOwnerChanged',arg0='{WATCHER}'"),
    ];
    for rule in &rules {
        bus.add_match_rule(rule.as_str().try_into()?)?;
    }
    *lock() = Some(Tray { connection: connection.clone(), event, name: None, place: Place::default(), names: 0, revision: 0, staged: Vec::new(), staged_picture: None, shown: Content::default() });
    thread::Builder::new().name("loom-tray".into()).spawn(move || {
        for message in messages {
            let Ok(message) = message else { break };
            for change in changes(&message) {
                let has_tray = *change != LOST && has_tray(&connection);
                if change_place(|place| place.hears(*change, has_tray)) == Some(true) {
                    event(*change, 0);
                }
            }
        }
        let mut tray = lock();
        tray.take();
        stay::icon_shown(false);
        drop(tray);
        event(CLOSED, 0);
    })?;
    Ok(())
}

fn export(connection: &Connection, name: &str) -> zbus::Result<()> {
    connection.object_server().at(ITEM_PATH, Item)?;
    connection.object_server().at(MENU_PATH, Menu)?;
    connection.request_name(name)
}

#[ffi_export]
pub fn loom_tray_connect(event: extern "C" fn(u32, i32)) -> bool {
    lock().is_none() && Connection::session().and_then(|connection| connect(connection, event)).is_ok()
}

#[ffi_export]
pub fn loom_tray_separator(id: i32, parent: i32) {
    tray(|t| t.staged.push(Row { id, parent, label: None, checked: false, enabled: true }));
}

#[ffi_export]
pub fn loom_tray_command(id: i32, parent: i32, label: char_p::Ref<'_>, checked: bool, enabled: bool) {
    tray(|t| t.staged.push(Row { id, parent, label: Some(label.to_string()), checked, enabled }));
}

/// Sets the picture that the next `loom_tray_publish` shows in place of the named icon: `width * height` pixels of four bytes each, alpha first
/// (what the StatusNotifierItem `IconPixmap` property wants). A publish without it goes back to the named icon.
fn picture_of(width: i32, height: i32, bytes: &[u8]) -> Option<Pixmap> {
    let side = |n: i32| usize::try_from(n).ok().filter(|n| (1..=PICTURE_SIDE).contains(n));
    (side(width)? * side(height)? * 4 == bytes.len()).then(|| (width, height, bytes.to_vec()))
}

#[ffi_export]
pub fn loom_tray_picture(width: i32, height: i32, argb: c_slice::Ref<'_, u8>) {
    let picture = picture_of(width, height, argb.as_slice());
    tray(|t| t.staged_picture = picture);
}

#[ffi_export]
pub fn loom_tray_publish(id: char_p::Ref<'_>, title: char_p::Ref<'_>, icon: char_p::Ref<'_>, tooltip: char_p::Ref<'_>) {
    let Some((connection, icon_changed, tooltip_changed, rows_changed, revision)) = tray(|t| {
        let rows = std::mem::take(&mut t.staged);
        let picture = t.staged_picture.take();
        let picture_changed = t.shown.picture != picture;
        t.shown.picture = picture;
        replace_str(&mut t.shown.id, id.to_str());
        replace_str(&mut t.shown.title, title.to_str());
        let icon_changed = replace_str(&mut t.shown.icon, icon.to_str()) || picture_changed;
        let tooltip_changed = replace_str(&mut t.shown.tooltip, tooltip.to_str());
        let rows_changed = t.shown.rows != rows;
        t.shown.rows = rows;
        t.revision = t.revision.wrapping_add(1);
        t.name.is_some().then(|| (t.connection.clone(), icon_changed, tooltip_changed, rows_changed, t.revision))
    })
    .flatten() else {
        return;
    };
    let changed = [("NewIcon", icon_changed), ("NewToolTip", tooltip_changed)];
    let sent = changed
        .into_iter()
        .filter(|(_, changed)| *changed)
        .try_for_each(|(signal, _)| connection.emit_signal(None::<&str>, ITEM_PATH, ITEM, signal, &()))
        .and_then(|()| if !rows_changed { Ok(()) } else { connection.emit_signal(None::<&str>, MENU_PATH, MENU, "LayoutUpdated", &(revision, 0i32)) });
    if let Err(e) = sent {
        eprintln!("Loom tray: {e}");
    }
}

fn register() -> zbus::Result<bool> {
    let Some((connection, name, fresh, turn)) = tray(|t| {
        let fresh = t.name.is_none();
        if fresh {
            t.names += 1;
        }
        let name = t.name.get_or_insert_with(|| format!("{ITEM}-{}-{}", std::process::id(), t.names)).clone();
        (t.connection.clone(), name, fresh, t.place.turn)
    }) else {
        return Ok(false);
    };
    if fresh {
        export(&connection, &name)?;
    }
    if !has_tray(&connection) {
        return Ok(false);
    }
    Proxy::new(&connection, WATCHER, WATCHER_PATH, WATCHER)?.call_method("RegisterStatusNotifierItem", &(name,))?;
    change_place(|place| place.registers(turn));
    Ok(true)
}

#[ffi_export]
pub fn loom_tray_register() -> bool {
    register().unwrap_or_else(|e| {
        eprintln!("Loom tray: {e}");
        false
    })
}

#[ffi_export]
pub fn loom_tray_withdraw() {
    let Some((connection, name)) = tray(|t| {
        t.shown = Content::default();
        t.name.take().map(|name| (t.connection.clone(), name))
    })
    .flatten() else {
        return;
    };
    change_place(Place::leaves);
    let server = connection.object_server();
    let removed = connection.release_name(name).and(server.remove::<Menu, _>(MENU_PATH)).and(server.remove::<Item, _>(ITEM_PATH));
    if let Err(e) = removed {
        eprintln!("Loom tray: {e}");
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn row(id: i32, parent: i32, label: Option<&str>, checked: bool) -> Row {
        Row { id, parent, label: label.map(str::to_owned), checked, enabled: true }
    }

    fn content() -> Content {
        let rows = vec![row(7, 0, Some("Mute"), true), row(8, 0, None, false), row(9, 0, Some("Accounts"), false), row(12, 9, Some("First"), false)];
        Content { rows, ..Content::default() }
    }

    fn names(id: i32) -> Option<Vec<String>> {
        let mut names: Vec<_> = content().properties(id)?.into_keys().collect();
        names.sort();
        Some(names)
    }

    #[test]
    fn rows_are_found_by_their_numbers() {
        assert_eq!(names(0).unwrap(), ["children-display"]);
        assert_eq!(names(15).unwrap(), ["enabled", "label", "toggle-state", "toggle-type"]);
        assert_eq!(names(16).unwrap(), ["type"]);
        assert_eq!(names(18).unwrap(), ["children-display", "enabled", "label"]);
        assert_eq!(names(24).unwrap(), ["enabled", "label"]);
        for id in [1, 7, 14, -1, i32::MIN, i32::MAX] {
            assert_eq!(names(id), None);
        }
    }

    #[test]
    fn a_row_gets_a_new_number_when_its_check_mark_changes() {
        let numbers = |checked: bool| {
            let content = Content { rows: vec![row(7, 0, Some("Mute"), checked), row(8, 7, Some("1 hour"), false), row(9, 0, Some("Quit"), false)], ..Content::default() };
            let (_, _, children) = content.layout(0, -1).unwrap();
            children.into_iter().map(|child| <(i32, Properties, Vec<OwnedValue>)>::try_from(child).unwrap()).map(|(id, _, children)| (id, children.len())).collect::<Vec<_>>()
        };
        let (off, on) = (numbers(false), numbers(true));
        assert_ne!(off[0].0, on[0].0);
        assert_eq!((off[0].1, on[0].1, off[1]), (1, 1, on[1]));
        assert_eq!([off[0].0, on[0].0, off[1].0].map(published_id), [7, 7, 9]);
    }

    #[test]
    fn the_layout_stops_at_the_requested_depth() {
        fn nested(parent: i32, depth: i32) -> Option<Vec<usize>> {
            let (_, _, children) = content().layout(parent, depth)?;
            let count = |child: OwnedValue| Some(<(i32, Properties, Vec<OwnedValue>)>::try_from(child).ok()?.2.len());
            Some(children.into_iter().filter_map(count).collect())
        }
        assert_eq!(nested(0, -1).unwrap(), [0, 0, 1]);
        assert_eq!(nested(0, 2).unwrap(), [0, 0, 1]);
        assert_eq!(nested(0, 1).unwrap(), [0, 0, 0]);
        assert!(nested(0, 0).unwrap().is_empty());
        assert_eq!(nested(18, -1).unwrap(), [0]);
        assert_eq!(nested(1, -1), None);
    }

    #[test]
    fn an_icon_counts_while_it_is_registered_and_a_panel_shows_it() {
        let mut place = Place::default();
        place.registers(0);
        for (change, has_tray, shown, tells) in [
            (LEFT, true, true, false),
            (LEFT, false, false, false),
            (APPEARED, true, true, true),
            (APPEARED, false, false, false),
            (LOST, false, false, true),
            (APPEARED, true, false, true),
        ] {
            assert_eq!((place.hears(change, has_tray), place.shown()), (tells, shown), "{change} {has_tray}");
        }
    }

    #[test]
    fn an_answer_from_before_the_panel_left_does_not_count() {
        for leave in [|place: &mut Place| _ = place.hears(LOST, false), |place: &mut Place| _ = place.hears(LEFT, false), Place::leaves] {
            let mut place = Place::default();
            let turn = place.turn;
            leave(&mut place);
            place.registers(turn);
            assert!(!place.shown());
            place.registers(place.turn);
            assert!(place.shown());
        }
    }

    #[test]
    fn replace_str_reuses_buffer_and_reports_changes() {
        let mut value = String::with_capacity(32);
        value.push_str("alpha");
        let ptr = value.as_ptr();
        assert!(!replace_str(&mut value, "alpha"));
        assert_eq!(value.as_ptr(), ptr);
        assert!(replace_str(&mut value, "beta"));
        assert_eq!(value, "beta");
        assert_eq!(value.as_ptr(), ptr);
    }

    #[test]
    fn a_picture_needs_four_bytes_for_each_pixel_and_a_size_that_is_allowed() {
        assert_eq!(picture_of(2, 1, &[1; 8]), Some((2, 1, vec![1; 8])));
        assert_eq!(picture_of(2, 2, &[1; 8]), None);
        assert_eq!(picture_of(0, 1, &[]), None);
        assert_eq!(picture_of(-2, -1, &[1; 8]), None);
        assert_eq!(picture_of(1, 257, &vec![0; 257 * 4]), None);
        assert!(picture_of(256, 256, &vec![0; 256 * 256 * 4]).is_some());
    }

    #[test]
    fn a_picture_goes_out_as_the_array_of_width_height_and_bytes_that_panels_read() {
        let picture: Vec<Pixmap> = vec![(2, 1, vec![255, 1, 2, 3, 255, 4, 5, 6])];
        let value = Value::from(picture.clone());
        assert_eq!(value.value_signature().to_string(), "a(iiay)");
        assert_eq!(Vec::<Pixmap>::try_from(value).unwrap(), picture);
    }
}
