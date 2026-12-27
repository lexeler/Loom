use loom_wire_bytes::json::{Number, NumberMode, Scanner, ValueStart};

fn over(text: &str) -> Scanner<'_> {
    Scanner::new(text.as_bytes(), false)
}

#[test]
fn bom_whitespace_and_literals() {
    let bom = b"\xEF\xBB\xBF";

    let input = [&bom[..], b" \t\r\ntrue"].concat();
    let mut skipped = Scanner::new(&input, true);
    assert_eq!(skipped.cursor(), 3);
    skipped.skip_whitespace();
    assert!(skipped.take_all(b"true"));
    assert!(skipped.is_at_end());

    let input = [&bom[..], b"true"].concat();
    let mut kept = Scanner::new(&input, false);
    assert_eq!(kept.cursor(), 0);
    assert!(!kept.take_all(b"true"));

    let input = [&bom[..], bom, b"null"].concat();
    let mut double = Scanner::new(&input, true);
    assert_eq!(double.cursor(), 3);
    double.skip_whitespace();
    assert_eq!(double.byte(), Some(0xEF));
    assert!(!double.take_all(b"null"));

    assert_eq!(Scanner::new(&bom[..2], true).cursor(), 0);

    let mut words = over("null false true");
    assert!(!words.take_all(b"true"));
    assert_eq!(words.cursor(), 0);
    assert!(words.take_all(b"null"));
    words.skip_whitespace();
    assert!(words.take_all(b"false"));
    words.skip_whitespace();
    assert!(words.take_all(b"true"));
    assert!(words.is_at_end());

    for partial in ["nul", "tru", "fals", "True", "FALSE", "NULL"] {
        let mut scanner = over(partial);
        for word in ["null", "true", "false"] {
            assert!(!scanner.take_all(word.as_bytes()), "{partial}");
        }
        assert_eq!(
            scanner.read_value_start(true, NumberMode::Exact, false),
            None,
            "{partial}"
        );
        assert_eq!(scanner.cursor(), 0, "{partial}");
    }

    let mut control = over("\x0B ");
    control.skip_whitespace();
    assert_eq!(control.cursor(), 0);
}

#[test]
fn member_separator_skips_whitespace_on_both_sides() {
    let mut scanner = over(" \t: \r\ntrue false");
    assert!(scanner.take_member_separator());
    assert!(scanner.take_all(b"true"));
    assert!(!scanner.take_member_separator());
    assert!(scanner.take_all(b"false"));
}

#[test]
fn value_start_checks_depth_before_consuming_the_opener() {
    let mut scanner = over("[ \tfalse]");
    assert_eq!(
        scanner.read_value_start(false, NumberMode::Exact, false),
        None
    );
    assert_eq!(scanner.cursor(), 0);
    assert_eq!(
        scanner.read_value_start(true, NumberMode::Exact, false),
        Some(ValueStart::Array)
    );
    assert_eq!(
        scanner.read_value_start(false, NumberMode::Exact, false),
        Some(ValueStart::Bool(false))
    );
    assert!(scanner.take(b']'));
}

#[test]
fn container_delimiters_and_skipped_bytes() {
    let mut strict = over(" , ]");
    assert_eq!(strict.take_container_end(b']', false), Some(false));
    assert_eq!(strict.byte(), Some(b']'));

    let mut trailing = over(" , ]");
    assert_eq!(trailing.take_container_end(b']', true), Some(true));
    assert!(trailing.is_at_end());

    let mut next = over(", 2");
    assert_eq!(next.take_container_end(b']', true), Some(false));
    assert_eq!(next.byte(), Some(b'2'));

    assert_eq!(over(" x").take_container_end(b'}', true), None);

    let input = br#""id""id""ix""#;
    let first = &input[..4];
    let mut keys = Scanner::new(input, false);
    assert!(keys.take_all(first));
    assert!(keys.take_all(first));
    assert_eq!(keys.cursor(), 8);
    assert!(!keys.take_all(first));
    assert_eq!(keys.cursor(), 8);
    assert!(keys.take_all(b"\"i"));
    assert!(!keys.take_all(first));
}

