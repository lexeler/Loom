use crate::Result;
use loom_wire_bytes::json::{Number, NumberMode, Scanner, ValueStart};
use std::borrow::Cow;
use std::collections::HashMap;

pub type Object<'a> = HashMap<Cow<'a, str>, Value<'a>>;
pub enum Value<'a> {
    Null,
    Bool(bool),
    Number(f64),
    Text(Cow<'a, str>),
    Array(Vec<Value<'a>>),
    Object(Object<'a>),
    Cells(usize, std::cell::Cell<Vec<u32>>),
}

fn cells(reader: &mut Scanner<'_>, bytes: &[u8]) -> Option<Vec<u32>> {
    let tail = bytes.get(reader.cursor()..)?;
    let mut values = Vec::new();
    let mut i = 0;
    if let Some(end) = tail.iter().take(4096).position(|b| *b == b']') {
        values.reserve((end + 1) / 2);
    } else {
        values.reserve(2048);
    }
    let mut short = true;
    loop {
        while short && let Some(chunk) = tail.get(i..)?.first_chunk::<16>() {
            let mut batch = [0u32; 8];
            let mut invalid = false;
            for (v, pair) in batch.iter_mut().zip(chunk.as_chunks::<2>().0) {
                let digit = pair[0].wrapping_sub(b'0');
                invalid |= digit > 9 || pair[1] != b',';
                *v = u32::from(digit)
            }
            if invalid {
                break;
            }
            values.extend_from_slice(&batch);
            i += 16;
        }
        let first = tail.get(i)?.wrapping_sub(b'0');
        if first > 9 {
            return None;
        }
        let mut n = u32::from(first);
        let begin = i;
        if let Some(word) = tail.get(i..)?.first_chunk::<8>() {
            let word = u64::from_le_bytes(*word);
            let marked = (word ^ 0x3030_3030_3030_3030).wrapping_add(0x7676_7676_7676_7676)
                | (word ^ 0x3030_3030_3030_3030);
            let stop = (marked & 0x8080_8080_8080_8080).trailing_zeros() / 8;
            if first == 0 && stop > 1 {
                return None;
            }
            if stop > 0 && stop < 8 {
                let padded = (word & 0x0f0f_0f0f_0f0f_0f0f) << (8 * (8 - stop));
                let pairs = padded.wrapping_mul(2561) >> 8;
                let quads = (pairs & 0x00ff_00ff_00ff_00ff).wrapping_mul(6553601) >> 16;
                n = ((quads & 0x0000_ffff_0000_ffff).wrapping_mul(42949672960001) >> 32) as u32;
                i += stop as usize;
            } else {
                i += 1;
                if first != 0 {
                    while let Some(d @ b'0'..=b'9') = tail.get(i) {
                        n = n.checked_mul(10)?.checked_add(u32::from(*d - b'0'))?;
                        i += 1;
                    }
                }
            }
        } else {
            i += 1;
            if first != 0 {
                while let Some(d @ b'0'..=b'9') = tail.get(i) {
                    n = n.checked_mul(10)?.checked_add(u32::from(*d - b'0'))?;
                    i += 1;
                }
            }
        }
        values.push(n);
        short = i - begin == 1;
        if tail.get(i) == Some(&b',') && tail.get(i + 1).is_some_and(u8::is_ascii_digit) {
            i += 1;
            continue;
        }
        while matches!(tail.get(i), Some(b' ' | b'\t' | b'\r' | b'\n')) {
            i += 1
        }
        match tail.get(i)? {
            b']' => break,
            b',' => i += 1,
            _ => return None,
        }
        while matches!(tail.get(i), Some(b' ' | b'\t' | b'\r' | b'\n')) {
            i += 1
        }
        if tail.get(i) == Some(&b']') {
            break;
        }
    }
    reader.take_all(&tail[..=i]).then_some(values)
}

enum Container<'a> {
    Array(Vec<Value<'a>>),
    Object(Object<'a>, Cow<'a, str>),
}
fn unmarked(literal: &[u8]) -> Option<String> {
    const MARK: &[u8] = &[0xef, 0xbb, 0xbf];
    let mut kept = Vec::with_capacity(literal.len());
    let mut rest = literal.strip_prefix(b"\"")?;
    kept.push(b'"');
    let mut at_start = true;
    while let Some(&byte) = rest.first() {
        if at_start && let Some(after) = rest.strip_prefix(MARK) {
            rest = after;
            at_start = false;
            continue;
        }
        at_start = byte == b'\\';
        let length = match rest {
            [b'\\', b'u', ..] => 6,
            [b'\\', ..] => 2,
            _ => 1,
        };
        let (taken, after) = rest.split_at_checked(length)?;
        kept.extend_from_slice(taken);
        rest = after;
    }
    Some(Scanner::new(&kept, false).read_string(false)?.into_owned())
}
fn string<'a>(literal: &[u8], text: Cow<'a, str>, apple: bool) -> Option<Cow<'a, str>> {
    if apple && text.starts_with('\u{feff}') {
        return Some(Cow::Owned(text['\u{feff}'.len_utf8()..].to_owned()));
    }
    if apple || !text.contains('\u{feff}') {
        return Some(text);
    }
    let start = literal.iter().position(|&b| b == b'"')?;
    let end = literal.iter().rposition(|&b| b == b'"')?;
    unmarked(literal.get(start..=end)?).map(Cow::Owned)
}
fn key<'a>(reader: &mut Scanner<'a>, bytes: &'a [u8], apple: bool) -> Option<Cow<'a, str>> {
    let start = reader.cursor();
    let name = reader.read_string(false)?;
    let name = string(bytes.get(start..reader.cursor())?, name, apple)?;
    reader.take_member_separator().then_some(name)
}
fn is_overflow(raw: &[u8]) -> bool {
    let raw = raw.trim_ascii();
    raw.iter().any(|b| matches!(b, b'e' | b'E'))
        && raw
            .iter()
            .all(|b| matches!(b, b'0'..=b'9' | b'-' | b'+' | b'.' | b'e' | b'E'))
        && std::str::from_utf8(raw)
            .ok()
            .and_then(|text| text.parse::<f64>().ok())
            .is_some_and(f64::is_infinite)
}
fn is_finite(value: &Value<'_>) -> bool {
    match value {
        Value::Number(n) => !n.is_infinite(),
        Value::Array(list) => list.iter().all(is_finite),
        Value::Object(object) => object.values().all(is_finite),
        _ => true,
    }
}
fn parse_json(bytes: &[u8], apple: bool) -> Option<Value<'_>> {
    let mut reader = Scanner::new(bytes, true);
    reader.skip_whitespace();
    let mut stack = Vec::new();
    loop {
        let start = reader.cursor();
        let token = reader.read_value_start(stack.len() < 512, NumberMode::Exact, false);
        let token = if apple && matches!(bytes.get(start), Some(b'-' | b'0'..=b'9')) {
            let raw = bytes.get(start..reader.cursor())?;
            if raw == b"-" && reader.take_all(b"NaN") {
                Some(ValueStart::Number(Number::Double(f64::NAN)))
            } else if raw.len() >= 6
                && let Some(i) = raw.iter().position(|b| matches!(b, b'e' | b'E'))
            {
                let short = raw[..i].iter().filter(|b| b.is_ascii_digit()).count() <= 17;
                if raw.len() - i > 5
                    || (!short
                        && std::str::from_utf8(&raw[i + 1..])
                            .ok()?
                            .parse::<i8>()
                            .is_err())
                {
                    return None;
                }
                token.or_else(|| {
                    if short
                        && raw.starts_with(b"-")
                        && std::str::from_utf8(raw).ok()?.parse::<f64>().ok()? == f64::NEG_INFINITY
                    {
                        Some(ValueStart::Number(Number::Double(f64::NEG_INFINITY)))
                    } else {
                        None
                    }
                })
            } else {
                token
            }
        } else if apple {
            token
        } else {
            token.or_else(|| {
                is_overflow(bytes.get(start..reader.cursor())?)
                    .then_some(ValueStart::Number(Number::Double(f64::INFINITY)))
            })
        }?;
        let mut value = match token {
            ValueStart::Null => Value::Null,
            ValueStart::Bool(b) => Value::Bool(b),
            ValueStart::Number(n) => Value::Number(match n {
                Number::Int(v) => v as f64,
                Number::Double(v) => v,
            }),
            ValueStart::String(t) => {
                Value::Text(string(bytes.get(start..reader.cursor())?, t, apple)?)
            }
            ValueStart::Array if reader.take(b']') => Value::Array(Vec::new()),
            ValueStart::Array => {
                if matches!(stack.last(),Some(Container::Object(_,k)) if k=="data")
                    && let Some(values) = cells(&mut reader, bytes)
                {
                    Value::Cells(values.len(), std::cell::Cell::new(values))
                } else {
                    stack.push(Container::Array(Vec::new()));
                    continue;
                }
            }
            ValueStart::Object if reader.take(b'}') => Value::Object(Object::new()),
            ValueStart::Object => {
                stack.push(Container::Object(
                    Object::new(),
                    key(&mut reader, bytes, apple)?,
                ));
                continue;
            }
        };
        loop {
            match stack.pop() {
                Some(Container::Array(mut list)) => {
                    list.push(value);
                    if reader.take_container_end(b']', true)? {
                        value = Value::Array(list)
                    } else {
                        stack.push(Container::Array(list));
                        break;
                    }
                }
                Some(Container::Object(mut object, k)) => {
                    if apple {
                        object.entry(k).or_insert(value);
                    } else {
                        object.insert(k, value);
                    }
                    if reader.take_container_end(b'}', true)? {
                        value = Value::Object(object)
                    } else {
                        stack.push(Container::Object(object, key(&mut reader, bytes, apple)?));
                        break;
                    }
                }
                None => {
                    reader.skip_whitespace();
                    return (reader.is_at_end() && (apple || is_finite(&value))).then_some(value);
                }
            }
        }
    }
}

