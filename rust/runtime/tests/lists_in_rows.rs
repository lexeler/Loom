#![forbid(unsafe_code)]
use loom_runtime::binary::DecodeProfile;
use loom_runtime::document::decode;
use loom_runtime::identity::InstanceId;
use loom_runtime::model::{SlotId, Trust, Value};
use loom_runtime::session::{Event, Input, ListOp, Session};
use loom_runtime::values::Error;

const PAGE: &str = "4c4f4f4d0a000a000873656374696f6e73026964056974656d73046e616d65036f6e6506636c6f736564057468726565036b6579046d616e790103020304000101060308000302060403160318031a031c0505080003040603032a032c032e0506080003060605033e03400342034403460507000b0101000202000302020200030402020003030702020302120d07020203080203060d0702040302120d07020403080205060d0202040a01040200030400050906050102020202020a0104020003040005060606000e03000100010200030001000106001004022701032801050101100202270103280104010213000001030f000126010701040300010001090010020227010328010801060d0000010713000001080f000126010a01090000000300050a100002270100280101010b0d0000010c0d0000070000";
const BESIDE: &str = "4c4f4f4d06000b000873656374696f6e73026964056974656d73046e616d65026f6e036f6e650374776f057468726565046d61726b012e010402030405000201060308000302060403160318031a031c050601080003040603032a032c032e050702080003060605033e034003420344034605080109050a0007010100020200030202020003040202000305020200030301020203020201010a02000b03000100010200030001000005050013000001010f000126010301020300010001060010020227010428010501040d0000010500000001060000000300030710000227010028010101080d000001090a0000070000";

fn bytes(page: &str) -> Vec<u8> {
    let digits = (0..page.len()).step_by(2);
    digits.map(|i| u8::from_str_radix(&page[i..i + 2], 16).unwrap()).collect()
}

fn lists(page: &Session<'_>) -> Vec<InstanceId> {
    page.instances().iter().map(|i| i.identity).filter(|&id| page.lazy_rows(id).is_some()).collect()
}

fn open(bytes: &[u8]) -> Session<'_> {
    let mut page = Session::open(decode(bytes, DecodeProfile::Bundled).unwrap(), Trust::App).unwrap();
    let outer = lists(&page)[0];
    page.step(&[Event::Rows(outer, 0..3)]).unwrap();
    for &inner in &lists(&page)[1..] {
        page.step(&[Event::Rows(inner, 0..2)]).unwrap();
    }
    page
}

fn elements(page: &Session<'_>) -> Vec<String> {
    let describe = |value| match value {
        Value::String(_) => page.values().text(value).unwrap().to_string(),
        Value::Record(_) | Value::List(_) => String::new(),
        value => format!("{value:?}"),
    };
    let elements = page.instances().iter().map(|i| {
        let values = i.properties.slice(page.properties()).unwrap().iter().map(|p| (p.key, describe(p.value)));
        let rows = page.lazy_rows(i.identity);
        format!("{:?} {:?} {:?} {rows:?} {:?}", i.identity, i.parent, i.row_index, values.collect::<Vec<_>>())
    });
    elements.collect()
}

fn compare(page: &Session<'_>, fresh: &Session<'_>) {
    let (page, fresh) = (elements(page), elements(fresh));
    for (at, (page, fresh)) in page.iter().zip(&fresh).enumerate() {
        assert_eq!(page, fresh, "element {at}");
    }
    assert_eq!(page.len(), fresh.len());
}

