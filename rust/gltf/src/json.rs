use super::{LimitExceeded, Malformed, Result};
use loom_wire_bytes::json::{Number, NumberMode, Scanner, ValueStart};
use std::borrow::Cow;

#[derive(Debug)]
pub struct Object<'a>(Vec<(Cow<'a, str>, Value<'a>)>);
impl<'a> Object<'a> {
    pub fn new() -> Self {
        Self(Vec::new())
    }
    pub fn get(&self, key: &str) -> Option<&Value<'a>> {
        if self.0.len() <= 8 {
            self.0.iter().find(|(k, _)| k == key).map(|p| &p.1)
        } else {
            self.0
                .binary_search_by(|p| p.0.as_ref().cmp(key))
                .ok()
                .map(|i| &self.0[i].1)
        }
    }
    pub fn keys(&self) -> impl Iterator<Item = &Cow<'a, str>> {
        self.0.iter().map(|p| &p.0)
    }
    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }
    pub fn contains_key(&self, key: &str) -> bool {
        self.get(key).is_some()
    }
    fn finish(&mut self) {
        if self.0.len() > 8 {
            self.0.sort_by(|a, b| a.0.cmp(&b.0));
            self.0.dedup_by(|a, b| {
                if a.0 != b.0 {
                    return false;
                }
                if !cfg!(target_vendor = "apple") {
                    std::mem::swap(&mut a.1, &mut b.1)
                }
                true
            })
        } else {
            let mut i = 0;
            while i < self.0.len() {
                if let Some(j) = self.0[..i].iter().position(|p| p.0 == self.0[i].0) {
                    let v = self.0.remove(i);
                    if !cfg!(target_vendor = "apple") {
                        self.0[j] = v
                    }
                } else {
                    i += 1
                }
            }
        }
    }
}
impl<'a, 'b> IntoIterator for &'b Object<'a> {
    type Item = &'b (Cow<'a, str>, Value<'a>);
    type IntoIter = std::slice::Iter<'b, (Cow<'a, str>, Value<'a>)>;
    fn into_iter(self) -> Self::IntoIter {
        self.0.iter()
    }
}