pub fn utf8(bytes: &[u8], apple: bool) -> Option<Cow<'_, [u8]>> {
    let (width, is_big, skip) = match *bytes {
        [0, 0, 0xfe, 0xff, ..] => (4, true, 4),
        [0xff, 0xfe, 0, 0, ..] if apple => return None,
        [0xff, 0xfe, 0, 0, ..] => (4, false, 4),
        [0xfe, 0xff, ..] => (2, true, 2),
        [0xff, 0xfe, ..] => (2, false, 2),
        [0xef, 0xbb, 0xbf, ..] => return Some(Cow::Borrowed(bytes)),
        [0, 0, 0, d, ..] if d != 0 => (4, true, 0),
        [a, 0, 0, 0, ..] if a != 0 => (4, false, 0),
        [0, b, 0, d, ..] if b != 0 && d != 0 => (2, true, 0),
        [a, 0, c, 0, ..] if a != 0 && c != 0 => (2, false, 0),
        [0, b] if b != 0 => (2, true, 0),
        [a, 0] if a != 0 => (2, false, 0),
        _ => return Some(Cow::Borrowed(bytes)),
    };
    let units = bytes[skip..].chunks_exact(width).map(|unit| {
        let join = |value: u32, byte: &u8| value << 8 | u32::from(*byte);
        if is_big {
            unit.iter().fold(0, join)
        } else {
            unit.iter().rev().fold(0, join)
        }
    });
    let text: String = if width == 4 {
        units.map(char::from_u32).collect::<Option<_>>()?
    } else {
        char::decode_utf16(units.map(|unit| unit as u16))
            .collect::<std::result::Result<_, _>>()
            .ok()?
    };
    (!text.starts_with('\u{feff}')).then(|| Cow::Owned(text.into_bytes()))
}