#[test]
fn strings_escapes_surrogates_and_utf8() {
    let valid = [
        (r#""""#, ""),
        (r#""plain""#, "plain"),
        (r#""Привет 漢字 é e\u0301 📨""#, "Привет 漢字 é e\u{301} 📨"),
        (r#""\"\\\/\b\f\n\r\t""#, "\"\\/\u{8}\u{c}\n\r\t"),
        (r#""\u0000\u0041\u00e9\u00E9\u0438\u20AC""#, "\0Aééи€"),
        (
            r#""\uD800\uDC00\ud83d\udce8\uDBFF\uDFFF""#,
            "\u{10000}📨\u{10FFFF}",
        ),
        (r#""mix\nПривет\t漢字\u0021end""#, "mix\nПривет\t漢字!end"),
        (
            r#""\u007f\u0080\u07ff\u0800\ud7ff\ue000\uffff""#,
            "\u{7f}\u{80}\u{7ff}\u{800}\u{d7ff}\u{e000}\u{ffff}",
        ),
    ];
    let joined: String = valid.iter().map(|(raw, _)| *raw).collect();
    let mut reuse = over(&joined);
    for (raw, expected) in valid {
        let mut single = over(raw);
        assert_eq!(
            single.read_string(false).as_deref(),
            Some(expected),
            "{raw}"
        );
        assert!(single.is_at_end(), "{raw}");
        assert_eq!(reuse.read_string(false).as_deref(), Some(expected), "{raw}");
    }
    assert!(reuse.is_at_end());

    for leading in [&b"\"\xEF\xBB\xBFa\""[..], br#""\ufeffa""#] {
        let kept = Scanner::new(leading, false).read_string(false);
        assert_eq!(kept.as_deref(), Some("\u{feff}a"));
        assert_eq!(Scanner::new(leading, false).read_string(true), None);
    }
    assert_eq!(
        over(r#""a\ufeffb""#).read_string(true).as_deref(),
        Some("a\u{feff}b")
    );

    let invalid: [&[u8]; 30] = [
        b"plain",
        br#""unclosed"#,
        br#""\""#,
        br#""\x""#,
        br#""\u12""#,
        br#""\u12g4""#,
        br#""\u12G4""#,
        br#""\ud800""#,
        br#""\ud83d\n""#,
        br#""\ud83d\u0041""#,
        br#""\ud83d\ud800""#,
        br#""\udc00""#,
        br#""\udfff""#,
        b"\"\x00\"",
        b"\"\x1F\"",
        b"\"\\n\x0A\"",
        b"\"\x80\"",
        b"\"\xC0\xAF\"",
        b"\"\xC1\xBF\"",
        b"\"\xE0\x80\xAF\"",
        b"\"\xED\xA0\x80\"",
        b"\"\xF0\x80\x80\xAF\"",
        b"\"\xF4\x90\x80\x80\"",
        b"\"\xF5\x80\x80\x80\"",
        b"\"\xFF\"",
        b"\"\xC2\"",
        b"\"\xE2\x82\"",
        b"\"\xF0\x9F\x98\"",
        b"\"\\n\xFF\"",
        b"\"\\n\xED\xA0\x80\"",
    ];
    for bytes in invalid {
        assert_eq!(
            Scanner::new(bytes, false).read_string(false),
            None,
            "{bytes:?}"
        );
    }
}

#[test]
fn numbers_in_all_modes_and_at_the_limits() {
    use Number::{Double, Int};
    use NumberMode::{Exact, ExactIntegers, SafeIntegers};

    fn read(token: &str, mode: NumberMode) -> Option<Number> {
        let mut scanner = over(token);
        let value = scanner.read_number(mode)?;
        scanner.is_at_end().then_some(value)
    }

    assert_eq!(read("0", Exact), Some(Int(0)));
    assert_eq!(read("-0", Exact), Some(Int(0)));
    assert_eq!(read("9223372036854775807", Exact), Some(Int(i64::MAX)));
    assert_eq!(read("-9223372036854775808", Exact), Some(Int(i64::MIN)));
    let unsigned = "18446744073709551615".parse().unwrap();
    assert_eq!(read("18446744073709551615", Exact), Some(Double(unsigned)));

    let Some(Double(negative_zero)) = read("-0.0", Exact) else {
        panic!("expected -0.0");
    };
    assert_eq!(negative_zero.to_bits(), (-0.0f64).to_bits());
    for token in ["-0.0", "-0e5"] {
        assert_eq!(read(token, ExactIntegers), Some(Int(0)), "{token}");
        assert_eq!(read(token, SafeIntegers), Some(Int(0)), "{token}");
    }

    assert_eq!(read("1e15", Exact), Some(Double(1e15)));
    assert_eq!(
        read("1e15", ExactIntegers),
        Some(Int(1_000_000_000_000_000))
    );
    assert_eq!(read("1e15", SafeIntegers), Some(Int(1_000_000_000_000_000)));
    assert_eq!(read("1e16", Exact), Some(Double(1e16)));
    assert_eq!(
        read("1e16", ExactIntegers),
        Some(Int(10_000_000_000_000_000))
    );
    assert_eq!(read("1e16", SafeIntegers), Some(Double(1e16)));

    assert_eq!(
        read("9223372036854775807.0", ExactIntegers),
        Some(Int(i64::MAX))
    );
    assert_eq!(
        read("-9223372036854775808.0", ExactIntegers),
        Some(Int(i64::MIN))
    );
    assert_eq!(
        read("18446744073709551610e-1", ExactIntegers),
        Some(Int(1_844_674_407_370_955_161))
    );
    assert_eq!(
        read("9223372036854775807.0", SafeIntegers),
        Some(Double(9223372036854775807.0))
    );

    for token in [
        "0.0",
        "-0.0",
        "0.1",
        "0.25",
        "1e22",
        "1e-22",
        "1e23",
        "1e-23",
        "9007199254740992.0",
        "9007199254740993.0",
        "0.000000000000000001",
        "0.00000000000000000001",
        "1.7976931348623157e308",
        "5e-324",
        "1e-400",
        "1e-99999999",
        "0e999",
    ] {
        let expected: f64 = token.parse().unwrap();
        let Some(Double(actual)) = read(token, Exact) else {
            panic!("{token}");
        };
        assert_eq!(actual.to_bits(), expected.to_bits(), "{token}");
    }

    for broken in [
        "",
        "-",
        "+1",
        "01",
        "-01",
        "00",
        ".5",
        "-.5",
        "1.",
        "1.e2",
        "1e",
        "1e+",
        "1e-",
        "1e400",
        "1e999",
        "-1e99999999",
    ] {
        for mode in [Exact, ExactIntegers, SafeIntegers] {
            assert_eq!(read(broken, mode), None, "{broken}");
        }
    }
}

#[test]
fn words_and_text_slices_as_the_callers_read_them() {
    let bytes = [
        0xAA, 0x08, 0x07, 0x06, 0x05, 0x04, 0x03, 0x02, 0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
        0xFF, 0xFF,
    ];
    let word = |at: usize| u64::from_le_bytes(*bytes[at..].first_chunk().unwrap());
    assert_eq!(word(1), 0x0102_0304_0506_0708);
    assert_eq!(word(9), u64::MAX);

    assert_eq!(std::str::from_utf8(&b"xxhelloyy"[2..7]), Ok("hello"));
    assert_eq!(
        std::str::from_utf8(&b"\x00\xEF\xBB\xBFhi\x00"[1..6]),
        Ok("\u{feff}hi")
    );
    assert_eq!(
        std::str::from_utf8(&b"\x01\xEF\xBF\xBD\x02"[1..4]),
        Ok("\u{fffd}")
    );
    assert!(std::str::from_utf8(&b"\x01\xEF\xBB\xBF\x80\x02"[1..5]).is_err());
}
