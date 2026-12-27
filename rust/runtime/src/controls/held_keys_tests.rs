use super::*;

fn names(keys: &HeldKeys) -> Vec<String> {
    keys.names().into_iter().collect()
}

#[test]
fn held_names_are_unique_and_releasing_a_passed_key_does_not_emit_a_key_up() {
    let mut keys = HeldKeys::default();
    keys.press(1, "a", true).unwrap();
    keys.press(2, "a", false).unwrap();
    keys.press(3, "left", true).unwrap();
    assert_eq!(names(&keys), ["a", "left"]);
    assert_eq!(keys.release(1).as_deref(), Some("a"));
    assert!(keys.names().contains("a"));
    assert_eq!(keys.release(2), None);
    assert!(!keys.names().contains("a"));
    assert_eq!(keys.release(1), None);
}

/// `testAGameHearsEachKeyOnceAndItsRelease`: a repeat is not a new press, and a
/// key that was let go twice is let go once.
#[test]
fn a_game_hears_each_key_once_and_its_release() {
    let mut keys = HeldKeys::default();
    let mut heard = vec![];
    for (code, name, repeat) in [(123, "left", false), (123, "left", true), (13, "w", false), (13, "w", true), (36, "return", false)] {
        if !repeat {
            keys.press(code, name, true).unwrap();
            keys.set_taken(code, true);
            heard.push(format!("{name} true"));
        } else {
            assert!(keys.taken(code));
        }
    }
    assert_eq!(heard, ["left true", "w true", "return true"]);
    let mut up = vec![];
    for code in [124, 13, 36, 123, 123] {
        up.extend(keys.release(code));
    }
    assert_eq!(up, ["w", "return", "left"]);
    keys.press(13, "w", true).unwrap();
    assert_eq!(names(&keys), ["w"]);
}

/// `testShortcutsStayOutOfAGame`: a shortcut never drives a game, a repeat does.
#[test]
fn shortcuts_stay_out_of_a_game() {
    for shortcut in [18, 4, 8, 16, 2] {
        assert!(!plays(shortcut), "{shortcut}");
        assert_eq!(play(shortcut, false, || panic!("a shortcut asked the game")), Play::Ignored);
        assert_eq!(play(shortcut, true, || panic!("a shortcut asked the game")), Play::Heard);
    }
    assert!(plays(0) && plays(1));
    assert!(plays(18 | REPEAT));
    assert_eq!(play(1, true, || true), Play::Taken);
    assert_eq!(play(0, true, || false), Play::Heard);
    assert_eq!(play(0, false, || false), Play::Ignored);
}

/// `testAFieldTakesTheKeysFromAGame`: the keys a game took are let go at once,
/// the others are just forgotten, and the same key is let go no more.
#[test]
fn a_field_takes_the_keys_from_a_game() {
    let mut keys = HeldKeys::default();
    keys.press(124, "right", true).unwrap();
    keys.set_taken(124, true);
    keys.press(2, "d", false).unwrap();
    keys.press(0, "a", false).unwrap();
    keys.set_taken(0, true);
    assert_eq!(keys.release_all(), ["a", "right"]);
    assert!(keys.names().is_empty());
    assert!(keys.release_all().is_empty());
    assert_eq!(keys.release(124), None);
}

#[test]
fn a_press_that_is_not_taken_does_not_end_with_a_release() {
    let mut keys = HeldKeys::default();
    keys.press(53, "escape", false).unwrap();
    assert!(!keys.taken(53));
    assert_eq!(keys.release(53), None);
}

#[test]
fn only_so_many_keys_are_held_and_a_long_name_is_refused() {
    let mut keys = HeldKeys::default();
    assert!(keys.press(1, &"x".repeat(129), true).is_none());
    for code in 0..256 {
        keys.press(code, "k", true).unwrap();
    }
    assert!(keys.press(256, "k", true).is_none());
    assert!(keys.press(7, "again", true).is_some());
}
