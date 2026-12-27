use super::*;
use loom_asset_values::{Limits, Value, decode, json};
use loom_runtime::controls::keyboard::{COMMAND, CONTROL, SHIFT};
use std::cell::RefCell;

fn items<'a>(value: &Value<'a>) -> impl Iterator<Item = Value<'a>> {
    let Value::List(entries) = value else { panic!("{value:?}") };
    entries.clone().map(|(_, item)| item)
}

fn row<const N: usize>(value: Value) -> [Value; N] {
    items(&value).collect::<Vec<_>>().try_into().unwrap()
}

fn number(value: &Value) -> f64 {
    match value {
        Value::Double(value) => *value,
        Value::Int(value) => *value as f64,
        _ => panic!("{value:?}"),
    }
}

fn string<'a>(value: &Value<'a>) -> &'a str {
    let Value::String(text) = value else { panic!("{value:?}") };
    text
}

fn wire(value: &Value) -> Vec<u8> {
    match value {
        Value::Null => vec![0],
        Value::Int(value) => int(*value),
        Value::Double(value) => [vec![4], value.to_le_bytes().to_vec()].concat(),
        Value::Bool(value) => vec![1 + u8::from(*value)],
        Value::String(text) => [vec![5], (text.len() as u32).to_le_bytes().to_vec(), text.as_bytes().to_vec()].concat(),
        Value::List(_) => list(&items(value).map(|item| wire(&item)).collect::<Vec<_>>()),
        _ => panic!(),
    }
}

struct Measurement {
    kind: u32,
    key: Vec<u8>,
    answer: Vec<u8>,
}

thread_local! {
    static MEASUREMENTS: RefCell<Vec<Measurement>> = const { RefCell::new(Vec::new()) };
}

extern "C" fn measure(_: u64, kind: u32, request: u64, length: usize) {
    let mut query = vec![0; length];
    if !loom_bridge_read(request, query.as_mut_ptr(), length) { return }
    if kind == 3 && query.first() == Some(&13) {
        let answer = [b"LPI1".to_vec(), wire(&Value::String("Title"))].concat();
        loom_page_answer(request, answer.as_ptr(), answer.len());
        return;
    }
    MEASUREMENTS.with_borrow(|saved| {
        if let Some(reply) = saved.iter().find(|row| row.kind == kind && query.windows(row.key.len()).any(|part| part == row.key)) {
            loom_page_answer(request, reply.answer.as_ptr(), reply.answer.len());
        }
    });
}

fn open(source: &str, surface: Vec<u8>) -> u64 {
    let doc = crate::page::motion_tests::test_document(source);
    let config = packed(&[surface, list(&[]), list(&[]), vec![7, 0, 0, 0, 0], vec![0]]);
    let page = loom_page_open_hosted(doc.as_ptr(), doc.len(), 2, config.as_ptr(), config.len(), 1, Some(measure));
    assert_eq!(page.state, DONE);
    page.id
}

fn input(page: u64, surface: &[u8], flags: u32, event: &[Value]) -> Vec<u8> {
    let (x, y) = match event {
        [Value::String("set"), slot, text] => {
            let change = list(&[int(0), wire(slot), wire(text)]);
            let step = packed(&[surface.to_vec(), list(&[]), list(&[change]), list(&[])]);
            return frame(loom_page_step(page, step.as_ptr(), step.len()));
        }
        [_, x, y, ..] => (wire(x), wire(y)),
        _ => (int(0), int(0)),
    };
    let context = list(&[x, y, int(flags.into())]);
    let row = list(&event.iter().map(wire).collect::<Vec<_>>());
    let input = packed(&[surface.to_vec(), list(&[]), context, list(&[row])]);
    read(loom_page_input(page, input.as_ptr(), input.len()))
}

fn integer(bytes: &mut &[u8]) -> usize {
    u32::from_le_bytes(bytes.split_off(..4).unwrap().try_into().unwrap()) as usize
}

fn text<'a>(bytes: &mut &'a [u8]) -> &'a str {
    let count = integer(bytes);
    str::from_utf8(bytes.split_off(..count).unwrap()).unwrap()
}

fn selection(bytes: &[u8]) -> Option<&[u8]> {
    let mut rest = bytes.strip_prefix(b"LPU1").unwrap().get(1..).unwrap();
    let changes = integer(&mut rest);
    rest[5 * changes..].strip_prefix(b"LPT1")
}

