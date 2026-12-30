use super::{
    Point,
    menu::{MenuAction, MenuEntry, MenuKey, MenuKeyboard, MenuText, step},
    submenu::{self, Arm, Entry, Focus, Rows, Way, WayStep},
};
use crate::model::Frame;
use std::collections::HashMap;

pub const INERT: u8 = 2;
pub const SEPARATOR: u8 = 1;
pub const ENABLED: u8 = 4;
pub const SUBMENU: u8 = 8;
pub const PICKS_WITH_SUBMENU: u8 = 16;
pub const HOVERS: u8 = 32;
const SEARCH_RESET: f64 = 0.3;

#[derive(Clone, Debug, Default)]
pub struct Row {
    pub title: String,
    pub searchable: String,
    pub equivalent: String,
    pub id: u64,
    pub source: u64,
    pub flags: u8,
}

impl Row {
    fn entry(&self, title: u64) -> Entry {
        Entry {
            id: (self.id != 0).then_some(self.id),
            source: (self.source != 0).then_some(self.source),
            title,
            selectable: self.flags & (SEPARATOR | INERT) == 0,
            enabled: self.flags & ENABLED != 0,
            submenu: self.flags & SUBMENU != 0,
            picks_with_submenu: self.flags & PICKS_WITH_SUBMENU != 0,
            hovers: self.flags & HOVERS != 0,
        }
    }

    fn item(&self) -> MenuEntry<'_> {
        MenuEntry {
            searchable: &self.searchable,
            equivalent: &self.equivalent,
            enabled: self.flags & ENABLED != 0,
            separator: self.flags & SEPARATOR != 0,
            inert: self.flags & INERT != 0,
            submenu: self.flags & SUBMENU != 0,
        }
    }
}

struct Pending {
    load: submenu::Load,
    title: String,
}

#[derive(Default)]
struct Level {
    serial: u64,
    pending: Option<(f64, Wait)>,
    hover: Option<(f64, usize)>,
    rows: Vec<Row>,
    parent: Option<usize>,
    selected: Option<usize>,
    hovered: Option<usize>,
    armed: Option<usize>,
    loading: Option<Pending>,
    way: Way,
}

#[derive(Clone, Copy)]
enum Wait {
    Rest,
    Open(usize),
}

struct Cancel {
    at: f64,
    child: u64,
    keyboard: u64,
}

struct Shortcut {
    at: f64,
    level: u64,
    row: usize,
    revision: u64,
}

/// What stands under the pointer at one level when a deadline comes.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Spot {
    pub row: Option<usize>,
    pub inside: bool,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub enum Due {
    #[default]
    Nothing,
    Open { level: usize, row: usize },
    Rest { level: usize },
    Hover { level: usize, row: usize },
    Close,
    Shortcut { level: usize, row: usize },
    Cancel(Change),
}

