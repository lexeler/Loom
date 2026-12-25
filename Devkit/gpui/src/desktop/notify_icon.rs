use super::stay;
use gpui::App;
use image::{RgbaImage, imageops};
use safer_ffi::prelude::*;
use std::{
    borrow::Cow,
    cell::RefCell,
    collections::{HashMap, HashSet},
    io::Cursor,
    path::{Component, Path, PathBuf},
    sync::{
        Mutex, MutexGuard, PoisonError,
        mpsc::{self, Sender},
    },
    thread,
    time::{Duration, Instant},
};
use winsafe::{
    AnyResult, AtomStr, BmpPtrStr, GetSystemMetricsForDpi, HBITMAP, HINSTANCE, HIMAGELIST, HMENU, HWND, IdIdiStr, IdMenu, NOTIFYICONDATA, POINT, SIZE,
    Shell_NotifyIcon, SysResult, co,
    guard::DestroyIconGuard,
    gui::{WindowMain, WindowMainOpts},
    prelude::*,
};

type Event = extern "C" fn(u32, u32, u32);

const ACTIVATED: u32 = 1;
const SECONDARY: u32 = 2;
const COMMAND: u32 = 3;
const TASKBAR: u32 = 4;
const LOST: u32 = 5;

const CHECKED: u32 = 1;
const DISABLED: u32 = 2;
const SEPARATOR: u32 = 4;

const CLASS: &str = "LoomTrayHost";
const SHELL: &str = "Shell_TrayWnd";
const CALLBACK: co::WM = co::WM::APP;
const VERSION: u32 = 4;
const SELECT: u32 = 0x400;
const KEY_SELECT: u32 = 0x401;
const POLL: usize = 1;
const POLL_INTERVAL: u32 = 1000;
const REPEAT: Duration = Duration::from_millis(100);
const WAIT: Duration = Duration::from_secs(5);
const TOOLTIP_UNITS: usize = 127;
const ENTRY_LIMIT: usize = 512;
const DEPTH_LIMIT: u32 = 8;
const FILE_LIMIT: u64 = 4 << 20;
const SIDE_LIMIT: u32 = 1024;
const BASE_ICON: i32 = 16;
const BASE_DPI: u32 = 96;

static HOST: Mutex<Option<WindowMain>> = Mutex::new(None);
static EVENT: Mutex<Option<Event>> = Mutex::new(None);
static STAGED: Mutex<Staged> = Mutex::new(Staged::new());

thread_local! {
    static TRAY: RefCell<Tray> = RefCell::new(Tray::default());
}

