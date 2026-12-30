use super::*;
use crate::controls::menu::AsciiMenuText;

fn row(title: &str, flags: u8) -> Row {
    Row {
        title: title.into(),
        searchable: title.into(),
        flags,
        ..Default::default()
    }
}

fn open(levels: &[(Vec<Row>, Option<usize>)]) -> MenuStack {
    let mut stack = MenuStack::new(true);
    for (i, (rows, parent)) in levels.iter().enumerate() {
        stack.rows(i, rows.clone(), *parent, None, false, 0.);
    }
    stack
}

fn two() -> MenuStack {
    open(&[
        (
            vec![row("Move", ENABLED | SUBMENU), row("Copy", ENABLED)],
            None,
        ),
        (vec![row("Work", ENABLED)], Some(0)),
    ])
}

#[test]
fn a_hover_timer_is_set_for_a_hovering_row_and_cancelled_for_another() {
    let mut stack = open(&[(
        vec![row("Disabled", 0), row("Hover", ENABLED | HOVERS)],
        None,
    )]);
    assert_eq!(stack.arm(0, Some(1), true, 0.), Some(Arm::Schedule(1)));
    assert_eq!(stack.arm(0, Some(1), true, 0.), None);
    assert_eq!(stack.arm(0, Some(0), true, 0.), Some(Arm::Cancel));
}

#[test]
fn a_row_is_lit_once_and_revealed_only_when_there_is_one() {
    let mut stack = two();
    assert_eq!(stack.select(0, Some(1), true).selected, Some(Some(1)));
    assert_eq!(stack.select(0, Some(1), true), Change::default());
    let none = stack.select(0, None, true);
    assert_eq!((none.selected, none.reveal), (Some(None), false));
    assert!(stack.select(0, Some(1), true).reveal);
}

#[test]
fn an_open_submenu_stays_another_row_replaces_it_once() {
    let mut stack = two();
    stack.select(0, Some(0), true);
    let same = stack.child(0, 0, false, false, false);
    assert!(!same.wanted && !same.open && same.change.dismiss.is_none());
    let other = stack.child(0, 1, false, false, false);
    assert!(other.wanted && other.open);
    assert_eq!(other.change.dismiss, Some(1));
    assert!(other.change.parent_cleared);
    assert_eq!((stack.count(), stack.selected(0)), (1, None));
    assert!(!stack.child(0, 2, false, false, false).wanted);
    assert!(!stack.child(1, 0, false, false, false).wanted);
}

#[test]
fn a_submenu_is_asked_for_once_per_row() {
    let mut stack = open(&[(
        vec![
            row("Move", ENABLED | SUBMENU),
            row("Mute", ENABLED | SUBMENU),
        ],
        None,
    )]);
    let first = stack.child(0, 0, true, true, false);
    assert!(first.wanted && !first.open);
    assert!(first.load.is_some());
    assert_eq!(stack.child(0, 0, true, true, false).load, None);
    let other = stack.child(0, 1, true, true, false).load;
    assert!(other.is_some() && other != first.load);
    assert_eq!(stack.child(0, 1, true, false, false).load, None);
    let inline = stack.child(0, 1, false, true, false);
    assert!(inline.open && inline.load.is_none());
}

#[test]
fn loaded_rows_open_the_submenu_only_for_the_last_request() {
    let mut stack = open(&[(vec![row("Move", ENABLED | SUBMENU)], None)]);
    stack.select(0, Some(0), true);
    let request = stack.child(0, 0, true, true, false).load.unwrap();
    let came = Loaded {
        request,
        nonempty: true,
        same_source: true,
        under: Some(0),
        ..Default::default()
    };
    let stale = Loaded {
        request: request - 1,
        ..came
    };
    assert_eq!(stack.loaded(0, 0, stale), None);
    assert_eq!(stack.loaded(0, 0, came), Some(Some(Focus::Pointer)));
    assert_eq!(stack.loaded(0, 0, came), None);
}

#[test]
fn rows_that_come_after_the_pointer_left_are_kept_and_open_nothing() {
    let mut stack = open(&[(vec![row("Move", ENABLED | SUBMENU)], None)]);
    let request = stack.child(0, 0, true, true, false).load.unwrap();
    let came = Loaded {
        request,
        nonempty: true,
        same_source: true,
        ..Default::default()
    };
    assert_eq!(stack.loaded(0, 0, came), Some(None));
}

#[test]
fn a_left_submenu_closes_unless_keys_were_pressed_or_the_pointer_came_back() {
    let mut stack = two();
    let revision = stack.keyboard_revision();
    assert_eq!(stack.cancel_due(1, revision + 1, false, Some(1)), Change::default());
    assert_eq!(stack.cancel_due(1, revision, false, Some(0)), Change::default());
    assert_eq!(stack.cancel_due(1, revision, true, None), Change::default());
    assert_eq!(stack.cancel_due(0, revision, false, Some(1)), Change::default());
    assert_eq!(stack.cancel_due(1, revision, false, Some(1)).dismiss, Some(1));
    assert_eq!(stack.count(), 1);
}

