use loom_code_editor::{LineOffsetIndex, NsRange};

fn index(text: &str) -> LineOffsetIndex {
    let mut index = LineOffsetIndex::default();
    index.rebuild(&text.encode_utf16().collect::<Vec<_>>());
    index
}

#[test]
fn lines_and_columns_count_utf16_units() {
    let lines = index("a🐈\r\nbc\n");
    assert_eq!(lines.starts(), [0, 5, 8]);
    assert!(lines.may_contain_non_ascii());
    // The Swift test also asks for the offset -3; an offset here cannot be negative, so it is 0.
    for (offset, line, column) in [(0, 1, 1), (0, 1, 1), (4, 1, 5), (5, 2, 1), (7, 2, 3), (8, 3, 1)] {
        assert_eq!(lines.line_and_column(offset), (line, column), "{offset}");
    }
    assert_eq!(lines.line(100), 3);
    assert_eq!([0, 1, 2, 3, 9].map(|line| lines.offset(line)), [0, 0, 5, 8, 8]);
    assert_eq!(index("").line_count(), 1);
    assert!(!index("abc").may_contain_non_ascii());
}

#[test]
fn an_edit_inside_a_line_matches_a_full_rebuild() {
    let source = "first\r\nsecond 🐈\n\nlast";
    let text: Vec<u16> = source.encode_utf16().collect();
    for start in 0..=text.len() {
        for length in 0..=3.min(text.len() - start) {
            let ends = [start, start + length];
            let splits = |at: usize| at > 0 && at < text.len() && (0xDC00..0xE000).contains(&text[at]) && (0xD800..0xDC00).contains(&text[at - 1]);
            if ends.iter().any(|&at| splits(at)) {
                continue;
            }
            for replacement in ["", "x", "é🌿"] {
                let units: Vec<u16> = replacement.encode_utf16().collect();
                let mut edited = text.clone();
                edited.splice(start..start + length, units.iter().copied());
                let mut lines = index(source);
                let applied = lines.apply_edit(NsRange::new(start, length), &units, edited.len());
                assert_eq!(applied, !text[start..start + length].contains(&10), "{start} {length}");
                if !applied {
                    continue;
                }
                let mut whole = LineOffsetIndex::default();
                whole.rebuild(&edited);
                assert_eq!(lines.starts(), whole.starts(), "{start} {length} {replacement}");
                assert_eq!(lines.total_length(), edited.len());
            }
        }
    }
}

#[test]
fn an_edit_that_changes_lines_or_the_length_is_refused() {
    let mut lines = index("ab\ncd");
    assert!(!lines.apply_edit(NsRange::new(1, 0), &[10], 6));
    assert!(!lines.apply_edit(NsRange::new(1, 2), &[], 3));
    assert!(!lines.apply_edit(NsRange::new(1, 0), &[120], 9));
    assert_eq!(lines.starts(), [0, 3]);
    assert_eq!(lines.total_length(), 5);
}
