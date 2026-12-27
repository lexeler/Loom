use super::*;
use crate::controls::characters::WordMap;

const FAMILY: &str = "👨‍👩‍👧";

fn replace(e: &mut TextEdit, range: Option<Range<usize>>, s: &str) -> bool {
    e.replace_range(&FixtureCharacters, range, s, EditKind::Other)
        .unwrap()
}
fn text(s: &str) -> TextEdit {
    TextEdit::new(s, 0, false)
}

#[test]
fn the_limit_counts_characters_and_not_units() {
    let mut edit = TextEdit::new("👨‍👩‍👧👨‍👩‍👧", 4, false);
    replace(&mut edit, None, "abc");
    assert_eq!(edit.text(), "👨‍👩‍👧👨‍👩‍👧ab");
    replace(&mut edit, None, "\u{301}");
    assert_eq!(edit.text(), "👨‍👩‍👧👨‍👩‍👧ab\u{301}");
    replace(&mut edit, Some(0..8), "xy");
    assert_eq!(edit.text(), "x👨‍👩‍👧ab\u{301}");
    assert_eq!(edit.caret(), 1);
    replace(&mut edit, Some(0..1), "");
    let end = edit.length();
    replace(&mut edit, Some(end..end), "c");
    assert_eq!(edit.text(), "👨‍👩‍👧ab\u{301}c");
}
#[test]
fn an_equivalent_spelling_is_another_text() {
    let mut edit = TextEdit::new("e\u{301}\u{323}", 0, false);
    replace(&mut edit, Some(0..3), "e\u{323}\u{301}");
    assert_eq!(edit.undo_depth(), 1);
    edit.reset("e\u{323}\u{301}");
    assert_eq!(edit.undo_depth(), 1);
    edit.reset("e\u{301}\u{323}");
    assert_eq!(edit.text(), "e\u{301}\u{323}");
    assert_eq!(edit.undo_depth(), 0);
}
#[test]
fn combining_mark_committed_after_its_base() {
    let mut edit = TextEdit::new("e", 0, false);
    replace(&mut edit, None, "\u{301}");
    assert_eq!(edit.text().chars().count(), 2);
    assert_eq!(count(&FixtureCharacters, edit.text()).unwrap(), 1);
    assert_eq!(edit.selection(), 2..2);
    replace(&mut edit, None, "x");
    assert_eq!(edit.text(), "e\u{301}x");
}
#[test]
fn a_pattern_of_latin_digits_takes_the_digits_of_every_script() {
    let mut edit = TextEdit::new("1", 0, false);
    edit.allow = "[0-9.,]".into();
    assert!(replace(&mut edit, None, "۲۳"));
    assert!(!replace(&mut edit, None, "٫"));
    assert!(replace(&mut edit, None, ",٤"));
    assert!(!replace(&mut edit, None, "۵x"));
    assert_eq!(edit.text(), "123,4");
    assert_eq!(edit.selection(), 5..5);
    edit.allow = "".into();
    assert!(replace(&mut edit, None, "۵"));
    assert_eq!(edit.text(), "123,4۵");
}
#[test]
fn a_drop_into_a_field_with_little_room_cuts_the_dropped_text() {
    let mut edit = TextEdit::new("abc def", 9, false);
    assert!(edit.drop_text(&FixtureCharacters, "two ", 4, None).unwrap());
    assert_eq!(edit.text(), "abc twdef");
    assert_eq!(edit.selected(), "tw");
    edit.undo();
    assert_eq!(edit.text(), "abc def");
}
#[test]
fn preedit_then_commit_is_one_undo_step() {
    let mut edit = TextEdit::new("ab", 0, false);
    edit.select(1, 1);
    edit.mark("に", Some(1..1));
    edit.mark("にほん", Some(3..3));
    assert_eq!(edit.text(), "aにほんb");
    assert_eq!(edit.marked(), Some(1..4));
    edit.mark("日本", Some(0..2));
    assert_eq!(edit.selection(), 1..3);
    replace(&mut edit, None, "日本");
    assert_eq!(edit.text(), "a日本b");
    assert!(edit.marked().is_none());
    assert_eq!(edit.selection(), 3..3);
    assert_eq!(edit.undo_depth(), 1);
    edit.undo();
    assert_eq!(edit.text(), "ab");
    assert_eq!(edit.selection(), 1..1);
}
#[test]
fn composition_over_selection() {
    let mut edit = TextEdit::new("hello world", 0, false);
    edit.select(5, 0);
    edit.mark("さ", None);
    assert_eq!(edit.text(), "さ world");
    edit.cancel();
    assert_eq!(edit.text(), " world");
    edit.undo();
    assert_eq!(edit.text(), "hello world");
    assert_eq!(edit.selection(), 0..5);
    assert_eq!(edit.caret(), 0);
}
#[test]
fn undo_during_composition_drops_it() {
    let mut edit = TextEdit::new("", 0, false);
    replace(&mut edit, None, "a");
    edit.mark("に", None);
    edit.undo();
    assert_eq!(edit.text(), "a");
    assert!(edit.marked().is_none());
    edit.undo();
    assert_eq!(edit.text(), "");
}
#[test]
fn blur_keeps_marked_text() {
    let mut edit = TextEdit::new("a", 0, false);
    edit.mark("にほ", Some(1..1));
    edit.unmark(&FixtureCharacters).unwrap();
    assert_eq!(edit.text(), "aにほ");
    assert!(edit.marked().is_none());
    assert_eq!(edit.selection(), 2..2);
    assert_eq!(edit.undo_depth(), 1);
    edit.unmark(&FixtureCharacters).unwrap();
    assert_eq!(edit.undo_depth(), 1);
}
#[test]
fn replacement_around_marked_text() {
    let mut edit = TextEdit::new("one two", 0, false);
    edit.select(4, 4);
    edit.mark("に", None);
    replace(&mut edit, Some(0..4), "");
    assert_eq!(edit.text(), "にtwo");
    assert_eq!(edit.marked(), Some(0..1));
    assert_eq!(edit.selection(), 1..1);
    replace(&mut edit, Some(1..4), "");
    assert_eq!(edit.marked(), Some(0..1));
    assert_eq!(edit.selection(), 1..1);
    replace(&mut edit, None, "二");
    assert_eq!(edit.text(), "二");
    assert_eq!(edit.undo_depth(), 1);
    edit.undo();
    assert_eq!(edit.text(), "one two");
}
#[test]
fn replacement_range() {
    let mut edit = TextEdit::new("teh cat", 0, false);
    replace(&mut edit, Some(0..3), "the");
    assert_eq!(edit.text(), "the cat");
    assert_eq!(edit.selection(), 3..3);
    edit.select(7, 7);
    replace(&mut edit, Some(0..4), "");
    assert_eq!(edit.text(), "cat");
    assert_eq!(edit.selection(), 3..3);
    edit.compose(&FixtureCharacters, 0..3).unwrap();
    edit.mark("cab", None);
    replace(&mut edit, None, "cab");
    assert_eq!(edit.text(), "cab");
    replace(&mut edit, Some(0..90), "");
    assert_eq!(edit.text(), "");
}
#[test]
fn limit_applies_to_committed_text() {
    let mut edit = TextEdit::new("ab", 3, false);
    edit.mark("にほん", None);
    assert_eq!(edit.text(), "abにほん");
    replace(&mut edit, None, "日本");
    assert_eq!(edit.text(), "ab日");
    replace(&mut edit, None, "x");
    assert_eq!(edit.text(), "ab日");
    assert_eq!(edit.undo_depth(), 1);
    replace(&mut edit, None, "\u{301}");
    assert_eq!(count(&FixtureCharacters, edit.text()).unwrap(), 3);
    assert_eq!(edit.length(), 4);
    edit.undo();
    edit.undo();
    edit.mark("にほん", None);
    edit.unmark(&FixtureCharacters).unwrap();
    assert_eq!(edit.text(), "abに");
    assert_eq!(edit.selection(), 3..3);
}
#[test]
fn line_breaks_and_controls() {
    let mut single = TextEdit::new("", 0, false);
    replace(&mut single, None, "a\r\nb\u{0}\u{8}c\n");
    assert_eq!(single.text(), "abc");
    let mut several = TextEdit::new("", 0, true);
    replace(&mut several, None, "a\r\nb\rc\n\u{7f}\t");
    assert_eq!(several.text(), "a\nb\nc\n\t");
}
#[test]
fn filtered_paste_preserves_selection_and_redo() {
    let mut edit = TextEdit::new("hello world", 0, false);
    replace(&mut edit, None, "!");
    edit.undo();
    edit.select(11, 6);
    replace(&mut edit, None, "\r\n");
    assert_eq!(edit.text(), "hello world");
    assert_eq!(edit.anchor(), 11);
    assert_eq!(edit.caret(), 6);
    assert_eq!(edit.undo_depth(), 0);
    edit.redo();
    assert_eq!(edit.text(), "hello world!");
}
#[test]
fn pasting_only_line_breaks_preserves_selection_and_redo() {
    let mut edit = TextEdit::new("hello world", 0, false);
    replace(&mut edit, None, "!");
    edit.undo();
    edit.select(6, 11);
    let before = edit.clone();
    for breaks in ["\n", "\r\n\r\n", "\u{85}", "\u{2028}"] {
        let paste = edit.paste_text(&FixtureCharacters, breaks).unwrap();
        replace(&mut edit, None, &paste);
        assert_eq!(edit, before);
    }
    edit.multiline = true;
    let paste = edit.paste_text(&FixtureCharacters, "\r\n").unwrap();
    replace(&mut edit, None, &paste);
    assert_eq!(edit.text(), "hello \n");
}
#[test]
fn filtered_mark_preserves_preedit_but_empty_mark_clears_it() {
    let mut edit = TextEdit::new("abc", 0, false);
    edit.compose(&FixtureCharacters, 1..2).unwrap();
    let before = edit.clone();
    edit.mark("\r\n", None);
    assert_eq!(edit, before);
    edit.mark("", None);
    assert_eq!(edit.text(), "ac");
    assert!(edit.marked().is_none());
    assert_eq!(edit.selection(), 1..1);
    assert_eq!(edit.undo_depth(), 1);
    edit.undo();
    assert_eq!(edit.text(), "abc");
}
#[test]
fn unicode_line_breaks_are_normalized_in_both_field_modes() {
    let mut single = TextEdit::new("", 0, false);
    replace(&mut single, None, "a\u{85}b\u{2028}c\u{2029}d");
    assert_eq!(single.text(), "abcd");
    assert_eq!(single.caret(), 4);
    assert_eq!(single.selection(), 4..4);
    assert!(single.marked().is_none());
    let mut several = TextEdit::new("", 0, true);
    replace(&mut several, None, "a\u{85}b\u{2028}c\u{2029}d");
    assert_eq!(several.text(), "a\nb\nc\nd");
    assert_eq!(several.caret(), 7);
    replace(&mut several, None, "\r\u{85}\n\u{2028}\u{2029}");
    assert_eq!(several.text(), "a\nb\nc\nd\n\n\n\n\n");
    let mut composing = TextEdit::new("", 0, false);
    composing.mark("p\u{2028}q\u{85}r", None);
    assert_eq!(composing.text(), "pqr");
    assert_eq!(composing.marked(), Some(0..3));
    replace(&mut composing, None, "p\u{85}q");
    assert_eq!(composing.text(), "pq");
    assert!(composing.marked().is_none());
    assert_eq!(composing.selection(), 2..2);
    let mut marked_multiline = TextEdit::new("", 0, true);
    marked_multiline.mark("x\u{2029}y", None);
    assert_eq!(marked_multiline.text(), "x\ny");
    assert_eq!(marked_multiline.marked(), Some(0..3));
}
#[test]
fn external_change_ends_composition() {
    let mut edit = TextEdit::new("a😀", 0, false);
    edit.mark("に", None);
    edit.reset("b");
    assert!(edit.marked().is_none());
    assert_eq!(edit.selection(), 1..1);
    edit.undo();
    assert_eq!(edit.text(), "b");
}
#[test]
fn deletion_around_the_selection_trims_marked_text() {
    let mut edit = TextEdit::new("ab", 0, false);
    edit.mark("にほん", None);
    edit.select(3, 3);
    edit.delete(&[1..3, 3..4]);
    assert_eq!(edit.text(), "aん");
    assert_eq!(edit.marked(), Some(1..2));
    assert_eq!(edit.selection(), 1..1);
    edit.delete(&[0..2]);
    assert!(edit.marked().is_none());
    assert_eq!(edit.undo_depth(), 1);
    edit.undo();
    assert_eq!(edit.text(), "ab");
}
#[test]
fn replacing_a_part_of_the_draft_keeps_the_limit_and_the_filter() {
    let mut limited = TextEdit::new("12", 3, false);
    limited.mark("abcd", None);
    assert!(replace(&mut limited, Some(2..3), "x"));
    assert!(limited.marked().is_none());
    assert_eq!(limited.text(), "12x");
    let mut digits = TextEdit::new("", 0, false);
    digits.allow = "[0-9]".into();
    digits.mark("ab", None);
    assert!(replace(&mut digits, Some(0..1), "1"));
    assert!(digits.marked().is_none());
    assert_eq!(digits.text(), "1");
    let mut ended = TextEdit::new("", 0, false);
    ended.allow = "[0-9]".into();
    ended.mark("ab", None);
    assert!(replace(&mut ended, Some(2..2), ""));
    assert!(ended.marked().is_none());
    assert_eq!(ended.text(), "");
    let mut whole = TextEdit::new("12", 4, false);
    whole.mark("abcd", None);
    assert!(replace(&mut whole, None, "xy"));
    assert_eq!(whole.text(), "12xy");
}