pub fn object<'a>(bytes: &'a [u8], name: &str, apple: bool) -> Result<Object<'a>> {
    match parse_json(bytes, apple) {
        Some(Value::Object(map)) => Ok(map),
        Some(Value::Array(_)) => Err(format!("{name} root must be an object")),
        _ => Err(format!("{name} is not valid JSON")),
    }
}
impl<'a> Value<'a> {
    pub fn as_object(&self, message: &str) -> Result<&Object<'a>> {
        match self {
            Self::Object(v) => Ok(v),
            _ => Err(message.into()),
        }
    }
    pub fn as_str(&self) -> Option<&str> {
        if let Self::Text(t) = self {
            Some(t)
        } else {
            None
        }
    }
    pub fn number(&self) -> Option<f64> {
        if let Self::Number(n) = self {
            Some(*n)
        } else {
            None
        }
    }
    pub fn boolean(&self, k: &str) -> Result<bool> {
        match self {
            Self::Bool(b) => Ok(*b),
            Self::Number(n) => Ok(*n != 0.0),
            Self::Text(t) if t == "true" => Ok(true),
            Self::Text(t) if t == "false" => Ok(false),
            _ => Err(format!("{k} must be a bool")),
        }
    }
}
pub trait Fields<'a> {
    fn field(&self, k: &str) -> Option<&Value<'a>>;
    fn text(&self, k: &str) -> Result<Option<&str>>;
    fn list(&self, k: &str) -> Result<&[Value<'a>]> {
        match self.field(k) {
            None => Ok(&[]),
            Some(Value::Array(v)) => Ok(v),
            _ => Err(format!("{k} must be an array")),
        }
    }
    fn boolean(&self, k: &str) -> Result<Option<bool>> {
        self.field(k).map(|v| v.boolean(k)).transpose()
    }
    fn float(&self, k: &str, default: f32) -> Result<f32> {
        let Some(value) = self.field(k) else {
            return Ok(default);
        };
        value
            .number()
            .filter(|n| n.abs() <= 1e7)
            .map(|n| n as f32)
            .ok_or_else(|| format!("{k} must be a finite number within ±10000000"))
    }
    fn int(&self, k: &str, min: usize, max: usize, strict: bool) -> Result<Option<usize>>;
    fn required(&self, k: &str, min: usize, max: usize, strict: bool) -> Result<usize> {
        self.int(k, min, max, strict)?
            .ok_or_else(|| format!("{k} is missing"))
    }
    fn kind(&self) -> Result<Option<&str>> {
        if let Some(t) = self.text("type")?.filter(|s| !s.is_empty()) {
            Ok(Some(t))
        } else {
            self.text("class")
        }
    }
}
impl<'a> Fields<'a> for Object<'a> {
    fn text(&self, k: &str) -> Result<Option<&str>> {
        let Some(value) = self.field(k) else {
            return Ok(None);
        };
        let text = value
            .as_str()
            .ok_or_else(|| format!("{k} must be a string"))?;
        if text.len() > 256 {
            return Err(format!("{k} is longer than 256 bytes"));
        }
        Ok(Some(text))
    }
    fn field(&self, k: &str) -> Option<&Value<'a>> {
        self.get(k).filter(|v| !matches!(v, Value::Null))
    }
    fn int(&self, k: &str, min: usize, max: usize, strict: bool) -> Result<Option<usize>> {
        let Some(value) = (if strict { self.get(k) } else { self.field(k) }) else {
            return Ok(None);
        };
        let n = value
            .number()
            .filter(|n| *n >= min as f64 && *n <= max as f64)
            .ok_or_else(|| format!("{k} must be a number in {min}...{max}"))?;
        if strict && n.fract() != 0.0 {
            return Err(format!("{k} must be an integer"));
        }
        Ok(Some(n as usize))
    }
}