fn check(page: &str, edits: &[ListOp<'_>]) {
    let bytes = bytes(page);
    let (mut page, mut fresh) = (open(&bytes), open(&bytes));
    let outer = lists(&page)[0];
    let last = *lists(&page).last().unwrap();
    for ops in edits.chunks(1) {
        let edit = Event::ListOps { slot: SlotId(0), field: None, generation: None, ops };
        page.step(&[edit.clone()]).unwrap();
        fresh.step(&[edit, Event::Refresh]).unwrap();
        compare(&page, &fresh);
    }
    let count = page.lazy_rows(outer).unwrap().0;
    for events in [[Event::Rows(outer, 1..count)], [Event::Rows(last, 1..3)]] {
        page.step(&events).unwrap();
        fresh.step(&events).unwrap();
        fresh.step(&[Event::Refresh]).unwrap();
        compare(&page, &fresh);
        assert!(page.lazy_rows(last).is_some());
    }
}

#[test]
fn a_changed_row_keeps_the_rows_of_the_list_inside_it() {
    let name = [("name", Input::Text("changed"))];
    let items = [11, 12, 13, 15].map(Input::Int);
    let record = [("id", Input::Int(1)), ("name", Input::Text("new")), ("items", Input::List(&items))];
    let items = [31, 32, 33].map(Input::Int);
    let fewer = [("items", Input::List(&items))];
    check(PAGE, &[
        ListOp::Patch { key: Input::Int(3), fields: &name, at: None },
        ListOp::Update { key: Input::Int(1), record: Input::Record(&record), at: None },
        ListOp::Patch { key: Input::Int(3), fields: &fewer, at: None },
    ]);
}

#[test]
fn a_list_inside_a_row_follows_its_own_items_when_the_row_changes() {
    let items = [32, 33, 36, 34, 35].map(Input::Int);
    let items = [("items", Input::List(&items))];
    let new = [41, 42].map(Input::Int);
    let new = [("id", Input::Int(4)), ("name", Input::Text("four")), ("items", Input::List(&new))];
    check(PAGE, &[
        ListOp::Patch { key: Input::Int(3), fields: &items, at: None },
        ListOp::Insert { at: 0, record: Input::Record(&new) },
        ListOp::Remove { key: Input::Int(2), at: None },
    ]);
}

#[test]
fn a_new_item_of_a_list_inside_a_row_is_known_as_new() {
    let bytes = bytes(PAGE);
    let (mut page, mut fresh) = (open(&bytes), open(&bytes));
    let last = *lists(&page).last().unwrap();
    page.row_edit(last).unwrap();
    fresh.row_edit(last).unwrap();
    let items = [31, 36, 32, 33, 34, 35].map(Input::Int);
    let fields = [("items", Input::List(&items))];
    let ops = [ListOp::Patch { key: Input::Int(3), fields: &fields, at: None }];
    let edit = Event::ListOps { slot: SlotId(0), field: None, generation: None, ops: &ops };
    page.step(&[edit.clone()]).unwrap();
    fresh.step(&[edit, Event::Refresh]).unwrap();
    let (edit, fresh) = (page.row_edit(last).unwrap(), fresh.row_edit(last).unwrap());
    assert!(fresh.is_some());
    assert_eq!(edit, fresh);
}

#[test]
fn a_list_inside_a_row_keeps_its_rows_when_another_row_gets_a_list() {
    let bytes = bytes(PAGE);
    let (mut page, mut fresh) = (open(&bytes), open(&bytes));
    let last = *lists(&page).last().unwrap();
    let name = [("name", Input::Text("open"))];
    let items = [36, 31, 32, 33, 34, 35].map(Input::Int);
    let items = [("items", Input::List(&items))];
    let ops = [
        ListOp::Patch { key: Input::Int(2), fields: &name, at: None },
        ListOp::Patch { key: Input::Int(3), fields: &items, at: None },
    ];
    let edit = Event::ListOps { slot: SlotId(0), field: None, generation: None, ops: &ops };
    page.step(&[edit.clone()]).unwrap();
    fresh.step(&[edit, Event::Refresh]).unwrap();
    compare(&page, &fresh);
    assert_eq!(lists(&page).len(), 4);
    assert_eq!(page.lazy_rows(last).unwrap().1.len(), 2);
}

#[test]
fn a_list_inside_a_row_keeps_its_rows_after_an_edit_that_fails() {
    let bytes = bytes(PAGE);
    let (mut page, untouched) = (open(&bytes), open(&bytes));
    let fewer = [14, 13, 12].map(Input::Int);
    let fewer = [("items", Input::List(&fewer))];
    let items: Vec<_> = (0..400).map(Input::Int).collect();
    let many = [("name", Input::Text("many")), ("items", Input::List(&items))];
    let ops = [
        ListOp::Patch { key: Input::Int(1), fields: &fewer, at: None },
        ListOp::Patch { key: Input::Int(3), fields: &many, at: None },
    ];
    let edit = Event::ListOps { slot: SlotId(0), field: None, generation: None, ops: &ops };
    assert_eq!(page.step(&[edit]).unwrap_err(), Error::Limit("element count"));
    compare(&page, &untouched);
}

#[test]
fn a_list_inside_a_row_stays_when_something_beside_it_changes() {
    let on = [("on", Input::Bool(true))];
    let off = [("on", Input::Bool(false))];
    let name = [("name", Input::Text("changed"))];
    let patch = |key, fields| ListOp::Patch { key: Input::Int(key), fields, at: None };
    check(BESIDE, &[patch(3, &name), patch(3, &on), patch(1, &on), patch(3, &off), patch(3, &name)]);
}

#[test]
fn the_rows_of_a_list_inside_a_row_get_their_new_places() {
    let items = [36, 31, 32, 33, 34, 35].map(Input::Int);
    let front = [("items", Input::List(&items))];
    let back = [("items", Input::List(&items[1..]))];
    let patch = |fields| ListOp::Patch { key: Input::Int(3), fields, at: None };
    check(BESIDE, &[patch(&front), patch(&back)]);
}