fn matches_swift(response: &[u8], copy: &[u8], expected: Value) -> bool {
    let state = selection(if response.starts_with(b"LPF1") { copy } else { response });
    let copied = selection(copy);
    if matches!(expected, Value::Null) { return state.is_none() && copied.is_none() }
    let (Some(mut state), Some(mut copied)) = (state, copied) else { return false };
    let [element, start, end, selected, rectangles, clipboard] = row(expected);
    if !text(&mut state).is_empty() || text(&mut copied) != string(&clipboard) { return false }
    for field in [element, start, end] {
        if integer(&mut state) as f64 != number(&field) { return false }
    }
    text(&mut state) == string(&selected) && integer(&mut state) == items(&rectangles).count()
        && items(&rectangles).all(|rect| row::<4>(rect).iter().all(|side| {
            let actual = f64::from_le_bytes(state.split_off(..8).unwrap().try_into().unwrap());
            (number(side) - actual).abs() <= 0.5
        }))
}

const COPY: [Value; 2] = [Value::Int(4), Value::String("c")];

#[test]
fn recorded_page_selection() {
    let data = json(include_bytes!("selection.json"), Limits::JSON, false, true).unwrap();
    let mut steps = 0;
    let mut differences = Vec::new();
    for case in items(&decode(&data, Limits::JSON).unwrap().root()) {
        let [name, source, width, height, measurements, actions] = row(case);
        MEASUREMENTS.set(items(&measurements).map(|measurement| {
            let [kind, key, answer] = row(measurement);
            let key = match key {
                Value::Int(instance) => (instance as u32).to_le_bytes().to_vec(),
                Value::String(text) => text.as_bytes().to_vec(),
                _ => panic!(),
            };
            assert!(!key.is_empty());
            Measurement { kind: number(&kind) as u32, key, answer: [b"LPI1".to_vec(), wire(&answer)].concat() }
        }).collect());
        let surface = |time| list(&[wire(&width), wire(&height), time, int(1), int(1), int(0), vec![0], int(0)]);
        let page = open(string(&source), surface(int(0)));
        for (index, action) in items(&actions).enumerate() {
            let [time, modifiers, event, expected] = row(action);
            let flags = items(&modifiers).fold(0, |flags, name| flags | match string(&name) {
                "shift" => SHIFT,
                "ctrl" => CONTROL,
                _ => panic!(),
            });
            let surface = surface(wire(&time));
            let response = input(page, &surface, flags, &items(&event).collect::<Vec<_>>());
            let copy = input(page, &surface, CONTROL, &COPY);
            if !matches_swift(&response, &copy, expected) {
                differences.push((string(&name), index));
            }
            steps += 1;
        }
        assert!(loom_bridge_free(page));
    }
    assert_eq!(steps, 123);
    assert!(differences.is_empty(), "{} of {steps} steps differed: {differences:?}", differences.len());
}

fn letters(text: &str, columns: usize) {
    let mut rows = Vec::new();
    let bytes: Vec<_> = text.char_indices().map(|(i, _)| i as i64).chain([text.len() as i64]).collect();
    for (index, start) in (0..bytes.len() - 1).step_by(columns).enumerate() {
        let end = (start + columns).min(bytes.len() - 1);
        let glyphs = (start..end).map(|offset| {
            let x = 8 * (offset - start) as i64;
            list(&[int(bytes[offset]), int(bytes[offset + 1]), int(x), int(x + 8), vec![1]])
        }).collect::<Vec<_>>();
        let width = (end - start) as i64 * 8;
        let y = index as i64 * 16;
        let mut line = [bytes[start], bytes[end], 0, width, y + 8, y + 12, 2, width].map(int).to_vec();
        line.push(list(&glyphs));
        rows.push(list(&line));
    }
    let height = rows.len() as i64 * 16;
    MEASUREMENTS.set(vec![
        Measurement { kind: 0, key: text.as_bytes().to_vec(), answer: packed(&[int(columns as i64 * 8), int(height)]) },
        Measurement { kind: 10, key: vec![0; 4], answer: packed(&[int(height), int(16), list(&rows)]) },
    ]);
}

fn surface(width: i64) -> Vec<u8> {
    list(&[width, 80, 0, 1, 1, 8, 1, 0].map(int))
}

fn double_click(source: &str, label: &str) -> u64 {
    letters(label, label.len());
    let page = open(source, surface(240));
    let down = [0, 9, 40, 2].map(Value::Int);
    assert!(selection(&input(page, &surface(240), 0, &down)).is_some());
    input(page, &surface(240), 0, &[Value::Int(1), Value::Int(9), Value::Int(40), Value::Null, Value::Bool(false)]);
    page
}

fn copied(page: u64, width: i64, flags: u32) -> Option<String> {
    let reply = input(page, &surface(width), flags, &COPY);
    Some(text(&mut selection(&reply)?).to_owned())
}