#[derive(Debug)]
pub enum Value<'a> {
    Null,
    Bool(bool),
    Number(f64),
    Text(Cow<'a, str>),
    Array(Vec<Value<'a>>),
    Object(Object<'a>),
}
impl<'a> Value<'a> {
    pub fn object(&self) -> Option<&Object<'a>> {
        if let Value::Object(o) = self {
            Some(o)
        } else {
            None
        }
    }
    pub fn string(&self) -> Option<&str> {
        if let Value::Text(t) = self {
            Some(t)
        } else {
            None
        }
    }
    pub fn array(&self) -> Option<&[Value<'a>]> {
        if let Value::Array(v) = self {
            Some(v)
        } else {
            None
        }
    }
    pub fn number(&self) -> Option<f64> {
        if let Value::Number(n) = self {
            Some(*n)
        } else {
            None
        }
    }
    pub fn index(&self) -> Option<usize> {
        self.number()
            .filter(|n| n.fract() == 0.0 && (0.0..=i32::MAX as f64).contains(n))
            .map(|n| n as usize)
    }
}
pub trait Fields<'a> {
    fn object(&self, k: &str) -> Option<&Object<'a>>;
    fn string(&self, k: &str) -> Option<&str>;
    fn index(&self, k: &str) -> Option<usize>;
    fn boolean(&self, k: &str) -> Option<bool>;
    fn list(&self, k: &str, limit: usize) -> Result<Vec<&Object<'a>>>;
    fn optional(&self, k: &str, count: usize, what: &str) -> Result<Option<usize>>;
    fn required(&self, k: &str, count: usize, what: &str) -> Result<usize> {
        self.optional(k, count, what)?
            .ok_or_else(|| Malformed(format!("{what} has no {k}")))
    }
}
impl<'a> Fields<'a> for Object<'a> {
    fn object(&self, k: &str) -> Option<&Object<'a>> {
        self.get(k)?.object()
    }
    fn string(&self, k: &str) -> Option<&str> {
        self.get(k)?.string()
    }
    fn index(&self, k: &str) -> Option<usize> {
        self.get(k)?.index()
    }
    fn boolean(&self, k: &str) -> Option<bool> {
        if let Value::Bool(b) = self.get(k)? {
            Some(*b)
        } else {
            None
        }
    }
    fn list(&self, k: &str, limit: usize) -> Result<Vec<&Object<'a>>> {
        let Some(v) = self.get(k) else {
            return Ok(Vec::new());
        };
        let list = v
            .array()
            .ok_or_else(|| Malformed(format!("{k} is not an array")))?;
        if list.len() > limit {
            return Err(LimitExceeded(format!("more than {limit} {k}")));
        }
        list.iter()
            .map(|v| {
                v.object()
                    .ok_or_else(|| Malformed(format!("{k} entry is not an object")))
            })
            .collect()
    }
    fn optional(&self, k: &str, count: usize, what: &str) -> Result<Option<usize>> {
        self.get(k)
            .map(|v| {
                v.index()
                    .filter(|&i| i < count)
                    .ok_or_else(|| Malformed(format!("{what} {k} is out of range")))
            })
            .transpose()
    }
}
fn foundation_number(raw: &[u8]) -> Option<()> {
    let literal = raw.strip_prefix(b"-").unwrap_or(raw);
    let end = literal
        .iter()
        .position(|b| matches!(b, b'e' | b'E'))
        .unwrap_or(literal.len());
    let mut mantissa = &literal[..end];
    let exponent = if end == literal.len() {
        0
    } else {
        let suffix = literal.get(end + 1..)?;
        if suffix.len() > 4 {
            return None;
        }
        std::str::from_utf8(suffix).ok()?.parse::<i32>().ok()?
    };
    if mantissa.starts_with(b"0.") {
        mantissa = &mantissa[1..];
    }
    let point = mantissa.iter().position(|&b| b == b'.');
    let digits = mantissa.len() - usize::from(point.is_some());
    if digits > 17 {
        let fraction = point.map_or(0, |at| mantissa.len() - at - 1);
        i8::try_from(exponent.checked_sub(i32::try_from(fraction).ok()?)?).ok()?;
    }
    Some(())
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
        Value::Number(n) => n.is_finite(),
        Value::Array(list) => list.iter().all(is_finite),
        Value::Object(object) => object.0.iter().all(|(_, v)| is_finite(v)),
        _ => true,
    }
}