fn press(stack: &mut MenuStack, name: &str, characters: &str, now: f64) -> KeyChange {
    let key = MenuKey {
        name,
        characters,
        ..Default::default()
    };
    stack.key(&AsciiMenuText, key, false, now)
}

#[test]
fn escape_closes_one_level_at_a_time() {
    let mut stack = two();
    stack.select(0, Some(0), true);
    let back = press(&mut stack, "escape", "", 1.);
    assert_eq!(back.action, KeyAction::Back);
    assert!(back.quiet);
    assert_eq!(back.change.dismiss, Some(1));
    assert_eq!((stack.count(), stack.selected(0)), (1, Some(0)));
    assert_eq!(press(&mut stack, "escape", "", 2.).action, KeyAction::Close);
}

#[test]
fn letters_add_up_until_the_search_rests() {
    let mut stack = open(&[(
        vec![
            row("Copy", ENABLED),
            row("Clear", ENABLED),
            row("Leave", ENABLED),
        ],
        None,
    )]);
    press(&mut stack, "", "c", 10.);
    press(&mut stack, "", "l", 10.2);
    assert_eq!(stack.selected(0), Some(1));
    press(&mut stack, "", "l", 10.6);
    assert_eq!(stack.selected(0), Some(2));
}

#[test]
fn a_submenu_asked_for_with_the_keyboard_starts_at_its_first_row() {
    let mut stack = open(&[
        (vec![row("Move", ENABLED | SUBMENU)], None),
        (
            vec![row("", SEPARATOR | ENABLED), row("Work", ENABLED)],
            Some(0),
        ),
    ]);
    assert_eq!(stack.child(0, 0, false, false, false).change, Change::default());
    assert_eq!(stack.child(0, 0, false, false, true).change.selected, Some(Some(1)));
}

#[test]
fn new_rows_move_the_selection_with_its_row_and_close_a_lost_submenu() {
    let branch = |title: &str, id| Row {
        id,
        ..row(title, ENABLED | SUBMENU)
    };
    let mut stack = open(&[
        (vec![branch("a", 1), branch("b", 2)], None),
        (vec![row("Leaf", ENABLED)], Some(1)),
    ]);
    stack.select(0, Some(1), true);
    let moved = stack.rows(
        0,
        vec![branch("c", 3), branch("a", 1), branch("b", 2)],
        None,
        None,
        false,
        0.,
    );
    assert_eq!(moved.child_parent, Some(2));
    assert_eq!(moved.change.selected, Some(Some(2)));
    assert_eq!(moved.change.dismiss, None);
    let gone = stack.rows(0, vec![branch("a", 1)], None, None, false, 0.);
    assert_eq!(gone.change.dismiss, Some(1));
    assert_eq!((stack.count(), stack.selected(0)), (1, None));
}

#[test]
fn a_pointer_on_its_way_keeps_the_parent_row_lit() {
    let mut stack = open(&[(vec![row("Move", ENABLED | SUBMENU), row("Copy", ENABLED)], None)]);
    stack.rows(1, vec![row("Work", ENABLED)], Some(0), Some(Point { x: 0., y: 10. }), false, 0.);
    let event = Pointer {
        rows: Rows {
            hovered: Some(1),
            highlighted: Some(1),
        },
        at: Point { x: 40., y: 14. },
        submenu: Frame {
            x: 80.,
            y: 0.,
            width: 80.,
            height: 100.,
        },
        ..Default::default()
    };
    stack.select(0, Some(1), true);
    let held = stack.pointer(0, event, 0.);
    assert!(held.rest && held.stop_submenu && !held.cancel_child);
    assert_eq!(stack.selected(0), Some(0));
    assert_eq!(stack.hovered(0), Some(0));
    let rested = stack.pointer(
        0,
        Pointer {
            rested: true,
            ..event
        }, 0.);
    assert!(rested.cancel_child && rested.stop_submenu);
    assert_eq!(stack.hovered(0), Some(1));
}

fn under(row: Option<usize>, inside: bool) -> impl Fn(usize, &[u8]) -> Spot {
    move |_, _| Spot { row, inside }
}

fn over(row: usize, x: f64, y: f64) -> Pointer {
    Pointer {
        rows: Rows {
            hovered: Some(row),
            highlighted: Some(row),
        },
        at: Point { x, y },
        submenu: Frame {
            x: 80.,
            y: 0.,
            width: 80.,
            height: 100.,
        },
        handles_hover: true,
        ..Default::default()
    }
}

fn parent() -> MenuStack {
    open(&[(
        vec![
            row("Move", ENABLED | SUBMENU),
            row("Copy", ENABLED | HOVERS),
        ],
        None,
    )])
}

#[test]
fn a_submenu_row_opens_when_its_time_is_up_and_the_pointer_is_still_there() {
    let mut stack = parent();
    stack.pointer(0, over(0, 10., 10.), 1.);
    assert!((stack.wake(1.).unwrap() - submenu::OPEN_DELAY).abs() < 1e-9);
    assert_eq!(stack.due(1.1, under(Some(0), false)), Due::Nothing);
    assert_eq!(stack.due(1.157, under(Some(0), false)), Due::Open { level: 0, row: 0 });
    assert_eq!(stack.wake(1.2), None);
    stack.pointer(0, over(0, 11., 10.), 2.);
    assert_eq!(stack.due(3., under(Some(1), false)), Due::Nothing);
    assert_eq!(stack.wake(3.), None);
}