#[test]
fn offsets_convert_between_units() {
    let e = text("aé日👨‍👩‍👧e\u{301}");
    assert_eq!(e.length(), 13);
    let units = [0, 1, 2, 3, 11, 12, 13];
    let bytes = [0, 1, 3, 6, 24, 25, 27];
    assert_eq!(units.map(|i| e.byte(i)), bytes);
    assert_eq!(bytes.map(|i| e.utf16_for_byte(i)), units);
    assert_eq!(
        [0, 1, 2, 3, 7, 11, 12, 13]
            .map(|i| e.character_for_utf16(&FixtureCharacters, i, false).unwrap()),
        [0, 1, 2, 3, 3, 4, 4, 5]
    );
    assert_eq!(
        [0, 1, 2, 3, 4, 5, 6].map(|i| e.utf16_for_character(&FixtureCharacters, i).unwrap()),
        [0, 1, 2, 3, 11, 13, 13]
    );
    for i in 0..=e.length() {
        assert_eq!(e.utf16_for_byte(e.byte(i)), e.snapped(i));
    }
}

#[test]
fn offsets_never_split_scalars() {
    let e = text("a😀b");
    assert_eq!(
        [-1_i64, 0, 1, 2, 3, 4, 5].map(|i| e.snapped(i.max(0) as usize)),
        [0, 0, 1, 1, 3, 4, 4]
    );
    assert_eq!(e.utf16_for_byte(3), 1);
    for (range, expected) in [(2..3, "😀"), (2..2, ""), (3..900, "b")] {
        assert_eq!(&e.text()[e.bytes(range)], expected);
    }
}