#[derive(Clone, Copy)]
enum Next {
    Pending(usize),
    Hover(usize),
    Cancel(usize),
    Close,
    Shortcut,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Change {
    pub selected: Option<Option<usize>>,
    pub reveal: bool,
    pub hovered: Option<Option<usize>>,
    pub timer: Option<Arm>,
    pub dismiss: Option<usize>,
    pub parent_cleared: bool,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct PointerChange {
    pub change: Change,
    pub stop_submenu: bool,
    pub open_after: Option<usize>,
    pub rest: bool,
    pub cancel_child: bool,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Pointer {
    pub rows: Rows,
    pub at: Point,
    pub submenu: Frame,
    pub handles_hover: bool,
    pub rested: bool,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct RowsChange {
    pub change: Change,
    pub child_parent: Option<usize>,
    pub present: Option<usize>,
    pub clear_hover: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum KeyAction {
    Pass,
    Consume,
    Close,
    Back,
    Activate(usize),
    Shortcut,
    Search,
    Select,
}

#[derive(Clone, Copy, Debug)]
pub struct KeyChange {
    pub action: KeyAction,
    pub quiet: bool,
    pub change: Change,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct ChildChange {
    pub change: Change,
    pub wanted: bool,
    pub open: bool,
    pub load: Option<u64>,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Loaded {
    pub request: u64,
    pub nonempty: bool,
    pub same_source: bool,
    pub has_source: bool,
    pub under: Option<usize>,
}

pub struct MenuStack {
    levels: Vec<Level>,
    submenus: bool,
    keyboard: MenuKeyboard,
    searched_at: f64,
    keyboard_revision: u64,
    revision: u64,
    request: u64,
    serial: u64,
    cancels: Vec<Cancel>,
    leaving: Option<f64>,
    shortcut: Option<Shortcut>,
}

impl MenuStack {
    pub fn new(submenus: bool) -> Self {
        Self {
            levels: Vec::new(),
            submenus,
            keyboard: MenuKeyboard::new(submenus),
            searched_at: f64::NEG_INFINITY,
            keyboard_revision: 0,
            revision: 0,
            request: 0,
            serial: 0,
            cancels: Vec::new(),
            leaving: None,
            shortcut: None,
        }
    }

    pub fn count(&self) -> usize {
        self.levels.len()
    }

    pub fn revision(&self) -> u64 {
        self.revision
    }

    pub fn keyboard_revision(&self) -> u64 {
        self.keyboard_revision
    }

    pub fn selected(&self, level: usize) -> Option<usize> {
        self.levels.get(level)?.selected
    }

    pub fn hovered(&self, level: usize) -> Option<usize> {
        self.levels.get(level)?.hovered
    }

    pub fn flags(&self, level: usize) -> impl Iterator<Item = u8> + '_ {
        self.levels
            .get(level)
            .into_iter()
            .flat_map(|l| l.rows.iter().map(|r| r.flags))
    }

    fn entry(&self, level: usize, row: usize) -> Option<Entry> {
        Some(self.levels.get(level)?.rows.get(row)?.entry(0))
    }

    pub fn select(&mut self, level: usize, row: Option<usize>, reveals: bool) -> Change {
        let mut change = Change::default();
        if let Some(l) = self.levels.get_mut(level)
            && l.selected != row
        {
            l.selected = row;
            change.selected = Some(row);
            change.reveal = reveals && row.is_some();
        }
        change
    }

    fn hover(&mut self, level: usize, row: Option<usize>) -> Option<Option<usize>> {
        let l = self.levels.get_mut(level)?;
        (l.hovered != row).then(|| {
            l.hovered = row;
            row
        })
    }

    pub fn arm(
        &mut self,
        level: usize,
        row: Option<usize>,
        handles_hover: bool,
        now: f64,
    ) -> Option<Arm> {
        let entry = row.and_then(|row| self.entry(level, row));
        let l = self.levels.get_mut(level)?;
        let arm = submenu::arm_entry(row, l.armed, entry, handles_hover)?;
        l.armed = row;
        l.hover = match arm {
            Arm::Cancel => None,
            Arm::Schedule(row) => Some((now + submenu::HOVER_DELAY, row)),
        };
        Some(arm)
    }

    fn deadlines(&self) -> impl Iterator<Item = (f64, Next)> + '_ {
        let levels = self.levels.iter().enumerate().flat_map(|(i, l)| {
            let pending = l.pending.map(|(at, _)| (at, Next::Pending(i)));
            let hover = l.hover.map(|(at, _)| (at, Next::Hover(i)));
            pending.into_iter().chain(hover)
        });
        let cancels = self.cancels.iter().enumerate();
        levels
            .chain(cancels.map(|(i, c)| (c.at, Next::Cancel(i))))
            .chain(self.leaving.map(|at| (at, Next::Close)))
            .chain(self.shortcut.as_ref().map(|s| (s.at, Next::Shortcut)))
    }

    fn next(&self) -> Option<(f64, Next)> {
        self.deadlines().min_by(|a, b| a.0.total_cmp(&b.0))
    }

    /// Seconds until the earliest deadline.
    pub fn wake(&self, now: f64) -> Option<f64> {
        self.next().map(|(at, _)| (at - now).max(0.))
    }

    fn place(&self, serial: u64) -> Option<usize> {
        self.levels.iter().position(|l| l.serial == serial)
    }

    /// Takes one deadline that has come; `spot` asks where the pointer is now.
    pub fn due(&mut self, now: f64, spot: impl Fn(usize, &[u8]) -> Spot) -> Due {
        let Some((at, next)) = self.next() else {
            return Due::Nothing;
        };
        if at > now {
            return Due::Nothing;
        }
        match next {
            Next::Pending(level) => match self.levels[level].pending.take() {
                Some((_, Wait::Rest)) => Due::Rest { level },
                Some((_, Wait::Open(row))) => {
                    let flags = self.flags(level).collect::<Vec<_>>();
                    if spot(level, &flags).row == Some(row) && row < flags.len() {
                        Due::Open { level, row }
                    } else {
                        Due::Nothing
                    }
                }
                None => Due::Nothing,
            },
            Next::Hover(level) => match self.levels[level].hover.take() {
                Some((_, row)) if row < self.levels[level].rows.len() => Due::Hover { level, row },
                _ => Due::Nothing,
            },
            Next::Cancel(i) => {
                let cancel = self.cancels.remove(i);
                let Some(child) = self.place(cancel.child).filter(|child| *child > 0) else {
                    return Due::Nothing;
                };
                let flags = self.flags(child).collect::<Vec<_>>();
                let inside = spot(child, &flags).inside;
                let flags = self.flags(child - 1).collect::<Vec<_>>();
                let under = if inside { None } else { spot(child - 1, &flags).row };
                Due::Cancel(self.cancel_due(child, cancel.keyboard, inside, under))
            }
            Next::Close => {
                self.leaving = None;
                Due::Close
            }
            Next::Shortcut => {
                let Some(shortcut) = self.shortcut.take() else {
                    return Due::Nothing;
                };
                let last = self.levels.len().checked_sub(1);
                match self.place(shortcut.level) {
                    Some(level) if Some(level) == last && shortcut.revision == self.revision => {
                        Due::Shortcut {
                            level,
                            row: shortcut.row,
                        }
                    }
                    _ => Due::Nothing,
                }
            }
        }
    }

    /// The pointer of a hover menu is over its button or a level, or outside all of them.
    pub fn check_hover(&mut self, inside: bool, now: f64) {
        if inside {
            self.leaving = None;
        } else if self.leaving.is_none() {
            self.leaving = Some(now + submenu::CLOSE_DELAY);
        }
    }

    /// The row of a key equivalent is lit for a moment before it is picked.
    pub fn shortcut(&mut self, level: usize, row: usize, now: f64) -> bool {
        let Some(serial) = self.levels.get(level).map(|l| l.serial) else {
            return false;
        };
        let revision = self.revision;
        let waits = self
            .shortcut
            .as_ref()
            .is_some_and(|s| s.level == serial && s.revision == revision);
        if waits {
            return false;
        }
        self.shortcut = Some(Shortcut {
            at: now + submenu::SHORTCUT_DELAY,
            level: serial,
            row,
            revision,
        });
        true
    }

    fn dismiss(&mut self, from: usize, change: &mut Change) {
        let Some(parent_row) = self.levels.get(from).map(|l| l.parent) else {
            return;
        };
        let count = self.levels.len();
        let Some(clear) = submenu::dismiss(
            from,
            count,
            || self.levels[from - 1].selected,
            || parent_row,
        ) else {
            return;
        };
        self.levels.truncate(from);
        change.dismiss = Some(from);
        if clear {
            change.parent_cleared = self.select(from - 1, None, true).selected.is_some();
        }
    }

    pub fn rows(
        &mut self,
        level: usize,
        rows: Vec<Row>,
        parent: Option<usize>,
        from: Option<Point>,
        keyboard: bool,
        now: f64,
    ) -> RowsChange {
        let mut answer = RowsChange::default();
        if level >= self.levels.len() {
            if level == self.levels.len() {
                self.serial = self.serial.wrapping_add(1);
                self.levels.push(Level {
                    serial: self.serial,
                    rows,
                    parent,
                    way: from.map(Way::from).unwrap_or_default(),
                    ..Default::default()
                });
                if keyboard {
                    answer.change = self.first(level);
                }
            }
            return answer;
        }
        let mut titles = HashMap::new();
        let mut entries = |rows: &[Row]| {
            rows.iter()
                .map(|r| {
                    let next = titles.len() as u64;
                    r.entry(*titles.entry(r.title.clone()).or_insert(next))
                })
                .collect::<Vec<_>>()
        };
        let new = entries(&rows);
        let old = entries(&self.levels[level].rows);
        let pending = self.levels[level].pending.is_some();
        let update = submenu::update(
            &new,
            &old,
            level,
            self.levels.get(level + 1).and_then(|l| l.parent),
            self.levels[level].selected,
            self.levels[level].hovered,
        );
        if let Some(from) = update.dismiss_from {
            self.dismiss(from, &mut answer.change);
            if from == level {
                return answer;
            }
        }
        self.revision = self.revision.wrapping_add(1);
        self.levels[level].rows = rows;
        if let Some(child) = self.levels.get_mut(level + 1) {
            child.parent = update.child;
            answer.child_parent = update.child;
        }
        let selected = if update.clear_selection || self.levels[level].selected.is_none() {
            None
        } else {
            update.selected
        };
        let lit = self.select(level, selected, false);
        answer.change.selected = lit.selected;
        answer.clear_hover = update.clear_hover;
        if update.clear_hover {
            answer.change.hovered = self.hover(level, None);
        }
        if let Some(row) = update.gained_selected
            && self.levels[level].selected == Some(row)
        {
            answer.present = Some(row);
        } else if !pending && let Some(row) = update.gained_hovered {
            self.levels[level].pending = Some((now + submenu::OPEN_DELAY, Wait::Open(row)));
        }
        for l in self.levels.iter_mut().skip(level) {
            if l.hover.take().is_some() {
                l.armed = None;
            }
        }
        answer
    }

    pub fn pointer(&mut self, level: usize, event: Pointer, now: f64) -> PointerChange {
        self.leaving = None;
        let pending = self.levels.get(level).is_some_and(|l| l.pending.is_some());
        let answer = self.moved(level, event, pending, now);
        if answer.cancel_child
            && let Some(child) = self.levels.get(level + 1)
        {
            self.cancels.push(Cancel {
                at: now + submenu::CLOSE_DELAY,
                child: child.serial,
                keyboard: self.keyboard_revision,
            });
        }
        if let Some(l) = self.levels.get_mut(level) {
            if answer.stop_submenu {
                l.pending = None;
            }
            if answer.rest {
                l.pending = Some((now + submenu::WAY_REST, Wait::Rest));
            }
            if let Some(row) = answer.open_after {
                l.pending = Some((now + submenu::OPEN_DELAY, Wait::Open(row)));
            }
        }
        answer
    }

    fn moved(&mut self, level: usize, event: Pointer, pending: bool, now: f64) -> PointerChange {
        let mut answer = PointerChange::default();
        if level >= self.levels.len() {
            return answer;
        }
        if event.rested
            && let Some(child) = self.levels.get_mut(level + 1)
        {
            child.way = Way::default();
        }
        self.levels[level].way = Way::default();
        let mut child_parent = None;
        if let Some(child) = self.levels.get_mut(level + 1) {
            child_parent = child.parent;
            let way = child.way.step(event.at, event.submenu);
            if way != WayStep::Off {
                answer.change.hovered = self.hover(level, child_parent);
                answer.change.timer = self.arm(level, child_parent, event.handles_hover, now);
                answer.change.selected = self.select(level, child_parent, false).selected;
                answer.rest = way == WayStep::Ahead || !pending;
                answer.stop_submenu = answer.rest;
                return answer;
            }
        }
        let child = level + 1 < self.levels.len();
        let l = &self.levels[level];
        let moved = submenu::pointer_entries(
            event.rows,
            |row| l.rows.get(row).map(|r| r.entry(0)),
            l.selected,
            child_parent,
        );
        answer.change.hovered = self.hover(level, moved.highlighted);
        answer.change.timer = self.arm(level, moved.highlighted, event.handles_hover, now);
        if moved.clears_selection {
            answer.change.selected = self.select(level, None, true).selected;
        }
        if child {
            if moved.leaves_submenu {
                answer.cancel_child = true;
            } else {
                self.levels[level + 1].way = Way::from(event.at);
            }
        }
        answer.stop_submenu = true;
        answer.open_after = moved.opening;
        answer
    }

    pub fn exited(&mut self, level: usize, handles_hover: bool, now: f64) -> Change {
        let change = Change {
            hovered: self.hover(level, None),
            timer: self.arm(level, None, handles_hover, now),
            ..Default::default()
        };
        if let Some(l) = self.levels.get_mut(level) {
            l.pending = None;
        }
        change
    }

    pub fn cancel_due(
        &mut self,
        child: usize,
        keyboard_revision: u64,
        inside: bool,
        under: Option<usize>,
    ) -> Change {
        let mut change = Change::default();
        if let Some(l) = self.levels.get(child)
            && !l.way.is_on()
            && child > 0
            && keyboard_revision == self.keyboard_revision
            && !inside
            && (l.parent.is_none() || l.parent != under)
        {
            self.dismiss(child, &mut change);
        }
        change
    }

    pub fn key(
        &mut self,
        rules: &impl MenuText,
        key: MenuKey<'_>,
        rtl: bool,
        now: f64,
    ) -> KeyChange {
        let mut answer = KeyChange {
            action: KeyAction::Pass,
            quiet: false,
            change: Change::default(),
        };
        let Some(active) = self.levels.len().checked_sub(1) else {
            return answer;
        };
        if self.submenus {
            self.keyboard_revision = self.keyboard_revision.wrapping_add(1);
            for l in &mut self.levels {
                l.armed = None;
                l.pending = None;
                l.hover = None;
            }
            answer.quiet = true;
        }
        if now - self.searched_at >= SEARCH_RESET {
            self.keyboard = MenuKeyboard::new(self.submenus);
        }
        let l = &self.levels[active];
        let items = l.rows.iter().map(Row::item).collect::<Vec<_>>();
        let parent = if active > 0 { l.parent } else { None };
        let Ok(action) =
            self.keyboard
                .press(rules, key, &items, l.selected, l.hovered, parent, rtl)
        else {
            return answer;
        };
        answer.action = match action {
            MenuAction::Pass => KeyAction::Pass,
            MenuAction::Consume => KeyAction::Consume,
            MenuAction::Close => KeyAction::Close,
            MenuAction::Back(row) => {
                self.dismiss(active, &mut answer.change);
                let left = self.levels.len().saturating_sub(1);
                if self.entry(left, row).is_some() {
                    let lit = self.select(left, Some(row), true);
                    (answer.change.selected, answer.change.reveal) = (lit.selected, lit.reveal);
                }
                KeyAction::Back
            }
            MenuAction::Activate(row) => {
                answer.change = self.select(active, Some(row), true);
                KeyAction::Activate(row)
            }
            MenuAction::Shortcut(_) => KeyAction::Shortcut,
            MenuAction::Search(row) => {
                self.searched_at = now;
                if row.is_some() {
                    answer.change = self.select(active, row, true);
                }
                KeyAction::Search
            }
            MenuAction::Select(row) => {
                answer.change = self.select(active, row, true);
                KeyAction::Select
            }
        };
        answer
    }

    pub fn activate(&self, level: usize, row: usize, by_mouse: bool) -> submenu::Activation {
        self.entry(level, row)
            .map_or(submenu::Activation::Ignore, |e| {
                submenu::activate(e, by_mouse)
            })
    }

    pub fn child(
        &mut self,
        level: usize,
        row: usize,
        empty: bool,
        can_load: bool,
        keyboard: bool,
    ) -> ChildChange {
        let mut answer = ChildChange::default();
        let count = self.levels.len();
        if level >= count || row >= self.levels[level].rows.len() {
            return answer;
        }
        if level + 1 < count {
            if self.levels[level + 1].parent == Some(row) {
                if keyboard && level + 2 == count {
                    answer.change = self.first(level + 1);
                }
                return answer;
            }
            self.dismiss(level + 1, &mut answer.change);
        }
        answer.wanted = true;
        let l = &mut self.levels[level];
        if !empty {
            answer.open = true;
        } else if can_load && l.loading.as_ref().is_none_or(|p| p.load.row != row) {
            self.request = self.request.wrapping_add(1);
            let r = &l.rows[row];
            l.loading = Some(Pending {
                load: submenu::Load {
                    request: self.request,
                    row,
                    title: 1,
                    source: (r.source != 0).then_some(r.source),
                    keyboard_revision: self.keyboard_revision,
                },
                title: r.title.clone(),
            });
            answer.load = Some(self.request);
        }
        answer
    }

    fn first(&mut self, level: usize) -> Change {
        let Some(l) = self.levels.get(level) else {
            return Change::default();
        };
        let items = l.rows.iter().map(Row::item).collect::<Vec<_>>();
        let first = step(&items, None, true, self.submenus);
        self.select(level, first, true)
    }

    /// Request 0 is rows set from outside: the row has a submenu from now on.
    pub fn loaded(&mut self, level: usize, row: usize, loaded: Loaded) -> Option<Option<Focus>> {
        let revision = self.keyboard_revision;
        let l = self.levels.get_mut(level)?;
        if loaded.request == 0 {
            l.rows.get_mut(row)?.flags |= SUBMENU;
            return None;
        }
        let pending = l
            .loading
            .as_ref()
            .filter(|p| p.load.request == loaded.request)?;
        let load = pending.load;
        let asked = submenu::Load {
            row: 0,
            title: 1,
            source: loaded.has_source.then_some(1),
            ..load
        };
        let current = l.rows.get(load.row).map(|r| Entry {
            source: if loaded.same_source {
                asked.source
            } else {
                Some(2)
            },
            ..r.entry(u64::from(r.title == pending.title))
        });
        let accepted = asked.accept(&mut Some(load.request), current.as_slice(), loaded.nonempty);
        l.loading = None;
        let selected = l.selected;
        if !accepted {
            return None;
        }
        Some(load.focus(revision, || loaded.under, || selected))
    }
}

#[cfg(test)]
#[path = "menu_stack_tests.rs"]
mod tests;
