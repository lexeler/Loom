#![forbid(unsafe_code)]
use loom_tools::lsp::{names::Names, text::Text};

#[test]
fn names_lead_to_visible_declarations() {
    fn check(marked: &str, definition: Option<&str>, uses: &[&str]) {
        let caret = marked[..marked.find('‸').unwrap()].encode_utf16().count();
        let source = marked.replace('‸', "");
        let names = Names::new(&source);
        let text = Text::new(source);
        let label = |at: usize, name: &str| {
            let p = text.position(at);
            format!("{}:{} {name}", p.line, p.character)
        };
        let found = names.at(caret).and_then(|r| names.resolve(r));
        assert_eq!(
            found.map(|d| label(d.range.start, &d.name)).as_deref(),
            definition,
            "{marked}"
        );
        let results: Vec<_> = names
            .references
            .iter()
            .filter(|r| found.is_some() && names.resolve(r) == found)
            .map(|r| label(r.range.start, &r.name))
            .collect();
        assert_eq!(results, uses, "{marked}");
    }
    check(
        "state total = 1\nText(\"🙂 \\(tot‸al + 1)\")\nText(\"total\").id(total: 2)",
        Some("0:6 total"),
        &["0:6 total", "1:11 total"],
    );
    check(
        "component Row(title) { Text(title‸) }\nstate title = 1\nText(title)",
        Some("0:14 title"),
        &["0:14 title", "0:28 title"],
    );
    check(
        "component Row(title) { Text(title) }\nstate title = 1\nText(ti‸tle)",
        Some("1:6 title"),
        &["1:6 title", "2:5 title"],
    );
    check(
        "state item = 0\nfor item, i in [1] key item { Text(it‸em); Text(i) }\nText(item)",
        Some("1:4 item"),
        &["1:4 item", "1:23 item", "1:35 item"],
    );
    check(
        "state x = 1\nText(map([1], x => x‸ + 1))\nText(x)",
        Some("1:14 x"),
        &["1:14 x", "1:19 x"],
    );
    check(
        "on size(n) { after(1) { open = }\non color(n) { tone = n‸ }",
        Some("0:8 n"),
        &["0:8 n", "1:9 n", "1:21 n"],
    );
    check(
        "func f(a, b) = a + b‸\nstate a = f(1, 2)\nstate b = a",
        Some("0:10 b"),
        &["0:10 b", "0:19 b"],
    );
    check(
        "type Item { id: string, next: Ite‸m }\nstate items: [Item] = []",
        Some("0:5 Item"),
        &["0:5 Item", "0:30 Item", "1:14 Item"],
    );
    check(
        "state on = false\nToggle(isOn: $o‸n)",
        Some("0:6 on"),
        &["0:6 on", "1:14 on"],
    );
    check(
        "state a = 1\nstate b = 2\nText(a == 1 ? b‸ : a)",
        Some("1:6 b"),
        &["1:6 b", "2:14 b"],
    );
    check(
        "VStack { let wide = 1; Text(wide‸) }\nText(wide)",
        Some("0:13 wide"),
        &["0:13 wide", "0:28 wide"],
    );
    check("Text(\"a\").pad‸ding(8)", None, &[]);
    check("Text(unknown‸)", None, &[]);
    check(
        "on open(url) { emit(url‸) }",
        Some("0:8 url"),
        &["0:8 url", "0:20 url"],
    );
}

#[test]
fn names_in_broken_and_random_text_stay_in_the_source() {
    let mut state = 1542u64;
    let mut next = |limit: usize| {
        state = state
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        (state >> 33) as usize % limit
    };
    let pieces = [
        "component",
        "func",
        "state",
        "let",
        "for",
        "in",
        "on",
        "type",
        "enum",
        "import",
        "from",
        "slot",
        "catch",
        "a",
        "b",
        "Row",
        "(",
        ")",
        "{",
        "}",
        "[",
        "]",
        "<",
        ">",
        "=",
        "=>",
        ",",
        ":",
        ".",
        "$",
        "\"",
        "\\(",
        "🙂",
        "\n",
        "1",
        "/*",
        "*/",
        "//",
        "\"x\"",
    ];
    for _ in 0..20000 {
        let s = (0..next(24))
            .map(|_| pieces[next(pieces.len())])
            .collect::<Vec<_>>()
            .join(" ");
        let count = s.encode_utf16().count();
        let names = Names::new(&s);
        for r in &names.references {
            assert!(r.range.end <= count, "{s}");
            if let Some(d) = names.resolve(r) {
                assert_eq!(d.name, r.name)
            }
        }
        for d in &names.declarations {
            assert!(d.range.end <= count && d.extent.end <= count, "{s}");
            assert!(
                names
                    .references
                    .iter()
                    .any(|r| r.range == d.range && names.resolve(r) == Some(d)),
                "{} in {s}",
                d.name
            );
        }
    }
}