fn words(s: &str) -> WordMap {
    let mut map = WordMap::default();
    map.update(&FixtureCharacters, s).unwrap();
    map
}

#[test]
fn movement_keeps_characters_whole() {
    let e = text("e\u{301}👨‍👩‍👧x");
    assert_eq!(e.length(), 11);
    assert_eq!(
        [11, 10, 5, 2, 1, 0].map(|i| e.before(&FixtureCharacters, i).unwrap()),
        [10, 2, 2, 0, 0, 0]
    );
    assert_eq!(
        [0, 1, 2, 5, 10, 11].map(|i| e.after(&FixtureCharacters, i).unwrap()),
        [2, 2, 10, 10, 11, 11]
    );
    let m = words("one two, три");
    assert_eq!(m.move_word(12, false), 9);
    assert_eq!(m.move_word(9, false), 4);
    assert_eq!(m.move_word(3, true), 7);
}

const LETTERS: [&str; 9] = [
    "a",
    FAMILY,
    "🇩🇪",
    "🇫🇷",
    "\r\n",
    "\u{1100}\u{1161}\u{11A8}",
    "e\u{301}",
    "ש",
    "😀",
];

#[test]
fn every_offset_in_a_letter_counts_the_letters_before_it() {
    let e = text(&LETTERS.concat());
    let mut start = 0;
    for (i, letter) in LETTERS.iter().enumerate() {
        let end = start + letter.encode_utf16().count();
        for at in start..end {
            assert_eq!(
                e.character_for_utf16(&FixtureCharacters, at, false)
                    .unwrap(),
                i
            );
            assert_eq!(
                e.grapheme_boundary(&FixtureCharacters, at, false).unwrap(),
                start
            );
        }
        start = end;
    }
    for i in [start, start + 5] {
        assert_eq!(
            e.character_for_utf16(&FixtureCharacters, i, false).unwrap(),
            LETTERS.len()
        );
        assert_eq!(
            e.grapheme_boundary(&FixtureCharacters, i, false).unwrap(),
            start
        );
    }
}

