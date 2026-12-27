#![forbid(unsafe_code)]

use loom_tools::{check::Environment, runner};
use std::fs;

#[test]
fn runner_isolates_cases_and_preserves_failed_command_locations() {
    let dir = std::env::temp_dir().join(format!("loom-run-tests-{}", std::process::id()));
    fs::create_dir(&dir).unwrap();
    let path = dir.join("counter.loom");
    fs::write(
        &path,
        r#"state count = 1
on add(n) { count = count + n }
Text(count).id("title").onTap { count = count + 1 }
"#,
    )
    .unwrap();
    fs::write(
        path.with_extension("test.loom"),
        r#"test "handler" {
    handle("add", args: [2])
    expect(count == 3)
    expect(element("title").text == "3")
}
test "tap" { tap("title") expect(count == 2) }
test "setup" { scenario("large") expect(count == 10) }
test "comparison" { expect(count == 4) }
test "query" { expect(!element("absent").exists) }
"#,
    )
    .unwrap();
    fs::write(
        path.with_extension("mock.json"),
        r#"{"scenarios":{"large":{"state":{"count":10}}}}"#,
    )
    .unwrap();
    let env = Environment::default();
    let report = runner::run(&dir, &env, None, None).unwrap();
    assert_eq!(
        report.summary(),
        format!(
            "4 passed, 1 failed\n{}:8 comparison: expectation failed: count == 4: count is 1, expected 4",
            path.with_extension("test.loom").display()
        )
    );
    assert!(report.json().contains(r#""scenario":"large""#));
    assert_eq!(
        runner::run(&path, &env, Some("TAP"), None)
            .unwrap()
            .summary(),
        "1 passed, 0 failed"
    );
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn fixture_only_calls_keep_local_and_imported_functions_without_exposing_handlers() {
    let dir = std::env::temp_dir().join(format!("loom-test-functions-{}", std::process::id()));
    fs::create_dir_all(&dir).unwrap();
    fs::write(dir.join("math.loom"), "func product(a,b) = a*b").unwrap();
    fs::write(
        dir.join("test.loom"),
        r#"import "./math.loom"
state amount = 2
func tally(a,b) = amount + a + b
func name() = "user"
func clear() { amount = 0 }
on changeAmount(x) { amount = x }
Text(amount)"#,
    )
    .unwrap();
    fs::write(
        dir.join("test.test.loom"),
        r#"test "document" {
        expect(tally(1,2) == 5)
        handle("changeAmount",args:[8])
        expect(call("tally",[1,2]) == 11)
        expect(product(3,4) == 12)
        expect(name() == "user")
    }
    test "action" { expect(clear() == nil) }
    test "arity" { expect(tally(1) == 3) }
    "#,
    )
    .unwrap();
    let report = runner::run(&dir, &Environment::default(), None, None)
        .unwrap()
        .summary();
    fs::remove_dir_all(dir).unwrap();
    assert!(report.starts_with("1 passed, 2 failed"), "{report}");
    assert!(report.contains("tally takes 2 arguments, the test passes 1"));
    assert!(report.contains("clear is an action function"));
}

#[test]
fn geometry_and_visibility_follow_the_clamped_scroll_position() {
    let dir = std::env::temp_dir().join(format!("loom-test-scroll-{}", std::process::id()));
    fs::create_dir_all(&dir).unwrap();
    fs::write(
        dir.join("page.loom"),
        r#"meta width = 300
meta height = 200
Scroll {
    VStack(spacing: 0) {
        Rect().width(80).height(120).id("one")
        Rect().width(120).height(200).id("two")
        Rect().width(80).height(120).id("three")
    }
}.id("scroll")"#,
    )
    .unwrap();
    fs::write(
        dir.join("page.test.loom"),
        r#"test "scroll" {
    expect(element("one").frame.x == 20)
    expect(!element("three").visible)
    scroll(150)
    expect(element("three").frame.y == 170)
    expect(!element("one").visible)
    scroll(id: "scroll", to: 2000)
    expect(element("scroll").scrollOffset == 240)
    scroll(-1000)
    expect(element("scroll").scrollOffset == 0)
}"#,
    )
    .unwrap();
    let report = runner::run(&dir, &Environment::default(), None, None)
        .unwrap()
        .summary();
    fs::remove_dir_all(dir).unwrap();
    assert_eq!(report, "1 passed, 0 failed");
}

#[test]
fn keyboard_traverses_and_activates_buttons_before_page_handlers() {
    let dir = std::env::temp_dir().join(format!("loom-controls-{}", std::process::id()));
    fs::create_dir(&dir).unwrap();
    let path = dir.join("pick.loom");
    fs::write(
        &path,
        r#"state chosen = ""
state last = ""
on key(name, modifiers, repeated) { last = name }
VStack {
    Button("One") { chosen = "one" }.id("one")
    Button("Two") { chosen = "two" }.id("two")
}
"#,
    )
    .unwrap();
    fs::write(
        path.with_extension("test.loom"),
        r#"test "button" { focus("one") key("space") expect(chosen == "one") }
test "next" { focus("one") key("tab") key("return") expect(chosen == "two") }
test "previous" { focus("two") key("shift+tab") key("space") expect(chosen == "one") }
test "navigation" { key("left") expect(last == "left") key("pageDown") expect(last == "pageDown") }
test "escape" { focus("one") key("escape") key("space") expect(chosen == "") }
"#,
    )
    .unwrap();
    let report = runner::run(&dir, &Environment::default(), None, None).unwrap();
    fs::remove_dir_all(&dir).unwrap();
    assert_eq!(report.summary(), "5 passed, 0 failed");
}