#[cfg(test)]
mod tests {
    use super::{Value, parse_json};

    fn cells(text: &str) -> Option<Vec<u32>> {
        match parse_json(format!("{{\"data\":[{text}]}}").as_bytes(), false)? {
            Value::Object(mut map) => match map.remove("data")? {
                Value::Cells(_, values) => Some(values.take()),
                Value::Array(list) => list.iter().map(|v| v.number().map(|n| n as u32)).collect(),
                _ => None,
            },
            _ => None,
        }
    }

    fn kind(text: &str) -> Option<(bool, Vec<u32>)> {
        let Value::Object(mut map) = parse_json(text.as_bytes(), false)? else {
            return None;
        };
        match map.remove("data")? {
            Value::Cells(_, values) => Some((true, values.take())),
            Value::Array(list) => Some((
                false,
                list.iter()
                    .filter_map(|v| v.number().map(|n| n as u32))
                    .collect(),
            )),
            _ => None,
        }
    }

    fn many() -> Vec<u32> {
        (0..100)
            .map(|i| if i % 7 == 0 { u32::MAX - i } else { i * 977 })
            .collect()
    }

    fn joined(values: &[u32], separator: &str) -> String {
        values
            .iter()
            .map(u32::to_string)
            .collect::<Vec<_>>()
            .join(separator)
    }

    #[test]
    fn plain_lists_are_read_as_cells() {
        for separator in [",", ", ", " ,\t", ",\n            ", ",\r\n"] {
            for key in ["\"data\":", "\"data\": ", "\"data\"\n:\t\r\n"] {
                let text = format!("{{{key}[{}]}}", joined(&many(), separator));
                assert_eq!(kind(&text), Some((true, many())), "{separator:?} {key:?}");
            }
        }
    }

    #[test]
    fn a_list_of_sixty_four_bytes_is_read_at_every_position() {
        let mut short = vec![1; 31];
        short.push(12);
        for padding in 0..130 {
            let text = format!(
                r#"{{"note":"{}","data":[{}]}}"#,
                "x".repeat(padding),
                joined(&short, ",")
            );
            assert_eq!(kind(&text), Some((true, short.clone())), "{padding}");
        }
    }