fn lock<T>(mutex: &'static Mutex<T>) -> MutexGuard<'static, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

fn emit(kind: u32, id: u32, code: u32) {
    let event = *lock(&EVENT);
    if let Some(event) = event {
        event(kind, id, code);
    }
}

fn tooltip(text: &str) -> String {
    let mut units = 0;
    text.chars()
        .filter(|character| *character != '\0')
        .take_while(|character| {
            units += character.len_utf16();
            units <= TOOLTIP_UNITS
        })
        .collect()
}

fn label(text: &str) -> String {
    let mut label = String::new();
    for character in text.chars().filter(|character| *character != '\0') {
        match character {
            '&' => label.push_str("&&"),
            '\t' | '\n' | '\r' => label.push(' '),
            other => label.push(other),
        }
    }
    label
}

#[derive(Clone, Debug, PartialEq)]
struct Entry {
    depth: u32,
    command: u32,
    flags: u32,
    title: String,
}

#[derive(Clone, Debug, PartialEq)]
enum Node {
    Separator,
    Leaf { local: u16, title: String, checked: bool, enabled: bool },
    Branch { title: String, checked: bool, enabled: bool, children: Vec<Node> },
}

#[derive(Clone, Debug, Default, PartialEq)]
struct Layout {
    nodes: Vec<Node>,
    commands: Vec<u32>,
}

impl Layout {
    fn new(entries: &[Entry]) -> Layout {
        let entries = &entries[..entries.len().min(ENTRY_LIMIT)];
        let mut layout = Layout::default();
        let mut at = 0;
        layout.nodes = layout.level(entries, &mut at, 0);
        layout
    }

    fn level(&mut self, entries: &[Entry], at: &mut usize, depth: u32) -> Vec<Node> {
        let mut nodes = Vec::new();
        while let Some(entry) = entries.get(*at) {
            if entry.depth < depth {
                break;
            }
            *at += 1;
            if entry.flags & SEPARATOR != 0 {
                nodes.push(Node::Separator);
                continue;
            }
            let (title, checked, enabled) = (label(&entry.title), entry.flags & CHECKED != 0, entry.flags & DISABLED == 0);
            let has_children = entries.get(*at).is_some_and(|next| next.depth > entry.depth);
            if has_children && depth < DEPTH_LIMIT {
                let children = self.level(entries, at, entry.depth.max(depth) + 1);
                nodes.push(Node::Branch { title, checked, enabled, children });
            } else {
                while entries.get(*at).is_some_and(|next| next.depth > entry.depth) {
                    *at += 1;
                }
                let local = if enabled && entry.command != 0 {
                    self.commands.push(entry.command);
                    self.commands.len() as u16
                } else {
                    0
                };
                nodes.push(Node::Leaf { local, title, checked, enabled: enabled && local != 0 });
            }
        }
        nodes
    }

    fn command(&self, local: i32) -> Option<u32> {
        usize::try_from(local).ok().and_then(|local| local.checked_sub(1)).and_then(|index| self.commands.get(index).copied())
    }
}

fn build(nodes: &[Node]) -> SysResult<HMENU> {
    let mut menu = HMENU::CreatePopupMenu()?;
    let filled = fill(&menu, nodes);
    match filled {
        Ok(()) => Ok(menu),
        Err(error) => {
            let _ = menu.DestroyMenu();
            Err(error)
        }
    }
}

fn state(checked: bool, enabled: bool) -> co::MF {
    let mut flags = co::MF::ENABLED;
    if checked {
        flags |= co::MF::CHECKED;
    }
    if !enabled {
        flags |= co::MF::GRAYED;
    }
    flags
}

fn fill(menu: &HMENU, nodes: &[Node]) -> SysResult<()> {
    for node in nodes {
        match node {
            Node::Separator => menu.AppendMenu(co::MF::SEPARATOR, IdMenu::None, BmpPtrStr::None)?,
            Node::Leaf { local, title, checked, enabled } => {
                menu.AppendMenu(co::MF::STRING | state(*checked, *enabled), IdMenu::Id(*local), BmpPtrStr::from_str(title))?
            }
            Node::Branch { title, checked, enabled, children } => {
                let mut child = build(children)?;
                let added = menu.AppendMenu(co::MF::POPUP | state(*checked, *enabled), IdMenu::Menu(&child), BmpPtrStr::from_str(title));
                if added.is_err() {
                    let _ = child.DestroyMenu();
                }
                added?;
            }
        }
    }
    Ok(())
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum Signal {
    Activate,
    Secondary,
    Menu(i32, i32),
}

fn decode(wparam: usize, lparam: isize) -> Option<(u32, Signal)> {
    let bits = lparam as usize;
    let (message, id) = ((bits & 0xFFFF) as u32, ((bits >> 16) & 0xFFFF) as u32);
    let signal = match message {
        SELECT | KEY_SELECT => Signal::Activate,
        message if message == co::WM::MBUTTONUP.raw() => Signal::Secondary,
        message if message == co::WM::CONTEXTMENU.raw() => Signal::Menu((wparam & 0xFFFF) as u16 as i16 as i32, ((wparam >> 16) & 0xFFFF) as u16 as i16 as i32),
        _ => return None,
    };
    Some((id, signal))
}

#[derive(Default)]
struct Debounce {
    last: HashMap<u32, Instant>,
}

impl Debounce {
    fn accepts(&mut self, id: u32, now: Instant) -> bool {
        let fresh = self.last.get(&id).is_none_or(|last| now.saturating_duration_since(*last) > REPEAT);
        if fresh {
            self.last.insert(id, now);
        }
        fresh
    }
}

pub(super) fn icon_side(dpi: u32) -> u32 {
    let side = (BASE_ICON as u32 * dpi.max(BASE_DPI)).div_ceil(BASE_DPI).max(BASE_ICON as u32);
    let from_system = GetSystemMetricsForDpi(co::SM::CXSMICON, dpi.max(BASE_DPI)).ok().and_then(|side| u32::try_from(side).ok()).filter(|side| *side > 0);
    from_system.unwrap_or(side)
}

fn resolve(name: &str, base: Option<&Path>) -> Option<PathBuf> {
    let path = Path::new(name);
    let extension = path.extension()?.to_str()?.to_ascii_lowercase();
    if !matches!(extension.as_str(), "png" | "ico") || path.components().any(|part| part == Component::ParentDir) {
        return None;
    }
    if path.is_absolute() { Some(path.to_path_buf()) } else { base.map(|base| base.join(path)) }
}

fn decode_image(bytes: &[u8]) -> Option<RgbaImage> {
    let reader = image::ImageReader::new(Cursor::new(bytes)).with_guessed_format().ok()?;
    let format = reader.format()?;
    let (width, height) = reader.into_dimensions().ok()?;
    if width == 0 || height == 0 || width > SIDE_LIMIT || height > SIDE_LIMIT {
        return None;
    }
    let mut decoder = image::ImageReader::new(Cursor::new(bytes));
    decoder.set_format(format);
    Some(decoder.decode().ok()?.into_rgba8())
}

fn load(path: &Path) -> Option<RgbaImage> {
    if std::fs::metadata(path).ok()?.len() > FILE_LIMIT {
        return None;
    }
    decode_image(&std::fs::read(path).ok()?)
}

fn fit(width: u32, height: u32, side: u32) -> Option<(u32, u32, u32, u32)> {
    if width == 0 || height == 0 || side == 0 {
        return None;
    }
    let long = width.max(height) as u64;
    let scaled = |value: u32| ((value as u64 * side as u64 + long / 2) / long).clamp(1, side as u64) as u32;
    let (w, h) = (scaled(width), scaled(height));
    Some((w, h, (side - w) / 2, (side - h) / 2))
}

pub(super) fn pixels(image: &RgbaImage, side: u32) -> Option<Vec<u8>> {
    let (w, h, left, top) = fit(image.width(), image.height(), side)?;
    let resized = if (w, h) == (image.width(), image.height()) {
        Cow::Borrowed(image)
    } else {
        Cow::Owned(imageops::resize(image, w, h, imageops::FilterType::Lanczos3))
    };
    let mut bytes = vec![0u8; side as usize * side as usize * 4];
    for (x, y, pixel) in resized.enumerate_pixels() {
        let at = ((top + y) as usize * side as usize + (left + x) as usize) * 4;
        bytes[at..at + 4].copy_from_slice(&[pixel[2], pixel[1], pixel[0], pixel[3]]);
    }
    Some(bytes)
}

pub(super) fn icon_from(mut bytes: Vec<u8>, side: u32) -> Option<DestroyIconGuard> {
    if bytes.len() != side as usize * side as usize * 4 {
        return None;
    }
    let extent = SIZE::with(side as i32, side as i32);
    let bitmap = HBITMAP::CreateBitmap(extent, 1, 32, bytes.as_mut_ptr()).ok()?;
    let list = HIMAGELIST::Create(extent, co::ILC::COLOR32, 1, 1).ok()?;
    list.Add(&bitmap, None).ok()?;
    list.GetIcon(0, co::ILD::NORMAL).ok()
}

fn stock() -> Option<DestroyIconGuard> {
    HINSTANCE::NULL.LoadIcon(IdIdiStr::Idi(co::IDI::APPLICATION)).ok()
}

fn icon(name: Option<&str>, dpi: u32) -> Option<DestroyIconGuard> {
    let side = icon_side(dpi);
    let base = std::env::current_exe().ok().and_then(|exe| exe.parent().map(Path::to_path_buf));
    name.and_then(|name| resolve(name, base.as_deref()))
        .and_then(|path| load(&path))
        .and_then(|image| pixels(&image, side))
        .and_then(|bytes| icon_from(bytes, side))
        .or_else(stock)
}

struct Staged {
    icon: Option<String>,
    tooltip: String,
    entries: Vec<Entry>,
}

impl Staged {
    const fn new() -> Self {
        Staged { icon: None, tooltip: String::new(), entries: Vec::new() }
    }
}

struct Registered {
    name: Option<String>,
    tip: String,
    layout: Layout,
    icon: DestroyIconGuard,
}

#[derive(Default)]
struct Tray {
    items: HashMap<u32, Registered>,
    lost: HashSet<u32>,
    shell: Option<HWND>,
    dpi: u32,
    debounce: Debounce,
}

fn notify(message: co::NIM, owner: &HWND, id: u32, tip: Option<&str>, icon: Option<&mut DestroyIconGuard>) -> bool {
    let Some(window) = owner.GetAncestor(co::GA::ROOT) else { return false };
    let mut data = NOTIFYICONDATA::default();
    data.hWnd = window;
    data.uID = id;
    data.uVersion = VERSION;
    if message == co::NIM::ADD || message == co::NIM::MODIFY {
        data.uFlags = co::NIF::MESSAGE | co::NIF::TIP | co::NIF::SHOWTIP;
        data.uCallbackMessage = CALLBACK;
        data.set_szTip(&tooltip(tip.unwrap_or_default()));
    }
    let mut icon = icon;
    if let Some(icon) = icon.as_deref_mut() {
        data.uFlags |= co::NIF::ICON;
        std::mem::swap(&mut data.hIcon, &mut **icon);
    }
    let done = Shell_NotifyIcon(message, &data).is_ok();
    if let Some(icon) = icon {
        std::mem::swap(&mut data.hIcon, &mut **icon);
    }
    done
}

fn dpi_of(owner: &HWND) -> u32 {
    owner.GetDpiForWindow().max(BASE_DPI)
}

fn taken(id: u32) -> Option<Registered> {
    TRAY.with_borrow_mut(|tray| tray.items.remove(&id))
}

fn put(id: u32, registered: Registered) {
    TRAY.with_borrow_mut(|tray| tray.items.insert(id, registered));
}

fn report() {
    stay::icon_shown(TRAY.with_borrow(|tray| tray.items.keys().any(|id| !tray.lost.contains(id))));
}

fn add(owner: &HWND, id: u32, staged: Staged) -> bool {
    if id > 0xFFFF {
        return false;
    }
    if let Some(previous) = taken(id) {
        drop(previous);
        notify(co::NIM::DELETE, owner, id, None, None);
    }
    let dpi = dpi_of(owner);
    let Some(mut icon) = icon(staged.icon.as_deref(), dpi) else {
        report();
        return false;
    };
    let tip = tooltip(&staged.tooltip);
    let added = notify(co::NIM::ADD, owner, id, Some(&tip), Some(&mut icon)) && notify(co::NIM::SETVERSION, owner, id, None, None);
    if !added {
        notify(co::NIM::DELETE, owner, id, None, None);
        report();
        return false;
    }
    TRAY.with_borrow_mut(|tray| tray.dpi = dpi);
    put(id, Registered { name: staged.icon, tip, layout: Layout::new(&staged.entries), icon });
    TRAY.with_borrow_mut(|tray| tray.lost.remove(&id));
    report();
    true
}

fn modify(owner: &HWND, id: u32, staged: Staged) -> bool {
    let Some(mut item) = taken(id) else { return false };
    let dpi = dpi_of(owner);
    if staged.icon != item.name {
        if let Some(icon) = icon(staged.icon.as_deref(), dpi) {
            item.icon = icon;
            item.name = staged.icon;
        }
    }
    item.tip = tooltip(&staged.tooltip);
    item.layout = Layout::new(&staged.entries);
    let done = notify(co::NIM::MODIFY, owner, id, Some(&item.tip), Some(&mut item.icon));
    put(id, item);
    done
}

fn remove(owner: &HWND, id: u32) {
    if taken(id).is_some() {
        notify(co::NIM::DELETE, owner, id, None, None);
        report();
    }
}

fn clear(owner: &HWND) {
    let ids: Vec<u32> = TRAY.with_borrow(|tray| tray.items.keys().copied().collect());
    for id in ids {
        remove(owner, id);
    }
}

fn show_menu(owner: &HWND, id: u32, at: (i32, i32)) {
    let Some(layout) = TRAY.with_borrow(|tray| tray.items.get(&id).map(|item| item.layout.clone())) else { return };
    if layout.nodes.is_empty() {
        return;
    }
    let Ok(mut menu) = build(&layout.nodes) else { return };
    owner.SetForegroundWindow();
    let chosen = menu.TrackPopupMenu(co::TPM::RIGHTBUTTON | co::TPM::RETURNCMD | co::TPM::BOTTOMALIGN, POINT::with(at.0, at.1), owner);
    let _ = menu.DestroyMenu();
    if let Some(command) = chosen.ok().flatten().and_then(|local| layout.command(local)) {
        emit(COMMAND, id, command);
    }
}

fn receive(owner: &HWND, wparam: usize, lparam: isize) {
    let Some((id, signal)) = decode(wparam, lparam) else { return };
    if !TRAY.with_borrow(|tray| tray.items.contains_key(&id)) {
        return;
    }
    match signal {
        Signal::Activate => {
            if TRAY.with_borrow_mut(|tray| tray.debounce.accepts(id, Instant::now())) {
                emit(ACTIVATED, id, 0);
            }
        }
        Signal::Secondary => emit(SECONDARY, id, 0),
        Signal::Menu(x, y) => show_menu(owner, id, (x, y)),
    }
}

fn shell_window() -> Option<HWND> {
    HWND::FindWindow(Some(AtomStr::from_str(SHELL)), None).ok().flatten()
}

fn refresh(owner: &HWND) {
    let dpi = dpi_of(owner);
    if TRAY.with_borrow_mut(|tray| std::mem::replace(&mut tray.dpi, dpi)) == dpi {
        return;
    }
    let ids: Vec<u32> = TRAY.with_borrow(|tray| tray.items.keys().copied().collect());
    for id in ids {
        if let Some(mut item) = taken(id) {
            if let Some(icon) = icon(item.name.as_deref(), dpi) {
                item.icon = icon;
                notify(co::NIM::MODIFY, owner, id, Some(&item.tip), Some(&mut item.icon));
            }
            put(id, item);
        }
    }
}

fn poll(owner: &HWND) {
    let now = shell_window();
    let before = TRAY.with_borrow_mut(|tray| std::mem::replace(&mut tray.shell, now.as_ref().map(|window| window.GetAncestor(co::GA::ROOT).unwrap_or(HWND::NULL))));
    let changed = match (&before, &now) {
        (Some(old), Some(new)) => old != new,
        (None, None) => false,
        _ => true,
    };
    if changed {
        TRAY.with_borrow_mut(|tray| tray.lost = tray.items.keys().copied().collect());
        report();
        if before.is_some() {
            emit(LOST, 0, 0);
        }
        if now.is_some() {
            emit(TASKBAR, 0, 0);
        }
    }
    refresh(owner);
}

fn run(ready: Sender<WindowMain>) -> AnyResult<()> {
    let window = WindowMain::new(WindowMainOpts {
        class_name: CLASS,
        title: "Loom",
        style: co::WS::POPUP,
        ex_style: co::WS_EX::TOOLWINDOW | co::WS_EX::NOACTIVATE,
        size: (0, 0),
        ..Default::default()
    });
    let (created, called, polled) = (window.clone(), window.clone(), window.clone());
    window.on().wm_create(move |_| {
        TRAY.with_borrow_mut(|tray| tray.shell = shell_window());
        created.hwnd().SetTimer(POLL, POLL_INTERVAL, None)?;
        let _ = ready.send(created.clone());
        Ok(0)
    });
    window.on().wm(CALLBACK, move |message| {
        receive(called.hwnd(), message.wparam, message.lparam);
        Ok(0)
    });
    window.on().wm_timer(POLL, move || {
        poll(polled.hwnd());
        Ok(())
    });
    let result = window.run_main(Some(co::SW::HIDE)).map(|_| ());
    lock(&HOST).take();
    result
}

fn connect(event: Event) -> bool {
    *lock(&EVENT) = Some(event);
    let mut host = lock(&HOST);
    if host.is_some() {
        return true;
    }
    let (ready, wait) = mpsc::channel();
    if thread::Builder::new().name("loom-tray".into()).spawn(move || run(ready)).is_err() {
        return false;
    }
    match wait.recv_timeout(WAIT) {
        Ok(window) => {
            *host = Some(window);
            true
        }
        Err(_) => false,
    }
}

fn on_tray<T: Send + 'static>(work: impl FnOnce(&HWND) -> T + Send + 'static) -> Option<T> {
    let window = lock(&HOST).clone()?;
    let (done, result) = mpsc::channel();
    let owner = window.clone();
    window.run_ui_thread(move || {
        let _ = done.send(work(owner.hwnd()));
        Ok(())
    });
    result.try_recv().ok()
}

fn staged() -> Staged {
    std::mem::replace(&mut *lock(&STAGED), Staged::new())
}

pub fn watch(cx: &mut App) {
    cx.on_app_quit(|_| async { shutdown() }).detach();
}

fn shutdown() {
    on_tray(|owner| {
        clear(owner);
        let _ = owner.DestroyWindow();
    });
    lock(&HOST).take();
}

#[ffi_export]
pub fn loom_notify_icon_connect(event: extern "C" fn(u32, u32, u32)) -> bool {
    connect(event)
}

#[ffi_export]
pub fn loom_notify_icon_icon(name: char_p::Ref<'_>) {
    lock(&STAGED).icon = Some(name.to_str().to_owned()).filter(|name| !name.is_empty());
}

#[ffi_export]
pub fn loom_notify_icon_tooltip(text: char_p::Ref<'_>) {
    lock(&STAGED).tooltip = text.to_str().to_owned();
}

#[ffi_export]
pub fn loom_notify_icon_item(depth: u32, command: u32, flags: u32, title: char_p::Ref<'_>) {
    lock(&STAGED).entries.push(Entry { depth, command, flags, title: title.to_str().to_owned() });
}

#[ffi_export]
pub fn loom_notify_icon_add(id: u32) -> bool {
    let staged = staged();
    on_tray(move |owner| add(owner, id, staged)) == Some(true)
}

#[ffi_export]
pub fn loom_notify_icon_modify(id: u32) -> bool {
    let staged = staged();
    on_tray(move |owner| modify(owner, id, staged)) == Some(true)
}

#[ffi_export]
pub fn loom_notify_icon_remove(id: u32) {
    on_tray(move |owner| remove(owner, id));
}

#[cfg(test)]
mod tests {
    use super::*;

    fn entry(depth: u32, command: u32, flags: u32, title: &str) -> Entry {
        Entry { depth, command, flags, title: title.into() }
    }

    fn leaf(local: u16, title: &str, checked: bool, enabled: bool) -> Node {
        Node::Leaf { local, title: title.into(), checked, enabled }
    }

    #[test]
    fn tooltip_stops_at_the_shell_limit_without_splitting_characters() {
        assert_eq!(tooltip("Telegram"), "Telegram");
        assert_eq!(tooltip("a\0b"), "ab");
        assert_eq!(tooltip(&"a".repeat(200)).len(), 127);
        let emoji = "😀".repeat(100);
        let cut = tooltip(&emoji);
        assert_eq!(cut.encode_utf16().count(), 126);
        assert_eq!(cut.chars().count(), 63);
        assert_eq!(tooltip(&format!("{}😀", "a".repeat(126))), "a".repeat(126));
        assert_eq!(tooltip(&format!("{}😀", "a".repeat(125))).encode_utf16().count(), 127);
    }

    #[test]
    fn labels_show_ampersands_literally() {
        assert_eq!(label("Saved & Archived"), "Saved && Archived");
        assert_eq!(label("a\tb\nc"), "a b c");
        assert_eq!(label("x\0y"), "xy");
    }

    #[test]
    fn menu_ids_map_back_to_the_commands_of_enabled_items() {
        let layout = Layout::new(&[
            entry(0, 40, 0, "Open"),
            entry(0, 0, SEPARATOR, ""),
            entry(0, 41, CHECKED, "Mute"),
            entry(1, 42, 0, "1 hour"),
            entry(1, 0, DISABLED, "Forever"),
            entry(0, 0, DISABLED, "Quit"),
        ]);
        assert_eq!(
            layout.nodes,
            vec![
                leaf(1, "Open", false, true),
                Node::Separator,
                Node::Branch { title: "Mute".into(), checked: true, enabled: true, children: vec![leaf(2, "1 hour", false, true), leaf(0, "Forever", false, false)] },
                leaf(0, "Quit", false, false),
            ]
        );
        assert_eq!(layout.command(1), Some(40));
        assert_eq!(layout.command(2), Some(42));
        assert_eq!(layout.command(0), None);
        assert_eq!(layout.command(3), None);
        assert_eq!(layout.command(-1), None);
    }

    #[test]
    fn an_enabled_item_without_a_command_stays_disabled() {
        let layout = Layout::new(&[entry(0, 0, 0, "Orphan")]);
        assert_eq!(layout.nodes, vec![leaf(0, "Orphan", false, false)]);
        assert!(layout.commands.is_empty());
    }

    #[test]
    fn nesting_is_bounded_and_malformed_depths_are_repaired() {
        let layout = Layout::new(&[entry(0, 1, 0, "a"), entry(5, 2, 0, "b"), entry(0, 3, 0, "c")]);
        assert_eq!(layout.nodes.len(), 2);
        assert!(matches!(&layout.nodes[0], Node::Branch { children, .. } if children == &vec![leaf(1, "b", false, true)]));
        let deep: Vec<Entry> = (0..40).map(|depth| entry(depth, depth + 1, 0, "x")).collect();
        let layout = Layout::new(&deep);
        let mut depth = 0;
        let mut nodes = &layout.nodes;
        while let Some(Node::Branch { children, .. }) = nodes.first() {
            depth += 1;
            nodes = children;
        }
        assert!(depth <= DEPTH_LIMIT as usize + 1);
        let many: Vec<Entry> = (0..2000).map(|index| entry(0, index + 1, 0, "x")).collect();
        let layout = Layout::new(&many);
        assert_eq!(layout.nodes.len(), ENTRY_LIMIT);
        assert_eq!(layout.commands.len(), ENTRY_LIMIT);
    }

    #[test]
    fn notification_messages_decode_for_version_four() {
        let id = 7isize << 16;
        assert_eq!(decode(0, id | SELECT as isize), Some((7, Signal::Activate)));
        assert_eq!(decode(0, id | KEY_SELECT as isize), Some((7, Signal::Activate)));
        assert_eq!(decode(0, id | co::WM::MBUTTONUP.raw() as isize), Some((7, Signal::Secondary)));
        let anchor = (0xFFF6usize << 16) | 120;
        assert_eq!(decode(anchor, id | co::WM::CONTEXTMENU.raw() as isize), Some((7, Signal::Menu(120, -10))));
        assert_eq!(decode(0, id | co::WM::LBUTTONUP.raw() as isize), None);
        assert_eq!(decode(0, id | co::WM::MOUSEMOVE.raw() as isize), None);
    }

    #[test]
    fn a_keyboard_activation_that_repeats_the_selection_is_reported_once() {
        let mut debounce = Debounce::default();
        let start = Instant::now();
        assert!(debounce.accepts(1, start));
        assert!(!debounce.accepts(1, start + Duration::from_millis(20)));
        assert!(debounce.accepts(2, start + Duration::from_millis(20)));
        assert!(debounce.accepts(1, start + Duration::from_millis(500)));
    }

    #[test]
    fn icons_scale_with_the_monitor_and_keep_the_aspect_ratio() {
        assert!(icon_side(96) >= 16);
        assert!(icon_side(192) >= 32);
        assert!(icon_side(144) > icon_side(96));
        assert_eq!(fit(64, 64, 16), Some((16, 16, 0, 0)));
        assert_eq!(fit(64, 32, 16), Some((16, 8, 0, 4)));
        assert_eq!(fit(32, 64, 16), Some((8, 16, 4, 0)));
        assert_eq!(fit(1000, 1, 16), Some((16, 1, 0, 7)));
        assert_eq!(fit(0, 5, 16), None);
    }

    #[test]
    fn pixels_are_blue_green_red_alpha_on_a_square_canvas() {
        let image = RgbaImage::from_pixel(2, 1, image::Rgba([10, 20, 30, 40]));
        let bytes = pixels(&image, 4).unwrap();
        assert_eq!(bytes.len(), 64);
        let at = |x: usize, y: usize| &bytes[(y * 4 + x) * 4..(y * 4 + x) * 4 + 4];
        assert_eq!(at(0, 0), [0, 0, 0, 0]);
        assert_eq!(at(0, 1), [30, 20, 10, 40]);
        assert_eq!(at(3, 2), [30, 20, 10, 40]);
        assert_eq!(at(0, 3), [0, 0, 0, 0]);
    }

    #[test]
    fn icon_names_resolve_only_to_pictures_below_the_program_folder() {
        let base = Path::new("C:/Program Files/Loom");
        assert_eq!(resolve("tray.png", Some(base)), Some(base.join("tray.png")));
        assert_eq!(resolve("art/Tray.ICO", Some(base)), Some(base.join("art/Tray.ICO")));
        assert_eq!(resolve("C:/icons/a.png", None), Some(PathBuf::from("C:/icons/a.png")));
        assert_eq!(resolve("../a.png", Some(base)), None);
        assert_eq!(resolve("tray.exe", Some(base)), None);
        assert_eq!(resolve("tray", Some(base)), None);
        assert_eq!(resolve("tray.png", None), None);
    }

    #[test]
    fn pictures_that_are_not_images_or_are_too_large_are_refused() {
        assert!(decode_image(b"not an image").is_none());
        let mut bytes = Vec::new();
        RgbaImage::from_pixel(2, 2, image::Rgba([1, 2, 3, 4])).write_to(&mut Cursor::new(&mut bytes), image::ImageFormat::Png).unwrap();
        assert_eq!(decode_image(&bytes).map(|image| image.dimensions()), Some((2, 2)));
        let mut wide = Vec::new();
        RgbaImage::new(SIDE_LIMIT + 1, 1).write_to(&mut Cursor::new(&mut wide), image::ImageFormat::Png).unwrap();
        assert!(decode_image(&wide).is_none());
    }

    #[test]
    fn a_native_icon_is_a_color_bitmap_with_an_alpha_channel_of_the_requested_size() {
        let side = 24;
        let image = RgbaImage::from_pixel(side, side, image::Rgba([255, 0, 0, 128]));
        let icon = icon_from(pixels(&image, side).unwrap(), side).expect("icon");
        let mut info = icon.GetIconInfo().unwrap();
        let mut color = HBITMAP::CreateBitmap(SIZE::with(1, 1), 1, 1, std::ptr::null_mut()).unwrap();
        let mut mask = HBITMAP::CreateBitmap(SIZE::with(1, 1), 1, 1, std::ptr::null_mut()).unwrap();
        std::mem::swap(&mut *color, &mut info.hbmColor);
        std::mem::swap(&mut *mask, &mut info.hbmMask);
        let bitmap = color.GetObject().unwrap();
        assert_eq!((bitmap.bmWidth, bitmap.bmHeight, bitmap.bmBitsPixel), (side as i32, side as i32, 32));
    }

    #[test]
    fn exact_size_icon_decodes_and_converts_without_resizing() {
        let side = 32;
        let mut source = RgbaImage::from_pixel(side, side, image::Rgba([10, 20, 30, 255]));
        source.put_pixel(0, 0, image::Rgba([255, 0, 128, 200]));
        let mut bytes = Vec::new();
        source
            .write_to(&mut Cursor::new(&mut bytes), image::ImageFormat::Png)
            .unwrap();
        let decoded = decode_image(&bytes).unwrap();
        assert_eq!(decoded.dimensions(), (side, side));
        let bgra = pixels(&decoded, side).unwrap();
        assert_eq!(bgra.len(), side as usize * side as usize * 4);
        assert_eq!(&bgra[0..4], &[128, 0, 255, 200]);
        assert_eq!(&bgra[bgra.len() - 4..], &[30, 20, 10, 255]);
    }
}