#[test]
fn steps_from_every_offset_end_between_letters() {
    let e = text(&LETTERS.concat());
    let (mut start, mut previous) = (0, 0);
    for letter in LETTERS {
        let end = start + letter.encode_utf16().count();
        for i in start..end {
            assert_eq!(e.after(&FixtureCharacters, i).unwrap(), end);
            assert_eq!(
                e.before(&FixtureCharacters, i).unwrap(),
                if e.snapped(i) == start {
                    previous
                } else {
                    start
                }
            );
        }
        (previous, start) = (start, end);
    }
    for i in [start, start + 5] {
        assert_eq!(e.after(&FixtureCharacters, i).unwrap(), start);
        assert_eq!(e.before(&FixtureCharacters, i).unwrap(), previous);
    }
}

#[test]
fn word_movement_inside_a_combining_character() {
    let mut e = text("one \u{301}");
    e.select(4, 4);
    replace(&mut e, None, "e");
    assert_eq!(e.caret(), 5);
    let m = words(e.text());
    assert_eq!(m.move_word(e.caret(), false), 4);
    assert_eq!(m.move_word(e.caret(), true), 6);
    e.select(4, 4);
    assert_eq!(m.move_word(e.caret(), false), 0);
    let mut e = text("one cafe\u{301}teria");
    e.select(8, 8);
    assert_eq!(e.caret(), 8);
    let m = words(e.text());
    assert_eq!(m.move_word(e.caret(), false), 4);
    assert_eq!(m.move_word(e.caret(), true), 14);
}