    #[test]
    fn unusual_cells_stay_a_plain_list() {
        let cells = many();
        let (front, back) = (joined(&cells[..50], ","), joined(&cells[51..], ","));
        for cell in [
            "1.0",
            "1e3",
            "-0",
            "-1",
            "1.5",
            "4294967296",
            "10000000000",
            "18446744073709551617",
            "null",
            "true",
            "\"7\"",
            "[7]",
            "{}",
        ] {
            let text = format!(r#"{{"data":[{front},{cell},{back}]}}"#);
            assert_ne!(kind(&text).map(|k| k.0), Some(true), "{cell}");
        }
        for cell in ["01", "00", "1e400", "", "1 2", "+1", "NaN"] {
            let text = format!(r#"{{"data":[{front},{cell},{back}]}}"#);
            assert_eq!(kind(&text), None, "{cell}");
        }
    }

    #[test]
    fn lists_of_other_keys_stay_a_plain_list() {
        for key in ["layers", "tilesets", "data ", "da ta", "x\\\"data"] {
            let text = format!(r#"{{"{key}":[{}]}}"#, joined(&many(), ","));
            let Some(Value::Object(map)) = parse_json(text.as_bytes(), false) else {
                panic!("{key}");
            };
            assert!(
                matches!(map.values().next(), Some(Value::Array(_))),
                "{key}"
            );
        }
    }

    fn text_of(literal: &str, apple: bool) -> String {
        let text = format!("{{{literal}:{literal}}}");
        let Some(Value::Object(map)) = parse_json(text.as_bytes(), apple) else {
            panic!("{literal}");
        };
        let (key, value) = map.into_iter().next().unwrap();
        assert_eq!(value.as_str(), Some(key.as_ref()), "{literal}");
        key.into_owned()
    }

    #[test]
    fn a_mark_goes_as_in_foundation_on_each_system() {
        for (literal, linux, apple) in [
            ("\"\u{feff}a\"", "a", "a"),
            ("\"a\u{feff}b\"", "a\u{feff}b", "a\u{feff}b"),
            ("\"\u{feff}\u{feff}a\"", "\u{feff}a", "\u{feff}a"),
            ("\"\u{feff}\"", "", ""),
            ("\"\\n\u{feff}a\"", "\na", "\n\u{feff}a"),
            ("\"\\u0041\u{feff}a\"", "Aa", "A\u{feff}a"),
            ("\"\\ufeffa\"", "\u{feff}a", "a"),
            ("\"\\ufeff\\ufeffa\"", "\u{feff}\u{feff}a", "\u{feff}a"),
            ("\"\\\\\u{feff}\"", "\\", "\\\u{feff}"),
        ] {
            assert_eq!(text_of(literal, false), linux, "{literal}");
            assert_eq!(text_of(literal, true), apple, "{literal}");
        }
    }

    #[test]
    fn a_repeated_key_takes_the_last_value_on_linux_and_the_first_on_apple() {
        for (apple, expected) in [(false, 2.0), (true, 1.0)] {
            let Some(Value::Object(map)) = parse_json(br#"{"a":1,"a":2}"#, apple) else {
                panic!("{apple}");
            };
            assert_eq!(map["a"].number(), Some(expected), "{apple}");
        }
    }

    #[test]
    fn a_number_out_of_range_counts_only_while_nothing_overwrites_it() {
        assert!(parse_json(br#"{"a":1e999,"a":1}"#, false).is_some());
        assert!(parse_json(br#"{"a":1e999,"a":1}"#, true).is_none());
        for refused in [r#"{"a":1e999}"#, r#"{"a":1,"a":1e999}"#, r#"{"a":[1e999]}"#] {
            assert!(parse_json(refused.as_bytes(), false).is_none(), "{refused}");
        }
        assert!(parse_json(br#"{"a":-1e999}"#, true).is_some());
    }

    #[test]
    fn digit_runs_of_every_length_read_exactly() {
        let mut state = 0x9e37_79b9_7f4a_7c15_u64;
        let mut values = Vec::new();
        for length in 1..=10u32 {
            for _ in 0..300 {
                state = state
                    .wrapping_mul(6364136223846793005)
                    .wrapping_add(1442695040888963407);
                let top = 10u64.pow(length);
                let bottom = if length == 1 { 0 } else { top / 10 };
                values.push((bottom + (state >> 20) % (top - bottom)).min(u32::MAX.into()) as u32);
            }
        }
        values.extend([0, 7, 0, 99_999_999, 100_000_000, u32::MAX, 10, 1]);
        for tail in ["", " ", ",\n"] {
            let text = values
                .iter()
                .map(u32::to_string)
                .collect::<Vec<_>>()
                .join(",");
            assert_eq!(cells(&format!("{text}{tail}")), Some(values.clone()));
        }
        assert_eq!(cells("1,2,3 , 4"), Some(vec![1, 2, 3, 4]));
        assert_eq!(cells("12345678,9"), Some(vec![12_345_678, 9]));
        assert_eq!(cells("00,1"), None);
        assert_eq!(cells("01,1"), None);
        assert_eq!(cells("0,00000000"), None);
    }
}
