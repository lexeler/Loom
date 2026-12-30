use crate::menu;
use crate::scroll::ControlRect;
use crate::{FAILED_ANSWER, LoomBridgeAnswer, keep, with};
use loom_runtime::controls::{
    Point,
    keyboard::{COMMAND, CONTROL, OPTION, SHIFT},
    menu::{MenuKey, UnicodeMenuText},
    menu_stack::{Change, Due, KeyAction, Loaded, MenuStack, Pointer, Row, Spot},
    submenu::{Focus, Rows},
};
use loom_runtime::model::Frame;
use std::sync::{LazyLock, Mutex, PoisonError};
use std::time::Instant;

fn now() -> f64 {
    static START: LazyLock<Instant> = LazyLock::new(Instant::now);
    START.elapsed().as_secs_f64()
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct RowText {
    id: u64,
    source: u64,
    title: u32,
    searchable: u32,
    equivalent: u32,
    flags: u8,
}

/// What an event changed. -1 is no row or level. `wake` is the seconds until the next
/// deadline: -1 is none, -2 keeps the one that runs.
#[repr(C)]
pub struct Step {
    stack: LoomBridgeAnswer,
    revision: u64,
    load: u64,
    selected: isize,
    hovered: isize,
    dismiss: isize,
    child_parent: isize,
    present: isize,
    level: isize,
    wake: f64,
    row: isize,
    action: u8,
    selects: bool,
    reveals: bool,
    hovers: bool,
    cleared: bool,
    opens: bool,
}

impl Step {
    pub const NONE: Self = Self {
        stack: FAILED_ANSWER,
        revision: 0,
        load: 0,
        selected: -1,
        hovered: -1,
        dismiss: -1,
        child_parent: -1,
        present: -1,
        level: -1,
        wake: -2.,
        row: -1,
        action: 0,
        selects: false,
        reveals: false,
        hovers: false,
        cleared: false,
        opens: false,
    };

    fn changed(stack: &MenuStack, change: Change) -> Self {
        Self {
            revision: stack.revision(),
            selected: output(change.selected.flatten()),
            selects: change.selected.is_some(),
            reveals: change.reveal,
            hovered: output(change.hovered.flatten()),
            hovers: change.hovered.is_some(),
            wake: stack.wake(now()).unwrap_or(-1.),
            dismiss: output(change.dismiss),
            cleared: change.parent_cleared,
            ..Self::NONE
        }
    }
}

fn index(row: isize) -> Option<usize> {
    row.try_into().ok()
}

fn output(row: Option<usize>) -> isize {
    row.map_or(-1, |row| row as isize)
}

fn texts<'a>(text: &mut &'a str, length: u32) -> Option<&'a str> {
    let (value, rest) = text.split_at_checked(length as usize)?;
    *text = rest;
    Some(value)
}

fn on(id: u64, work: impl FnOnce(&mut MenuStack) -> Step) -> Step {
    with::<Mutex<MenuStack>, _>(id, |stack| {
        work(&mut stack.lock().unwrap_or_else(PoisonError::into_inner))
    })
    .unwrap_or(Step::NONE)
}

pub struct Opening {
    pub level: usize,
    pub parent: isize,
    pub submenus: bool,
    pub from: Option<Point>,
    pub keyboard: bool,
}

pub fn rows(id: u64, opening: Opening, rows: &[RowText], mut text: &str) -> Step {
    let rows = rows
        .iter()
        .map(|r| {
            Some(Row {
                title: texts(&mut text, r.title)?.to_owned(),
                searchable: texts(&mut text, r.searchable)?.to_owned(),
                equivalent: texts(&mut text, r.equivalent)?.to_owned(),
                id: r.id,
                source: r.source,
                flags: r.flags,
            })
        })
        .collect::<Option<Vec<_>>>();
    let Some(rows) = rows else {
        return Step::NONE;
    };
    let kept = if with::<Mutex<MenuStack>, _>(id, |_| ()).is_some() {
        None
    } else {
        Some(keep(
            |_| 0,
            || Some(Mutex::new(MenuStack::new(opening.submenus))),
        ))
    };
    let id = kept.as_ref().map_or(id, |answer| answer.id);
    let mut step = on(id, |stack| {
        let change = stack.rows(
            opening.level,
            rows,
            index(opening.parent),
            opening.from,
            opening.keyboard,
            now(),
        );
        Step {
            child_parent: output(change.child_parent),
            present: output(change.present),
            ..Step::changed(stack, change.change)
        }
    });
    if let Some(kept) = kept {
        step.stack = kept;
    }
    step
}