fn value<'a>(s: &mut Scanner<'a>, data: &'a [u8], depth: usize) -> Option<Value<'a>> {
    let start = s.cursor();
    let token = s.read_value_start(depth > 0, NumberMode::Exact, false);
    if cfg!(target_vendor = "apple") && matches!(data.get(start), Some(b'-' | b'0'..=b'9')) {
        let raw = data.get(start..s.cursor())?;
        if raw.len() > 17 {
            foundation_number(raw)?;
        }
        if token.is_none()
            && raw.starts_with(b"-")
            && raw.len() <= 16384
            && raw.iter().any(|c| matches!(c, b'e' | b'E'))
            && std::str::from_utf8(raw).ok()?.parse::<f64>().ok()? == f64::NEG_INFINITY
        {
            foundation_number(raw)?;
            return Some(Value::Null);
        }
    }
    if !cfg!(target_vendor = "apple")
        && token.is_none()
        && is_overflow(data.get(start..s.cursor())?)
    {
        return Some(Value::Number(f64::INFINITY));
    }
    Some(match token? {
        ValueStart::Null => Value::Null,
        ValueStart::Bool(b) => Value::Bool(b),
        ValueStart::String(t) => Value::Text(unmarked(data.get(start..s.cursor())?, t)),
        ValueStart::Number(n) => Value::Number(match n {
            Number::Int(i) => i as f64,
            Number::Double(v) => v,
        }),
        ValueStart::Object => {
            let mut object = Object::new();
            if !s.take(b'}') {
                loop {
                    let from = s.cursor();
                    let k = s.read_string(false)?;
                    let k = unmarked(data.get(from..s.cursor())?, k);
                    if !s.take_member_separator() {
                        return None;
                    }
                    let field = value(s, data, depth - 1)?;
                    object.0.push((k, field));
                    if s.take_container_end(b'}', true)? {
                        break;
                    }
                }
            }
            object.finish();
            Value::Object(object)
        }
        ValueStart::Array => {
            let mut list = Vec::new();
            if !s.take(b']') {
                loop {
                    list.push(value(s, data, depth - 1)?);
                    if s.take_container_end(b']', true)? {
                        break;
                    }
                }
            }
            Value::Array(list)
        }
    })
}
fn unmarked<'a>(literal: &[u8], text: Cow<'a, str>) -> Cow<'a, str> {
    let is_written = literal
        .iter()
        .position(|&b| b == b'"')
        .is_some_and(|at| literal[at + 1..].starts_with("\u{feff}".as_bytes()));
    if !text.starts_with('\u{feff}') || !(is_written || cfg!(target_vendor = "apple")) {
        return text;
    }
    match text {
        Cow::Borrowed(text) => Cow::Borrowed(&text['\u{feff}'.len_utf8()..]),
        Cow::Owned(text) => Cow::Owned(text['\u{feff}'.len_utf8()..].to_owned()),
    }
}
fn foundation_string_bytes(data: &[u8]) -> Option<String> {
    let mut rest = data;
    let mut bytes = 0usize;
    while let Err(e) = std::str::from_utf8(rest) {
        let invalid = e.valid_up_to();
        if rest[invalid] != 0xa9 {
            return None;
        }
        rest = &rest[invalid + 1..];
        bytes += 1;
    }
    if bytes == 0 {
        return None;
    }
    Some(String::from_utf8_lossy(data).into_owned())
}
fn owned(value: Value<'_>) -> Value<'static> {
    match value {
        Value::Object(o) => Value::Object(owned_object(o)),
        Value::Array(a) => Value::Array(a.into_iter().map(owned).collect()),
        Value::Text(t) => Value::Text(Cow::Owned(t.into_owned())),
        Value::Bool(n) => Value::Bool(n),
        Value::Number(n) => Value::Number(n),
        Value::Null => Value::Null,
    }
}
fn owned_object(o: Object<'_>) -> Object<'static> {
    Object(
        o.0.into_iter()
            .map(|(k, v)| (Cow::Owned(k.into_owned()), owned(v)))
            .collect(),
    )
}
pub fn parse(data: &[u8], depth: usize) -> Result<Object<'_>> {
    let mut scanner = Scanner::new(data, true);
    scanner.skip_whitespace();
    if let Some(v) = value(&mut scanner, data, depth.min(128)) {
        scanner.skip_whitespace();
        if scanner.is_at_end() && is_finite(&v) {
            match v {
                Value::Object(o) => return Ok(o),
                Value::Array(_) => return Err(Malformed("JSON root is not an object".into())),
                _ => {}
            }
        }
    }
    let mut nesting = 0i64;
    let mut string = false;
    let mut escape = false;
    for &b in data {
        if b == 0 {
            return Err(LimitExceeded(format!(
                "JSON nesting is deeper than {depth}"
            )));
        }
        if string {
            if escape {
                escape = false
            } else if b == b'\\' {
                escape = true
            } else if b == b'"' {
                string = false
            }
        } else {
            match b {
                b'"' => string = true,
                b'{' | b'[' => nesting += 1,
                b'}' | b']' => nesting -= 1,
                _ => {}
            }
            if nesting < 0 || nesting as usize > depth {
                return Err(LimitExceeded(format!(
                    "JSON nesting is deeper than {depth}"
                )));
            }
        }
    }
    if cfg!(target_vendor = "apple")
        && data.contains(&0xa9)
        && let Some(text) = foundation_string_bytes(data)
    {
        return parse(text.as_bytes(), depth).map(owned_object);
    }
    Err(Malformed("JSON does not parse".into()))
}
