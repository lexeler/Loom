use loom_svg::{Limits, compile};

const CASES: &str = include_str!("removed.txt");

fn unpacked(text: &str) -> String {
    let mut out = String::new();
    let mut chars = text.chars();
    while let Some(c) = chars.next() {
        out.push(if c == '\\' {
            match chars.next() {
                Some('n') => '\n',
                Some('r') => '\r',
                Some('t') => '\t',
                Some('0') => '\0',
                Some(other) => other,
                None => '\\',
            }
        } else {
            c
        });
    }
    out
}

fn fingerprint(bytes: &[u8]) -> String {
    if bytes.len() <= 160 {
        return bytes.iter().map(|b| format!("{b:02x}")).collect();
    }
    let hash = bytes.iter().fold(0xcbf2_9ce4_8422_2325_u64, |h, &b| {
        (h ^ u64::from(b)).wrapping_mul(0x0100_0000_01b3)
    });
    format!("#{}:{hash:016x}", bytes.len())
}

#[test]
fn the_pictures_of_the_removed_swift_tests_read_as_the_swift_reader_read_them() {
    let mut wrong = Vec::new();
    for (line, case) in CASES.lines().enumerate() {
        let fields: Vec<&str> = case.split('\t').collect();
        let limits = if fields[0] == "0" {
            Limits::APP
        } else {
            Limits::UNTRUSTED
        };
        let source = unpacked(fields[1]);
        let (kind, answer, warnings) = match compile(&source, &limits) {
            Ok(done) => ("ok", fingerprint(&done.vector.encoded()), done.warnings),
            Err(error) => ("error", error.message, Vec::new()),
        };
        let expected: Vec<String> = fields[4..].iter().map(|w| unpacked(w)).collect();
        let expected_answer = if kind == "error" {
            unpacked(fields[3])
        } else {
            fields[3].to_string()
        };
        if (kind, &answer, &warnings) != (fields[2], &expected_answer, &expected) {
            wrong.push(format!("line {}: {kind} {answer} {warnings:?}", line + 1));
        }
    }
    assert!(wrong.is_empty(), "{}", wrong.join("\n"));
}