#[test]
fn word_at_offset_holds_the_character_after_it() {
    let m = words("one two, три");
    assert_eq!(
        [0, 2, 3, 4, 6, 7, 9, 11, 12, 99].map(|i| m.word_at(i)),
        [
            0..3,
            0..3,
            3..4,
            4..7,
            4..7,
            7..8,
            9..12,
            9..12,
            9..12,
            9..12
        ]
    );
    assert_eq!(words("a   b").word_at(2), 1..4);
    assert_eq!(words("a ... b").word_at(3), 2..5);
    assert_eq!(words("").word_at(0), 0..0);
}

#[test]
fn word_at_offset_stays_on_its_line_and_keeps_characters_whole() {
    let m = words("one\ntwo\n\n");
    assert_eq!(
        [3, 4, 7, 8, 9].map(|i| m.word_at(i)),
        [0..3, 4..7, 4..7, 8..8, 9..9]
    );
    assert_eq!(words("\none").word_at(0), 0..0);
    assert_eq!(words("go 👨‍👩‍👧 e\u{301}t").word_at(12), 12..15);
    assert_eq!(words("go 👨‍👩‍👧").word_at(3), 3..11);
}

#[test]
fn dropped_text_is_one_undo_step() {
    for (offset, copied, expected, selection) in [
        (8, false, "two one three", 4..8),
        (13, false, "two threeone ", 9..13),
        (4, false, "one two three", 0..4),
        (8, true, "one two one three", 8..12),
        (0, true, "one one two three", 0..4),
    ] {
        let mut e = text("one two three");
        e.select(0, 4);
        assert!(
            e.drop_text(
                &FixtureCharacters,
                "one ",
                offset,
                (!copied).then_some(0..4)
            )
            .unwrap()
        );
        assert_eq!(e.text(), expected);
        assert_eq!(e.selection(), selection);
        if expected == "one two three" {
            assert_eq!(e.undo_depth(), 0);
            continue;
        }
        assert_eq!(e.undo_depth(), 1);
        e.undo();
        assert_eq!(e.text(), "one two three");
        assert_eq!(e.selection(), 0..4);
    }
}

#[test]
fn dropped_text_never_splits_a_letter_and_is_never_lost() {
    let source = "ab👨‍👩‍👧שלום";
    let length = source.encode_utf16().count();
    for offset in 0..=length {
        let mut e = text(source);
        assert!(e.drop_text(&FixtureCharacters, "x", offset, None).unwrap());
        assert!(e.text().contains(FAMILY));
        assert_eq!(e.length(), length + 1);
        let mut full = TextEdit::new(source, 7, false);
        assert!(
            full.drop_text(&FixtureCharacters, "ab", offset, Some(0..2))
                .unwrap()
        );
        assert_eq!(full.length(), length);
        assert!(
            !full
                .drop_text(&FixtureCharacters, "x", offset, None)
                .unwrap()
        );
        assert_eq!(full.length(), length);
    }
    let mut digits = text("12");
    digits.allow = "[0-9]".into();
    let before = digits.clone();
    assert!(!digits.drop_text(&FixtureCharacters, "x", 1, None).unwrap());
    assert_eq!(digits, before);
    let mut line = text("ab");
    assert!(line.drop_text(&FixtureCharacters, "x\ny", 1, None).unwrap());
    assert_eq!(line.text(), "ax yb");
    line.mark("に", None);
    assert!(!line.drop_text(&FixtureCharacters, "x", 0, None).unwrap());
}