#[test]
fn unmocked_media_clock_is_monotonic_and_a_scenario_can_replace_it() {
    let dir = std::env::temp_dir().join(format!("loom-media-{}", std::process::id()));
    fs::create_dir(&dir).unwrap();
    let path = dir.join("clock.loom");
    fs::write(
        &path,
        r#"import time
state instant = -1.0
state prior = -1.0
on read() { prior = instant instant = time.media() }
Text(instant)
"#,
    )
    .unwrap();
    fs::write(
        path.with_extension("test.loom"),
        r#"test "clock" { handle("read") handle("read") expect(prior >= 0 && instant >= prior) }
test "mock" { scenario("fixed") advance(1000) handle("read") expect(instant == 7) }
"#,
    )
    .unwrap();
    fs::write(
        path.with_extension("mock.json"),
        r#"{"scenarios":{"fixed":{"libraries":{"time.media":7}}}}"#,
    )
    .unwrap();
    let report = runner::run(&dir, &Environment::default(), None, None).unwrap();
    fs::remove_dir_all(&dir).unwrap();
    assert_eq!(report.summary(), "2 passed, 0 failed", "{}", report.json());
}

#[test]
fn typing_extends_the_shown_text_and_opacity_hides_descendants() {
    let dir = std::env::temp_dir().join(format!("loom-field-opacity-{}", std::process::id()));
    fs::create_dir(&dir).unwrap();
    let path = dir.join("page.loom");
    fs::write(
        &path,
        r#"state title = "Ada"
state alpha = 0
VStack {
    TextField("Name", text: $title).id("name")
    VStack { Text(title).id("preview") }.opacity(alpha)
}
"#,
    )
    .unwrap();
    fs::write(
        path.with_extension("test.loom"),
        r#"test "append and reveal" {
    type("name", "Again")
    expect(title == "AdaAgain")
    expect(!element("preview").visible)
    set(alpha: 1)
    expect(element("preview").visible)
}
"#,
    )
    .unwrap();
    let report = runner::run(&dir, &Environment::default(), None, None).unwrap();
    fs::remove_dir_all(dir).unwrap();
    assert_eq!(report.summary(), "1 passed, 0 failed", "{}", report.json());
}

#[test]
fn element_text_follows_spans_and_duplicate_ids_across_state_changes() {
    let dir = std::env::temp_dir().join(format!("loom-lookup-{}", std::process::id()));
    fs::create_dir(&dir).unwrap();
    let path = dir.join("lookup.loom");
    fs::write(
        &path,
        r#"state first = true
VStack {
    Text("empty").frame(width: 0, height: 0).id("same")
    Text("numeric").id(42)
    if first { Text(spans: [["text":"First"]]).id("same") }
    HStack { Text(spans: [["text":"Sec"], ["text":"ond"]]) }.id("same")
    Text("Outside")
}
"#,
    )
    .unwrap();
    fs::write(
        path.with_extension("test.loom"),
        r#"test "lookup" {
    expect(element("").exists)
    expect(element("42").text == "numeric")
    expect(element("same").text == "First")
    set(first: false)
    expect(element("same").text == "Second")
}
"#,
    )
    .unwrap();
    let report = runner::run(&dir, &Environment::default(), None, None).unwrap();
    fs::remove_dir_all(dir).unwrap();
    assert_eq!(report.summary(), "1 passed, 0 failed", "{}", report.json());
}

#[test]
fn a_repeated_timer_fires_on_the_millisecond_it_is_due() {
    let dir = std::env::temp_dir().join(format!("loom-repeated-timer-{}", std::process::id()));
    fs::create_dir_all(&dir).unwrap();
    let path = dir.join("ticks.loom");
    let page = "state ticks = 0\non start() { every(0.01) { ticks += 1 } }\nText(ticks)\n";
    fs::write(&path, page).unwrap();
    fs::write(
        path.with_extension("test.loom"),
        r#"test "at once" { handle("start") advance(60) expect(ticks == 6) }
test "in steps" { handle("start") advance(50) expect(ticks == 5) advance(9.5) expect(ticks == 5) advance(0.5) expect(ticks == 6) }
test "long" { handle("start") advance(40000) expect(ticks == 4000) }
"#,
    )
    .unwrap();
    let report = runner::run(&path, &Environment::default(), None, None).unwrap();
    assert_eq!(report.summary(), "3 passed, 0 failed");
    fs::remove_dir_all(dir).unwrap();
}