#[test]
fn dragging_page_text_copies_the_selected_emoji() {
    letters("a🙂b", 3);
    let page = open(r#"Text("a🙂b").selectable()"#, surface(100));
    let down = [0, 9, 40, 1].map(Value::Int);
    let drag = [6, 17, 40, 2].map(Value::Int);
    let up = [Value::Int(1), Value::Int(17), Value::Int(40), Value::Null, Value::Bool(false)];
    for (event, expected) in [(&down[..], ""), (&drag[..], "🙂"), (&up[..], "🙂")] {
        let reply = input(page, &surface(100), 0, event);
        let mut state = selection(&reply).unwrap();
        assert_eq!(text(&mut state), "");
        assert_eq!([integer(&mut state), integer(&mut state), integer(&mut state)], [0, 1, 1 + expected.encode_utf16().count()]);
        assert_eq!(text(&mut state), expected);
        assert_eq!(integer(&mut state), usize::from(!expected.is_empty()));
    }
    assert_eq!(copied(page, 100, CONTROL).as_deref(), Some("🙂"));
    assert!(loom_bridge_free(page));
}

#[test]
fn copy_requires_a_shortcut() {
    let page = double_click(r#"Text("more about").selectable()"#, "more about");
    let hover = [Value::Int(2), Value::Int(10), Value::Int(40), Value::Null, Value::Bool(false)];
    for _ in 0..4 {
        assert!(selection(&input(page, &surface(240), 0, &hover)).is_some());
    }
    assert_eq!(copied(page, 240, COMMAND).as_deref(), Some("more"));
    assert_eq!(copied(page, 240, 0).as_deref(), Some(""));
    assert!(loom_bridge_free(page));
}

#[test]
fn linked_words_are_selected_together() {
    let page = double_click(r#"Text(spans: [["text": "more about wrapped links", "link": "a"]]).selectable()"#, "more about wrapped links");
    assert_eq!(copied(page, 240, CONTROL).as_deref(), Some("more about wrapped links"));
    assert!(loom_bridge_free(page));
}

#[test]
fn a_new_width_moves_the_highlight_and_shift_hit() {
    let page = double_click(r#"Text("more about links").selectable().fillWidth().frame(height: 80)"#, "more about links");
    letters("more about links", 8);
    let hover = [Value::Int(2), Value::Int(9), Value::Int(48), Value::Null, Value::Bool(false)];
    let updated = input(page, &surface(64), 0, &hover);
    let mut state = selection(&updated).unwrap();
    text(&mut state);
    assert_eq!([integer(&mut state), integer(&mut state), integer(&mut state)], [0, 0, 4]);
    assert_eq!(text(&mut state), "more");
    assert_eq!(integer(&mut state), 1);
    let top = f64::from_le_bytes(state[8..16].try_into().unwrap());
    assert!((top - 21.92).abs() <= 0.5, "highlight at {top}");
    input(page, &surface(64), SHIFT, &[0, 17, 48, 1].map(Value::Int));
    assert_eq!(copied(page, 64, CONTROL).as_deref(), Some("more about"));
    assert!(loom_bridge_free(page));
}

#[test]
fn accessibility_replacement_clears_copy() {
    let page = double_click("state message = \"old\"\nText(message).selectable().accessibilityAction(\"Change\") { message = \"new\" }", "old");
    letters("new", 3);
    let snapshot = read(loom_page_accessibility(page));
    let revision = u64::from_le_bytes(snapshot[12..20].try_into().unwrap());
    let index = packed(&[int(0)]);
    frame(loom_page_accessibility_action(page, revision, 0, 3, index.as_ptr(), index.len()));
    assert_eq!(copied(page, 240, CONTROL), None);
    assert!(loom_bridge_free(page));
}

#[test]
fn a_new_translation_clears_copy() {
    let page = double_click(r#"Text(tr("Title")).selectable().frame(width: 240, height: 80)"#, "Title");
    let mut table = b"LPI1\x07\x01\0\0\0\x05\0\0\0Title".to_vec();
    table.extend(wire(&Value::String("New")));
    let translation = loom_page_translations(table.as_ptr(), table.len());
    assert_eq!(translation.state, DONE);
    let size = list(&[int(0), int(0), wire(&Value::String("New")), int(0), int(240), int(24), int(16), vec![2]]);
    let refresh = packed(&[surface(240), list(&[size]), list(&[]), list(&[]), int(translation.id as i64)]);
    frame(loom_page_refresh_environment(page, refresh.as_ptr(), refresh.len()));
    assert!(loom_bridge_free(translation.id));
    assert_eq!(copied(page, 240, CONTROL), None);
    assert!(loom_bridge_free(page));
}