#[test]
fn cancel_restores_text_without_undo() {
    for mode in 0..4 {
        let mut e = text("ab");
        e.select(1, 1);
        e.mark("かんじ", None);
        match mode {
            0 => e.cancel(),
            1 => e.mark("", None),
            2 => {
                replace(&mut e, None, "");
            }
            _ => {
                let r = e.marked();
                replace(&mut e, r, "");
            }
        }
        assert_eq!(e.text(), "ab");
        assert_eq!(e.marked(), None);
        assert_eq!(e.selection(), 1..1);
        assert_eq!(e.undo_depth(), 0);
    }
}

#[test]
fn field_editor_shares_undo_and_keeps_combining_marks_apart() {
    let mut f = FieldEditor::new("xb", false, 0, 1);
    apply(&mut f, Some(1), Select { start: 1, end: 1 });
    for s in ["e", "\u{301}"] {
        apply(&mut f, Some(1), Commit { text: s, cursor: 1 });
    }
    assert_eq!(f.edit.text(), "xe\u{301}b");
    assert_eq!(f.edit.selection(), 3..3);
    for s in ["に", "にほん"] {
        apply(&mut f, Some(1), Compose { text: s, cursor: 1 });
    }
    apply(
        &mut f,
        Some(1),
        Commit {
            text: "日本",
            cursor: 1,
        },
    );
    assert_eq!(f.edit.text(), "xe\u{301}日本b");
    assert!(apply(&mut f, Some(1), Undo).committed);
    assert_eq!(f.edit.text(), "xe\u{301}b");
    assert_eq!(f.edit.selection(), 3..3);
}

#[test]
fn words_keep_their_underscores_apostrophes_and_points() {
    let m = words("user_name don't 3.14 well-known a.b");
    assert_eq!(
        [0, 4, 13, 17, 23, 25, 27, 33].map(|i| m.word_at(i)),
        [0..9, 0..9, 10..15, 16..20, 21..25, 25..26, 26..31, 32..35]
    );
    for (mut at, forward, stops) in [
        (0, true, [9, 15, 20, 25, 31, 35]),
        (35, false, [32, 26, 21, 16, 10, 0]),
    ] {
        for next in stops {
            at = m.move_word(at, forward);
            assert_eq!(at, next);
        }
        assert_eq!(m.move_word(at, forward), at);
    }
}

#[test]
fn a_mark_that_does_not_join_a_word_ends_it() {
    for (s, at, range) in [
        ("don’t", 1, 0..5),
        ("1,234", 0, 0..5),
        ("1;2", 0, 0..3),
        ("a,b", 0, 0..1),
        ("a.1", 0, 0..1),
        ("end. Next", 0, 0..3),
        ("'quoted'", 3, 1..7),
        ("x..y", 0, 0..1),
        ("a\"b", 0, 0..1),
        ("\"של\"", 1, 1..3),
        ("a' b", 0, 0..1),
        ("١٫ ", 0, 0..1),
    ] {
        assert_eq!(words(s).word_at(at), range, "{s}");
    }
    for word in [
        "צה\"ל",
        "צה״ל",
        "ג'ירפה",
        "רח'",
        "רח׳",
        "١٢٫٣",
        "١٬٢٣٤",
        "co\u{ad}operate",
        "col·legi",
    ] {
        let m = words(&format!("{word} x"));
        let n = word.encode_utf16().count();
        for i in 0..n {
            assert_eq!(m.word_at(i), 0..n, "{word}");
        }
        assert_eq!(m.move_word(0, true), n);
        assert_eq!(m.move_word(n, false), 0);
    }
}

#[test]
fn one_backspace_erases_a_sign_of_a_syllable_and_a_whole_emoji() {
    for (s, kept) in [
        ("नमस्ते", 5),
        ("क्‍ष", 3),
        ("क्‍", 1),
        ("ক্ষি", 3),
        ("நி", 1),
        ("ที่", 2),
        ("မြန်", 3),
        ("ខ្មែ", 3),
        ("مَّ", 2),
        ("لا", 1),
        ("می‌", 2),
        ("שָׁ", 2),
        ("א\u{301}", 0),
        ("\u{1112}\u{1161}\u{11AB}", 0),
        ("a\u{302}\u{301}", 0),
        ("1\u{fe0f}\u{20e3}", 0),
        ("❤️", 0),
        ("👍🏽", 0),
        ("🇷🇺", 0),
        (FAMILY, 0),
        ("a\r\n", 1),
        ("", 0),
    ] {
        let mut e = TextEdit::new(s, 0, true);
        let start = e.erased_before(&FixtureCharacters, e.caret()).unwrap();
        e.replace_range(
            &FixtureCharacters,
            Some(start..e.caret()),
            "",
            EditKind::Deleting,
        )
        .unwrap();
        assert_eq!(e.length(), kept, "{s}");
    }
}