#[test]
fn a_hovering_row_is_told_after_half_a_second_and_leaving_forgets_it() {
    let mut stack = parent();
    stack.pointer(0, over(1, 10., 40.), 1.);
    assert_eq!(stack.due(1.499, under(Some(1), false)), Due::Nothing);
    assert_eq!(stack.due(1.5, under(Some(1), false)), Due::Hover { level: 0, row: 1 });
    stack.exited(0, true, 2.);
    stack.pointer(0, over(1, 10., 40.), 3.);
    stack.exited(0, true, 3.1);
    assert_eq!(stack.wake(3.1), None);
}

#[test]
fn a_left_submenu_is_closed_after_a_tenth_unless_a_key_came_first() {
    for keyed in [false, true] {
        let mut stack = two();
        stack.pointer(0, over(1, 10., 40.), 1.);
        assert!((stack.wake(1.).unwrap() - submenu::CLOSE_DELAY).abs() < 1e-9);
        if keyed {
            press(&mut stack, "shift", "", 1.05);
        }
        let due = stack.due(1.1, under(None, false));
        match due {
            Due::Cancel(change) => assert_eq!(change.dismiss, (!keyed).then_some(1)),
            other => panic!("{other:?}"),
        }
        assert_eq!(stack.count(), if keyed { 2 } else { 1 });
    }
}

#[test]
fn a_pointer_on_its_way_to_a_submenu_is_asked_again_after_it_rests() {
    let mut stack = two();
    stack.pointer(1, over(0, 90., 10.), 0.);
    stack.pointer(0, over(0, 20., 10.), 0.5);
    stack.pointer(0, over(1, 40., 14.), 1.);
    assert!((stack.wake(1.).unwrap() - submenu::WAY_REST).abs() < 1e-9);
    assert_eq!(stack.due(1.3, under(None, false)), Due::Rest { level: 0 });
}

#[test]
fn a_hover_menu_closes_a_tenth_after_the_pointer_left_and_not_if_it_came_back() {
    let mut stack = parent();
    stack.check_hover(false, 1.);
    stack.check_hover(false, 1.05);
    assert_eq!(stack.due(1.1, under(None, false)), Due::Close);
    stack.check_hover(false, 2.);
    stack.check_hover(true, 2.05);
    assert_eq!(stack.wake(2.05), None);
    stack.check_hover(false, 3.);
    stack.pointer(0, over(0, 1., 1.), 3.05);
    assert_eq!(stack.due(3.1, under(None, false)), Due::Nothing);
}

#[test]
fn a_shortcut_waits_a_fiftieth_and_is_dropped_when_the_rows_change() {
    let mut stack = parent();
    assert!(stack.shortcut(0, 1, 1.));
    assert!(!stack.shortcut(0, 0, 1.01));
    assert_eq!(stack.due(1.02, under(None, false)), Due::Shortcut { level: 0, row: 1 });
    assert!(stack.shortcut(0, 1, 2.));
    stack.rows(0, vec![row("Other", ENABLED)], None, None, false, 2.01);
    assert_eq!(stack.due(2.02, under(None, false)), Due::Nothing);
}

#[test]
fn two_deadlines_at_once_are_taken_one_by_one() {
    let mut stack = parent();
    stack.pointer(0, over(1, 10., 40.), 1.);
    stack.check_hover(false, 1.4);
    assert_eq!(stack.due(1.5, under(None, false)), Due::Hover { level: 0, row: 1 });
    assert_eq!(stack.wake(1.5), Some(0.));
    assert_eq!(stack.due(1.5, under(None, false)), Due::Close);
    assert_eq!(stack.wake(1.5), None);
}

#[test]
fn a_keyboard_submenu_lights_its_first_row() {
    let mut stack = parent();
    let opened = stack.rows(1, vec![row("Work", ENABLED)], Some(0), None, true, 0.);
    assert_eq!(opened.change.selected, Some(Some(0)));
    let again = stack.child(0, 0, false, false, true);
    assert!(!again.wanted && again.change.selected.is_none());
}

#[test]
fn the_delays_of_a_menu() {
    assert_eq!(submenu::OPEN_DELAY, 0.157);
    assert_eq!(submenu::CLOSE_DELAY, 0.1);
    assert_eq!(submenu::HOVER_DELAY, 0.5);
    assert_eq!(submenu::WAY_REST, 0.3);
    assert_eq!(submenu::SHORTCUT_DELAY, 0.02);
}

#[test]
fn new_rows_drop_the_hover_that_waited() {
    let mut stack = parent();
    stack.pointer(0, over(1, 10., 40.), 1.);
    stack.rows(0, vec![row("Other", ENABLED | HOVERS)], None, None, false, 1.1);
    assert_eq!(stack.due(9., under(None, false)), Due::Nothing);
    assert_eq!(stack.arm(0, Some(0), true, 9.), Some(Arm::Schedule(0)));
}