pub fn select(id: u64, level: usize, row: isize, reveals: bool) -> Step {
    on(id, |stack| {
        let change = stack.select(level, index(row), reveals);
        Step::changed(stack, change)
    })
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct PointerEvent {
    page: u64,
    x: f64,
    y: f64,
    screen_x: f64,
    screen_y: f64,
    submenu: ControlRect,
    handles: bool,
    rested: bool,
}

pub fn pointer(id: u64, level: usize, event: PointerEvent) -> Step {
    on(id, |stack| {
        let flags = stack.flags(level).collect::<Vec<_>>();
        let hit = menu::live_rows(event.page, &flags, event.x, event.y, true);
        let change = stack.pointer(
            level,
            Pointer {
                rows: Rows {
                    hovered: index(hit.hovered),
                    highlighted: index(hit.highlighted),
                },
                at: Point {
                    x: event.screen_x,
                    y: event.screen_y,
                },
                submenu: Frame {
                    x: event.submenu.x,
                    y: event.submenu.y,
                    width: event.submenu.width,
                    height: event.submenu.height,
                },
                handles_hover: event.handles,
                rested: event.rested,
            },
            now(),
        );
        Step::changed(stack, change.change)
    })
}

/// Where the pointer is on the page of one level.
#[repr(C)]
#[derive(Clone, Copy)]
pub struct PointerSpot {
    page: u64,
    x: f64,
    y: f64,
    inside: bool,
}

pub fn exited(id: u64, level: usize, handles: bool, leaves: bool, inside: bool) -> Step {
    on(id, |stack| {
        if leaves {
            stack.check_hover(inside, now());
        }
        let change = stack.exited(level, handles, now());
        Step::changed(stack, change)
    })
}

pub fn route(id: u64, code: u32, context: menu::Context, interacted: bool) -> menu::Route {
    let (known, inside) = (context.hover_known, context.hover_inside);
    let mut route = menu::route(code, context, interacted);
    route.wake = if route.action == menu::CHECK_HOVER && known {
        check_hover(id, inside)
    } else {
        -2.
    };
    route
}

fn check_hover(id: u64, inside: bool) -> f64 {
    with::<Mutex<MenuStack>, _>(id, |stack| {
        let mut stack = stack.lock().unwrap_or_else(PoisonError::into_inner);
        stack.check_hover(inside, now());
        stack.wake(now()).unwrap_or(-1.)
    })
    .unwrap_or(-2.)
}

pub fn shortcut(id: u64, level: usize, row: usize) -> Step {
    on(id, |stack| {
        let waits = stack.shortcut(level, row, now());
        Step {
            opens: waits,
            ..Step::changed(stack, Change::default())
        }
    })
}

pub fn due(id: u64, spots: &[PointerSpot]) -> Step {
    on(id, |stack| {
        let due = stack.due(now(), |level, flags| {
            spots.get(level).map_or_else(Spot::default, |s| Spot {
                row: index(menu::live_rows(s.page, flags, s.x, s.y, false).hovered),
                inside: s.inside,
            })
        });
        let change = match due {
            Due::Cancel(change) => change,
            _ => Change::default(),
        };
        let (action, level, row) = match due {
            Due::Nothing | Due::Cancel(_) => (0, -1, -1),
            Due::Open { level, row } => (1, level as isize, row as isize),
            Due::Rest { level } => (2, level as isize, -1),
            Due::Hover { level, row } => (3, level as isize, row as isize),
            Due::Close => (4, -1, -1),
            Due::Shortcut { level, row } => (5, level as isize, row as isize),
        };
        Step {
            action,
            level,
            row,
            ..Step::changed(stack, change)
        }
    })
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct Stroke {
    time: f64,
    name: u32,
    characters: u32,
    prefix: u32,
    rtl: bool,
    with_command: bool,
    repeated: bool,
    shortcut: bool,
    enter: bool,
}

pub fn key(id: u64, stroke: Stroke, mut text: &str) -> Step {
    let (Some(name), Some(characters), Some(prefix)) = (
        texts(&mut text, stroke.name),
        texts(&mut text, stroke.characters),
        texts(&mut text, stroke.prefix),
    ) else {
        return Step::NONE;
    };
    let modifiers = prefix.chars().fold(0, |flags, c| {
        flags
            | match c {
                '⌃' => CONTROL,
                '⌥' => OPTION,
                '⇧' => SHIFT,
                '⌘' => COMMAND,
                _ => 0,
            }
    });
    on(id, |stack| {
        let change = stack.key(
            &UnicodeMenuText,
            MenuKey {
                name,
                characters,
                flags: if stroke.with_command { COMMAND } else { 0 },
                repeat: stroke.repeated,
                return_flags: stroke.enter.then_some(modifiers),
                shortcut: stroke.shortcut.then_some(""),
            },
            stroke.rtl,
            stroke.time,
        );
        let (action, row) = match change.action {
            KeyAction::Pass => (0, -1),
            KeyAction::Consume => (1, -1),
            KeyAction::Close => (2, -1),
            KeyAction::Back => (3, -1),
            KeyAction::Activate(row) => (4, row as isize),
            KeyAction::Shortcut => (5, -1),
            KeyAction::Search => (6, -1),
            KeyAction::Select => (7, -1),
        };
        Step {
            action,
            row,
            ..Step::changed(stack, change.change)
        }
    })
}

pub fn child(
    id: u64,
    level: usize,
    row: isize,
    empty: bool,
    can_load: bool,
    keyboard: bool,
) -> Step {
    let Some(row) = index(row) else {
        return Step::NONE;
    };
    on(id, |stack| {
        let change = stack.child(level, row, empty, can_load, keyboard);
        Step {
            action: u8::from(change.wanted),
            opens: change.open,
            load: change.load.unwrap_or(0),
            ..Step::changed(stack, change.change)
        }
    })
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct Arrival {
    request: u64,
    under: isize,
    nonempty: bool,
    same_source: bool,
    has_source: bool,
}

pub fn loaded(id: u64, level: usize, row: isize, arrival: Arrival) -> Step {
    let Some(row) = index(row) else {
        return Step::NONE;
    };
    on(id, |stack| {
        let answer = stack.loaded(
            level,
            row,
            Loaded {
                request: arrival.request,
                nonempty: arrival.nonempty,
                same_source: arrival.same_source,
                has_source: arrival.has_source,
                under: index(arrival.under),
            },
        );
        Step {
            opens: answer.is_some(),
            action: match answer.flatten() {
                None => 0,
                Some(Focus::Pointer) => 1,
                Some(Focus::Keyboard) => 2,
            },
            ..Step::changed(stack, Change::default())
        }
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{atomic::{AtomicBool, Ordering}, mpsc};

    #[test]
    fn a_pointer_over_a_menu_never_waits_for_a_thread_that_keeps_and_frees() {
        let page = crate::page::motion_tests::test_page(
            r#"ZStack { Rect().frame(width: 80, height: 80).id("menu.0") }"#,
        );
        let opening = Opening { level: 0, parent: -1, submenus: false, from: None, keyboard: false };
        let row = RowText { id: 1, source: 0, title: 0, searchable: 0, equivalent: 0, flags: 4 };
        let stack = rows(0, opening, &[row], "").stack.id;
        let submenu = ControlRect { x: 0., y: 0., width: 0., height: 0. };
        let at = |x| PointerEvent {
            page, x, y: 660., screen_x: x, screen_y: 660., submenu, handles: false, rested: true,
        };
        let (done, waited) = mpsc::channel();
        let ends = AtomicBool::new(false);
        std::thread::scope(|scope| {
            for _ in 0..2 {
                scope.spawn(|| while !ends.load(Ordering::Relaxed) {
                    assert!(crate::free(crate::bytes(|| Some(vec![1])).id));
                });
            }
            scope.spawn(move || {
                // A thread that hangs here holds the registry, and every other test would wait for it.
                if waited.recv_timeout(std::time::Duration::from_secs(60)) == Err(mpsc::RecvTimeoutError::Timeout) {
                    eprintln!("the pointer of a menu waits for a thread that keeps an object");
                    std::process::exit(101);
                }
            });
            let mut hovered = 0;
            for turn in 0..20_000 {
                let step = pointer(stack, 0, at(if turn % 2 == 0 { 210. } else { 10. }));
                hovered += usize::from(step.hovers && step.hovered == 0);
            }
            ends.store(true, Ordering::Relaxed);
            done.send(()).unwrap();
            assert_eq!(hovered, 10_000);
        });
        assert!(crate::free(stack) && crate::free(page));
    }
}