#[test]
fn a_run_of_typing_or_deleting_is_one_undo_step() {
    fn steps(change: impl FnOnce(&mut TextEdit)) -> Vec<String> {
        let mut e = text("one two");
        change(&mut e);
        let mut result = Vec::new();
        while e.revertible() {
            e.undo();
            result.push(e.text().to_owned());
        }
        result
    }
    fn type_text(e: &mut TextEdit, s: &str) {
        for ch in s.chars() {
            e.replace(&FixtureCharacters, &ch.to_string(), EditKind::Typing)
                .unwrap();
        }
    }
    fn erase(e: &mut TextEdit, n: usize) {
        for _ in 0..n {
            let from = e.before(&FixtureCharacters, e.caret()).unwrap();
            e.replace_range(
                &FixtureCharacters,
                Some(from..e.caret()),
                "",
                EditKind::Deleting,
            )
            .unwrap();
        }
    }
    assert_eq!(steps(|e| type_text(e, " three")), ["one two"]);
    assert_eq!(
        steps(|e| {
            replace(e, None, "a");
            replace(e, None, "b");
        }),
        ["one twoa", "one two"]
    );
    for mode in 0..5 {
        assert_eq!(
            steps(|e| {
                type_text(e, "ab");
                match mode {
                    0 | 1 => {
                        e.select(e.caret(), e.caret());
                        type_text(e, "c");
                    }
                    2 => {
                        e.replace_range(&FixtureCharacters, Some(0..0), "c", EditKind::Typing)
                            .unwrap();
                    }
                    3 => {
                        e.replace_range(
                            &FixtureCharacters,
                            Some(e.caret() - 1..e.caret()),
                            "c",
                            EditKind::Typing,
                        )
                        .unwrap();
                        type_text(e, "d");
                    }
                    _ => {
                        e.undo();
                        e.redo();
                        type_text(e, "c");
                    }
                }
            }),
            ["one twoab", "one two"]
        );
    }
    assert_eq!(
        steps(|e| {
            type_text(e, "ab");
            replace(e, None, "c");
            type_text(e, "d");
        }),
        ["one twoabc", "one twoab", "one two"]
    );
    assert_eq!(
        steps(|e| {
            type_text(e, "ab");
            erase(e, 3);
            type_text(e, "c");
        }),
        ["one tw", "one twoab", "one two"]
    );
    assert_eq!(
        steps(|e| {
            e.select(3, 3);
            erase(e, 2);
            e.replace_range(&FixtureCharacters, Some(1..3), "", EditKind::Deleting)
                .unwrap();
        }),
        ["one two"]
    );
    assert_eq!(
        steps(|e| {
            type_text(e, "ab");
            e.mark("c", None);
            replace(e, None, "d");
            type_text(e, "e");
        }),
        ["one twoabd", "one twoab", "one two"]
    );
    assert_eq!(
        steps(|e| {
            type_text(e, "ab");
            e.reset("one twoab!");
            e.replace_range(&FixtureCharacters, Some(9..9), "c", EditKind::Typing)
                .unwrap();
        }),
        ["one twoab!"]
    );
    for overwrite in [false, true] {
        let mut f = FieldEditor::new("one", false, 0, 0);
        type_text(&mut f.edit, "a");
        apply(&mut f, None, BeginBatch);
        if overwrite {
            replace(&mut f.edit, Some(3..4), "b");
        } else {
            type_text(&mut f.edit, "b");
        }
        apply(&mut f, None, EndBatch);
        type_text(&mut f.edit, "c");
        assert_eq!(
            steps(|e| *e = f.edit),
            [if overwrite { "oneb" } else { "oneab" }, "onea", "one"]
        );
    }
}

#[test]
fn every_random_edit_keeps_ranges_valid() {
    let mut seed = 91_u64;
    let mut random = |limit: usize| {
        seed = seed
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        (seed >> 32) as usize % limit
    };
    let pieces = [
        "",
        "a",
        "é",
        "e\u{301}",
        "\u{301}",
        "に",
        "日本語",
        "😀",
        FAMILY,
        "🇯🇵",
        "\n",
        "\u{200d}",
    ];
    let mut e = TextEdit::new("", 40, true);
    for _ in 0..4000 {
        let a = random(e.length() + 5).saturating_sub(2);
        let b = random(e.length() + 5).saturating_sub(2);
        let range = (random(2) == 0).then_some(a.min(b)..a.max(b));
        let piece = pieces[random(pieces.len())];
        match random(8) {
            0 | 1 => {
                replace(&mut e, range, piece);
            }
            2 | 3 => e.mark_range(range, piece, (random(2) == 0).then_some(0..1)),
            4 => e.select(if random(2) == 0 { e.anchor() } else { a }, a),
            5 => e.unmark(&FixtureCharacters).unwrap(),
            6 => e.cancel(),
            _ => e.undo(),
        }
        let mark = e.marked().unwrap_or_default();
        for i in [e.anchor(), e.caret(), mark.start, mark.end] {
            assert_eq!(e.snapped(i), i);
        }
    }
}

#[test]
fn overlapping_deletion_preserves_suffix_and_undo_direction() {
    let mut e = text("abcdef");
    e.select(5, 1);
    e.delete(&[3..5, 1..4]);
    assert_eq!(e.text(), "af");
    assert_eq!(e.selection(), 1..1);
    assert_eq!(e.undo_depth(), 1);
    e.undo();
    assert_eq!(e.text(), "abcdef");
    assert_eq!((e.anchor(), e.caret()), (5, 1));
}

#[test]
fn duplicate_and_nested_deletions_shift_composition_once() {
    let mut e = text("abcdefghi");
    e.compose(&FixtureCharacters, 5..7).unwrap();
    e.delete(&[1..4, 2..3, 1..4, 8..9]);
    assert_eq!(e.text(), "aefgh");
    assert_eq!(e.marked(), Some(2..4));
    assert_eq!(e.caret(), 5);
    e.unmark(&FixtureCharacters).unwrap();
    assert_eq!(e.undo_depth(), 1);
    e.undo();
    assert_eq!(e.text(), "abcdefghi");
}

#[test]
fn words_are_the_same_from_every_offset() {
    let parts = [
        "go",
        " ",
        "\n",
        "й",
        "и\u{306}",
        "'",
        ".",
        ",",
        "7",
        "_",
        "👍🏽",
        FAMILY,
        "🇷🇺",
        "\u{301}",
        "א",
        "\"",
        "क्",
        "ष",
        "\r\n",
        "\t",
    ];
    for step in [3, 7, 9, 11, 13, 17] {
        let s: String = (0..40)
            .map(|i| parts[(i * step + i / 7) % parts.len()])
            .collect();
        let e = TextEdit::new(&s, 0, true);
        let m = words(&s);
        let chars: Vec<_> = Clusters::new(&FixtureCharacters, &s).unwrap().collect();
        let is_word = |i: usize| {
            let (c, g) = chars[i];
            if g.letter || g.number || c == "_" {
                return true;
            }
            if i == 0 {
                return false;
            }
            let (prior, left) = chars[i - 1];
            if prior == "א" && c == "'" {
                return true;
            }
            let Some(&(next, right)) = chars.get(i + 1) else {
                return false;
            };
            match c {
                "\"" => prior == "א" && next == "א",
                "," => left.number && right.number,
                "'" | "." => left.letter && right.letter || left.number && right.number,
                _ => false,
            }
        };
        let kind = |i: usize| {
            if chars[i].1.newline {
                0
            } else if is_word(i) {
                1
            } else if chars[i].1.whitespace {
                2
            } else {
                3
            }
        };
        let run = |i: usize| {
            if is_word(i) {
                1
            } else if chars[i].0.chars().any(|c| c >= '\u{1f1e6}') {
                2
            } else {
                0
            }
        };
        let offset = |index: usize| e.utf16_for_character(&FixtureCharacters, index).unwrap();
        for i in 0..=e.length() {
            let at = e.snapped(i);
            let first = e.character_for_utf16(&FixtureCharacters, i, false).unwrap();
            let mut right = first;
            let mut left = first + usize::from(offset(first) < at);
            while right < chars.len() && run(right) == 0 {
                right += 1;
            }
            let word = right;
            while right < chars.len() && run(right) == run(word) {
                right += 1;
            }
            while left > 0 && run(left - 1) == 0 {
                left -= 1;
            }
            let word = left;
            while left > 0 && run(left - 1) == run(word - 1) {
                left -= 1;
            }
            assert_eq!(m.move_word(at, true), offset(right));
            assert_eq!(m.move_word(at, false), offset(left));
            let mut start = first;
            if start == chars.len() || kind(start) == 0 {
                if start == 0 || kind(start - 1) == 0 {
                    assert_eq!(m.word_at(at), at..at);
                    continue;
                }
                start -= 1;
            }
            let found = kind(start);
            let mut end = start + 1;
            while start > 0 && kind(start - 1) == found {
                start -= 1;
            }
            while end < chars.len() && kind(end) == found {
                end += 1;
            }
            assert_eq!(m.word_at(at), offset(start)..offset(end));
        }
    }
}
