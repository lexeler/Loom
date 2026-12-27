mod strings;

use std::borrow::Cow;
use std::rc::Rc;

use crate::host::Host;
use crate::vm::{
    self, COLLECTION_LIMIT, STRING_LIMIT, binary, compare, equal, field, sort_order, sorted_places, string,
};
use crate::{BinaryOp, Builtin, ColorRef, Value, standard, text};

pub fn cost(f: Builtin, args: &[Value]) -> i64 {
    use Builtin::*;
    match f {
        DateParse | DateFormat | DateDayRange => 256,
        First | Last | IsEmpty | Abs | Round | Floor | Ceil | Fixed | Hex | Compact => 0,
        PxFloor | PxRound | PxCeil | PxCount => 0,
        RegexMatches | RegexExtract | RegexFindAll => {
            let (Some(text), Some(pattern)) =
                (args.first().and_then(Value::as_str), args.get(1).and_then(Value::as_str))
            else {
                return 0;
            };
            loom_regex::evaluation_cost(text.len(), pattern) as i64
        }
        Count => match args.first() {
            Some(Value::String(s)) => (s.len() >> 5) as i64,
            _ => 0,
        },
        Range => {
            let lo = if args.len() > 1 { args[0].as_int().unwrap_or(0) } else { 0 };
            let hi = if args.len() > 1 {
                args[1].as_int().unwrap_or(0)
            } else {
                args.first().and_then(Value::as_int).unwrap_or(0)
            };
            if hi <= lo {
                return 0;
            }
            let length = match hi.checked_sub(lo) {
                Some(length) => (length as usize).min(COLLECTION_LIMIT),
                None => COLLECTION_LIMIT,
            };
            (length >> 4) as i64
        }
        Sort | Keys => {
            let n = args.first().map(vm::size).unwrap_or(0);
            n * 1.max(64 - (n << 4).leading_zeros() as i64)
        }
        _ => args.iter().map(vm::size).sum(),
    }
}

fn clusters(text: &str) -> Vec<&str> {
    text::clusters(text).into_iter().map(|(s, e)| &text[s as usize..e as usize]).collect()
}

pub(crate) fn upper(text: &str) -> String {
    text.chars().flat_map(char::to_uppercase).collect()
}

pub(crate) fn lower(text: &str) -> String {
    text.chars().flat_map(char::to_lowercase).collect()
}

pub fn fixed(x: f64, digits: usize) -> String {
    if x.is_nan() {
        "nan".into()
    } else if x.is_infinite() {
        if x > 0.0 { "inf".into() } else { "-inf".into() }
    } else {
        format!("{x:.digits$}")
    }
}

fn hex(i: i64) -> String {
    if i < 0 { format!("-{:x}", i.unsigned_abs()) } else { format!("{i:x}") }
}

pub(crate) fn fill(format: &str, values: &[String]) -> Option<String> {
    if format.len() > STRING_LIMIT {
        return None;
    }
    let bytes = format.as_bytes();
    let number = |from: usize| -> Option<(usize, usize)> {
        let mut j = from;
        let mut n = 0;
        while j < bytes.len() && j - from < 3 && bytes[j].is_ascii_digit() {
            n = n * 10 + (bytes[j] - b'0') as usize;
            j += 1;
        }
        if j > from { Some((n, j)) } else { None }
    };
    let is_conversion = |j: usize| j < bytes.len() && (bytes[j] == b'@' || bytes[j] == b'd');
    let mut out: Vec<u8> = Vec::new();
    let mut next = 0;
    let mut literal_start = 0;
    let mut i = 0;
    while i < bytes.len() {
        let mut replacement: Option<(&str, usize)> = None;
        if bytes[i] == b'%' && i + 1 < bytes.len() {
            if bytes[i + 1] == b'%' {
                replacement = Some(("%", i + 2));
            } else if is_conversion(i + 1) && next < values.len() {
                replacement = Some((&values[next], i + 2));
                next += 1;
            } else if let Some((n, end)) = number(i + 1)
                && end < bytes.len()
                && bytes[end] == b'$'
                && is_conversion(end + 1)
                && n >= 1
                && n <= values.len()
            {
                replacement = Some((&values[n - 1], end + 2));
            }
        } else if bytes[i] == b'{'
            && let Some((n, end)) = number(i + 1)
            && end < bytes.len()
            && bytes[end] == b'}'
            && n < values.len()
        {
            replacement = Some((&values[n], end + 1));
        }
        let Some((text, end)) = replacement else {
            i += 1;
            continue;
        };
        let literal = &bytes[literal_start..i];
        if out.len() + literal.len() + text.len() > STRING_LIMIT {
            return None;
        }
        out.extend_from_slice(literal);
        out.extend_from_slice(text.as_bytes());
        i = end;
        literal_start = i;
    }
    if literal_start == 0 {
        return Some(format.to_string());
    }
    let tail = &bytes[literal_start..];
    if out.len() + tail.len() > STRING_LIMIT {
        return None;
    }
    out.extend_from_slice(tail);
    Some(String::from_utf8_lossy(&out).into_owned())
}

fn precedes_ascii(lhs: &str, rhs: &str, upper_case: bool) -> bool {
    let converted = |byte: u8| {
        if upper_case { byte.to_ascii_uppercase() } else { byte.to_ascii_lowercase() }
    };
    let mut left = lhs.bytes();
    let mut right = rhs.bytes();
    for _ in 0..32 {
        let (Some(a), Some(b)) = (left.next(), right.next()) else { return lhs.len() < rhs.len() };
        if a == b {
            continue;
        }
        let (x, y) = (converted(a), converted(b));
        if x != y {
            return x < y;
        }
    }
    if upper_case { upper(lhs) < upper(rhs) } else { lower(lhs) < lower(rhs) }
}

fn ordered(a: &Value, b: &Value) -> std::cmp::Ordering {
    compare(a, b).unwrap_or(std::cmp::Ordering::Equal)
}

pub(crate) fn ask(host: &mut dyn Host, f: Builtin, args: &[Value]) -> Value {
    let answer = match f {
        Builtin::L10n => match args.split_first() {
            Some((key, rest)) => host.string(&key.text(), rest),
            None => None,
        },
        Builtin::L10nPlural => match (args.first().and_then(Value::as_str), args.get(1).and_then(Value::as_int)) {
            (Some(key), Some(count)) => {
                let key = if key.ends_with("_other") { Cow::Borrowed(key) } else { Cow::Owned(format!("{key}_other")) };
                let mut values = Vec::with_capacity(args.len() - 1);
                values.push(Value::Int(count));
                values.extend_from_slice(&args[2..]);
                host.string(&key, &values)
            }
            _ => None,
        },
        _ => None,
    };
    match answer {
        Some(text) if text.len() <= STRING_LIMIT => Value::String(text),
        Some(_) => Value::Null,
        None => call(f, args),
    }
}

fn scale_of(v: &Value) -> f64 {
    v.as_finite_double().filter(|s| *s > 0.0).unwrap_or(1.0)
}

fn pixels(v: f64, scale: f64) -> f64 {
    (v * scale).round()
}

pub fn pixel_number(f: Builtin, v: &Value, scale: &Value) -> Value {
    use Builtin::*;
    const EPSILON: f64 = 0.000_001;
    let scale = scale_of(scale);
    let Some(v) = v.as_finite_double() else { return Value::Null };
    Value::Double(match f {
        PxFloor => (v * scale + EPSILON).floor() / scale,
        PxRound => (v * scale).round() / scale,
        PxCeil => (v * scale - EPSILON).ceil() / scale,
        PxCount => pixels(v, scale),
        _ => return Value::Null,
    })
}

fn pixel(f: Builtin, args: &[Value]) -> Value {
    let null = Value::Null;
    pixel_number(f, args.first().unwrap_or(&null), args.last().unwrap_or(&null))
}

pub fn call(f: Builtin, args: &[Value]) -> Value {
    use Builtin::*;
    let null = Value::Null;
    let a0 = args.first().unwrap_or(&null);
    let a1 = args.get(1).unwrap_or(&null);
    match f {
        PxFloor | PxRound | PxCeil | PxCount => pixel(f, args),
        Count => Value::Int(match a0 {
            Value::List(l) => l.len() as i64,
            Value::String(s) => text::count(s) as i64,
            Value::Record(r) => r.len() as i64,
            Value::LongList(l) => l.len.min(i64::MAX as u64) as i64,
            _ => 0,
        }),
        Utf16 => Value::Int(a0.text().encode_utf16().count() as i64),
        Str => match a0 {
            Value::String(s) if s.len() <= STRING_LIMIT => a0.clone(),
            Value::String(_) => Value::Null,
            other => text::scratch(|out| {
                other.write_text(out);
                if out.len() <= STRING_LIMIT { Value::string(out) } else { Value::Null }
            }),
        },
        SplitWhitespace | EmojiStripSkinTone | EmojiWithSkinTone | EmojiNormalize => strings::unicode(f, a0, a1),
        Capitalize => strings::capitalize(&a0.as_text()),
        PercentEncode => strings::percent(&a0.as_text(), a1),
        Entries => strings::entries(a0),
        Codepoints => {
            let Some(s) = a0.as_str().filter(|s| s.len() <= STRING_LIMIT) else { return Value::Null };
            let mut values = Vec::new();
            for ch in s.chars() {
                if values.len() == COLLECTION_LIMIT {
                    return Value::Null;
                }
                values.push(Value::Int(ch as i64));
            }
            Value::list(values)
        }
        FromCodepoints => {
            let Some(values) = a0.as_list().filter(|v| v.len() <= COLLECTION_LIMIT) else { return Value::Null };
            let mut result = String::with_capacity(values.len());
            for item in values {
                let code = match item {
                    Value::Int(i) => Some(*i),
                    Value::Double(d) => loom_numbers::exact(*d),
                    _ => None,
                };
                let Some(scalar) = code.and_then(|i| u32::try_from(i).ok()).and_then(char::from_u32) else {
                    return Value::Null;
                };
                result.push(scalar);
            }
            string(result)
        }
        Upper | Lower => {
            let t = a0.as_text();
            if t.is_ascii() && t.len() <= STRING_LIMIT {
                let stays = |b: u8| if f == Upper { !b.is_ascii_lowercase() } else { !b.is_ascii_uppercase() };
                if matches!(a0, Value::String(_)) && t.bytes().all(stays) {
                    return a0.clone();
                }
                let mut out: Rc<str> = Rc::from(&*t);
                if let Some(text) = Rc::get_mut(&mut out) {
                    if f == Upper {
                        text.make_ascii_uppercase();
                    } else {
                        text.make_ascii_lowercase();
                    }
                }
                Value::String(out)
            } else if f == Upper {
                string(upper(&t))
            } else {
                string(lower(&t))
            }
        }
        Min | Max => {
            let items = if args.len() == 1 { a0.as_list().unwrap_or_default() } else { args };
            items
                .iter()
                .filter(|v| !v.is_null())
                .reduce(|best, v| {
                    let take = if matches!(f, Min) { ordered(v, best).is_lt() } else { ordered(best, v).is_lt() };
                    if take { v } else { best }
                })
                .cloned()
                .unwrap_or_default()
        }
        Abs => loom_numbers::abs(a0.as_number()).into(),
        Round => loom_numbers::round(a0.as_number()).into(),
        Floor => loom_numbers::floor(a0.as_number()).into(),
        Ceil => loom_numbers::ceil(a0.as_number()).into(),
        Fixed => {
            let digits = a1.as_int().unwrap_or(0).clamp(0, 10) as usize;
            match a0 {
                Value::Int(n) if digits > 0 => Value::string(&format!("{n}.{:0<digits$}", "")),
                Value::Int(n) => Value::string(&n.to_string()),
                _ => Value::string(&fixed(a0.as_double().unwrap_or(0.0), digits)),
            }
        }
        Contains => Value::Bool(match a0 {
            Value::List(l) => l.iter().any(|v| equal(v, a1)),
            Value::String(s) => {
                let part = a1.as_text();
                standard::has_part(s, &part)
            }
            Value::Record(r) => r.get(&a1.as_text()).is_some(),
            _ => false,
        }),
        Join => {
            let separator = if args.len() > 1 { a1.as_text() } else { Cow::Borrowed(", ") };
            text::scratch(|out| {
                for (i, v) in a0.as_list().unwrap_or(&[]).iter().enumerate() {
                    let t = v.as_text();
                    let added = t.len() + if i > 0 { separator.len() } else { 0 };
                    if out.len() + added > STRING_LIMIT {
                        return Value::Null;
                    }
                    if i > 0 {
                        out.push_str(&separator);
                    }
                    out.push_str(&t);
                }
                Value::string(out)
            })
        }
        L10n => {
            let format = a0.text();
            if args.len() <= 1 {
                return string(format);
            }
            let values: Vec<String> = args[1..].iter().map(Value::text).collect();
            fill(&format, &values).map(|s| Value::string(&s)).unwrap_or_default()
        }
        Plural => {
            let n = a0.as_int().unwrap_or(0);
            let forms = &args[args.len().min(1)..];
            if forms.is_empty() {
                return Value::Null;
            }
            let n10 = n.unsigned_abs() % 10;
            let n100 = n.unsigned_abs() % 100;
            let index = if forms.len() >= 3 {
                if n10 == 1 && n100 != 11 {
                    0
                } else if (2..=4).contains(&n10) && !(12..=14).contains(&n100) {
                    1
                } else {
                    2
                }
            } else if n.unsigned_abs() == 1 {
                0
            } else {
                forms.len() - 1
            };
            let form = forms[index].text();
            if form.len() > STRING_LIMIT {
                return Value::Null;
            }
            let number = n.to_string();
            let marks = form.bytes().filter(|&b| b == b'#').count();
            if marks * (number.len() - 1) > STRING_LIMIT - form.len() {
                return Value::Null;
            }
            Value::string(&form.replace('#', &number))
        }
        Range => {
            let lo = if args.len() > 1 { a0.as_int().unwrap_or(0) } else { 0 };
            let hi = if args.len() > 1 { a1.as_int().unwrap_or(0) } else { a0.as_int().unwrap_or(0) };
            if hi <= lo {
                return Value::list(Vec::new());
            }
            let n = match hi.checked_sub(lo) {
                Some(span) => (span as usize).min(COLLECTION_LIMIT),
                None => COLLECTION_LIMIT,
            };
            Value::list((0..n as i64).map(|i| Value::Int(lo + i)).collect())
        }
        First => a0.as_list().and_then(|l| l.first().cloned()).unwrap_or_default(),
        Last => a0.as_list().and_then(|l| l.last().cloned()).unwrap_or_default(),
        Sum => sum(args, a0, a1),
        Sort => sort(args, a0, a1),
        Reverse => match a0 {
            Value::String(s) => string(clusters(s).into_iter().rev().collect()),
            _ => Value::list(a0.as_list().unwrap_or(&[]).iter().rev().cloned().collect()),
        },
        Slice => {
            let Some(l) = a0.as_list() else { return Value::Null };
            let from = a1.as_int().unwrap_or(0).clamp(0, l.len() as i64) as usize;
            let to = if args.len() > 2 {
                args[2].as_int().unwrap_or(l.len() as i64).min(l.len() as i64).max(from as i64) as usize
            } else {
                l.len()
            };
            Value::list(l[from..to].to_vec())
        }
        FilterEq => {
            let Some(l) = a0.as_list() else { return a0.clone() };
            if args.len() < 3 {
                return a0.clone();
            }
            let name = a1.text();
            Value::list(l.iter().filter(|v| equal(&field(v, &name), &args[2])).cloned().collect())
        }
        Keys => match a0 {
            Value::Record(r) => Value::list(r.shape().keys().iter().map(|k| Value::String(k.clone())).collect()),
            _ => Value::list(Vec::new()),
        },
        Trim => {
            let t = a0.as_text();
            let trimmed = t.trim_matches(char::is_whitespace);
            if trimmed.len() > STRING_LIMIT {
                Value::Null
            } else if trimmed.len() == t.len() && matches!(a0, Value::String(_)) {
                a0.clone()
            } else {
                Value::string(trimmed)
            }
        }
        IsEmpty => Value::Bool(!a0.is_truthy()),
        Hex => Value::string(&hex(a0.as_int().unwrap_or(0))),
        Compact => {
            let n = a0.as_double().unwrap_or(0.0);
            let magnitude = n.abs();
            if magnitude >= 999_950_000.0 {
                Value::string(&format!("{}B", fixed(n / 1_000_000_000.0, 1)))
            } else if magnitude >= 999_950.0 {
                Value::string(&format!("{}M", fixed(n / 1_000_000.0, 1)))
            } else if magnitude >= 10_000.0 {
                Value::string(&format!("{}K", fixed(n / 1000.0, 1)))
            } else {
                Value::string(&Value::Double(n).text())
            }
        }
        Substring => {
            let text = a0.as_text();
            let from = a1.as_int().unwrap_or(0).max(0) as usize;
            if text::simple(&text) {
                let n = text.len();
                if from > n {
                    return Value::string("");
                }
                let end = match args.get(2).and_then(Value::as_int) {
                    Some(to) => (from + (to.max(from as i64) - from as i64) as usize).min(n),
                    None => n,
                };
                if from == 0 && end == n && matches!(a0, Value::String(_)) {
                    return a0.clone();
                }
                return Value::string(&text[from..end]);
            }
            let parts = clusters(&text);
            if from > parts.len() {
                return Value::string("");
            }
            let end = match args.get(2).and_then(Value::as_int) {
                Some(to) => {
                    let length = (to.max(from as i64) - from as i64) as usize;
                    (from + length).min(parts.len())
                }
                None => parts.len(),
            };
            Value::string(&parts[from..end].concat())
        }
        PadStart | PadEnd => {
            let s = a0.as_text();
            let pad = if args.len() > 2 { args[2].as_text() } else { Cow::Borrowed(" ") };
            let width = a1.as_int().unwrap_or(0).clamp(0, STRING_LIMIT as i64) as usize;
            let count = text::count(&s);
            if width <= count || pad.is_empty() {
                return if matches!(a0, Value::String(_)) { a0.clone() } else { Value::string(&s) };
            }
            let missing = width - count;
            if text::simple(&pad) {
                let repetitions = missing / pad.len();
                let tail = &pad[..missing % pad.len()];
                if repetitions > STRING_LIMIT / pad.len()
                    || repetitions * pad.len() + tail.len() + s.len() > STRING_LIMIT
                {
                    return Value::Null;
                }
                return text::scratch(|out| {
                    if f == PadEnd {
                        out.push_str(&s);
                    }
                    for _ in 0..repetitions {
                        out.push_str(&pad);
                    }
                    out.push_str(tail);
                    if f == PadStart {
                        out.push_str(&s);
                    }
                    Value::string(out)
                });
            }
            let pad_parts = clusters(&pad);
            let repetitions = missing / pad_parts.len();
            let tail: String = pad_parts[..missing % pad_parts.len()].concat();
            if repetitions > STRING_LIMIT / pad.len() || repetitions * pad.len() + tail.len() + s.len() > STRING_LIMIT {
                return Value::Null;
            }
            let filler = pad.repeat(repetitions) + &tail;
            Value::string(&if f == PadStart { filler + &s } else { s.into_owned() + &filler })
        }
        Sin => loom_numbers::sin(a0.as_number()).into(),
        Cos => loom_numbers::cos(a0.as_number()).into(),
        Tan => loom_numbers::tan(a0.as_number()).into(),
        Atan2 => loom_numbers::atan2(a0.as_number(), a1.as_number()).into(),
        Sqrt => loom_numbers::sqrt(a0.as_number()).into(),
        Pow => loom_numbers::pow(a0.as_number(), a1.as_number()).into(),
        Random => {
            let mut z = (a0.as_int().unwrap_or(0) as u64).wrapping_add(0x9E37_79B9_7F4A_7C15);
            z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
            z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
            z ^= z >> 31;
            let unit = (z >> 11) as f64 / (1u64 << 53) as f64;
            if args.len() > 1
                && let Some(n) = a1.as_int()
                && n > 0
            {
                return Value::Int((unit * n as f64) as i64);
            }
            Value::Double(unit)
        }
        Color => color(args),
        Luma => luma(a0).map(Value::Double).unwrap_or_default(),
        Oklch | OklchToRGB => {
            let Some(color) = components(a0) else { return Value::Null };
            let result = if f == Oklch {
                oklch(color)
            } else {
                let steps = args.get(1).map_or(Some(40), Value::as_int).unwrap_or(-1).min(64);
                let factor = args.get(2).map_or(Some(0.95), Value::as_double).unwrap_or(-1.0);
                if steps < 0 || !(factor > 0.0 && factor < 1.0) {
                    return Value::Null;
                }
                oklch_rgb(color, steps, factor)
            };
            Value::list(result.into_iter().map(Value::Double).collect())
        }
        Darker | Lighter | Mix | MixColors => {
            let Some(c) = color_operation(f, args) else {
                return Value::Null;
            };
            let text = c.string();
            if text.len() <= if f == MixColors { 160 } else { ColorRef::MAX_LENGTH } {
                Value::string(&text)
            } else {
                Value::Null
            }
        }
        Hsl => {
            if args.len() < 3 {
                return Value::Null;
            }
            let n: Vec<f64> = args.iter().map(|v| v.as_double().unwrap_or(0.0)).collect();
            let alpha = if n.len() > 3 { n[3] } else { 1.0 };
            Value::string(&ColorRef::Rgba(ColorRef::hsl(n[0], n[1], n[2], alpha)).string())
        }
        _ => standard::call(f, args),
    }
}

fn color(args: &[Value]) -> Value {
    let parse = |s: &str| if s == "clear" { Some(ColorRef::Rgba(0)) } else { ColorRef::parse(s) };
    let Some(mut c) = args.first().and_then(Value::as_str).and_then(parse) else { return Value::Null };
    let mut rest = &args[1..];
    if let Some(Value::String(second)) = rest.first() {
        let Some(dark) = parse(second) else { return Value::Null };
        let light = if let ColorRef::Themed(l, _) = c { *l } else { c };
        let dark = if let ColorRef::Themed(_, d) = dark { *d } else { dark };
        c = ColorRef::Themed(Box::new(light), Box::new(dark));
        rest = &rest[1..];
    }
    if let Some(list) = rest.first().and_then(Value::as_list) {
        let Some(color) = list.first().and_then(Value::as_double).and_then(|alpha| ColorRef::with_alpha(c, alpha))
        else {
            return Value::Null;
        };
        c = color;
    } else if let Some(o) = rest.first().and_then(Value::as_double) {
        c = ColorRef::with_opacity(c, o);
    }
    let s = c.string();
    if s.len() <= ColorRef::MAX_LENGTH { Value::string(&s) } else { Value::Null }
}

fn sum(args: &[Value], a0: &Value, a1: &Value) -> Value {
    if args.len() > 1 {
        let entries = strings::entries(a0);
        let name = a1.text();
        let fields = entries.as_list().unwrap_or(&[]).iter().map(|v| field(v, &name));
        return fields.fold(Value::Int(0), |total, value| binary(BinaryOp::Add, &total, &value));
    }
    let Some(list) = a0.as_list() else { return Value::Int(0) };
    let mut total: i64 = 0;
    for (index, item) in list.iter().enumerate() {
        if let Value::Int(integer) = item
            && let Some(next) = total.checked_add(*integer)
        {
            total = next;
            continue;
        }
        let mut result = binary(BinaryOp::Add, &Value::Int(total), item);
        let mut next = index + 1;
        if let Value::Double(mut running) = result {
            while next < list.len() {
                match &list[next] {
                    Value::Double(number) => running += number,
                    Value::Int(integer) => running += *integer as f64,
                    _ => break,
                }
                next += 1;
            }
            result = Value::Double(running);
        }
        for value in &list[next..] {
            result = binary(BinaryOp::Add, &result, value);
        }
        return result;
    }
    Value::Int(total)
}

fn sort(args: &[Value], a0: &Value, a1: &Value) -> Value {
    let Some(l) = a0.as_list() else { return Value::Null };
    let by_keys = |keys: &[Value]| {
        let places = sorted_places(keys, |a, b| sort_order(&keys[a], &keys[b]).is_lt());
        Value::list(places.into_iter().map(|i| l[i].clone()).collect())
    };
    if args.len() <= 1 {
        if !vm::has_total_order(l) {
            return by_keys(l);
        }
        let mut out = l.to_vec();
        out.sort_by(sort_order);
        return Value::list(out);
    }
    let name = a1.text();
    if (name == "upper" || name == "lower") && l.iter().any(|v| v.as_str().is_some()) {
        let plain = l.iter().all(|v| match v {
            Value::String(t) => t.len() <= STRING_LIMIT && t.len() == t.encode_utf16().count(),
            _ => false,
        });
        if plain {
            let upper_case = name == "upper";
            let mut out = l.to_vec();
            out.sort_by(|a, b| match (a, b) {
                (Value::String(x), Value::String(y)) => {
                    if precedes_ascii(x, y, upper_case) {
                        std::cmp::Ordering::Less
                    } else if precedes_ascii(y, x, upper_case) {
                        std::cmp::Ordering::Greater
                    } else {
                        std::cmp::Ordering::Equal
                    }
                }
                _ => std::cmp::Ordering::Equal,
            });
            return Value::list(out);
        }
    }
    let keys: Vec<Value> = l.iter().map(|v| field(v, &name)).collect();
    by_keys(&keys)
}

fn components(value: &Value) -> Option<[f64; 3]> {
    let [a, b, c] = value.as_list()? else { return None };
    Some([a.as_finite_double()?, b.as_finite_double()?, c.as_finite_double()?])
}

fn luma(value: &Value) -> Option<f64> {
    let [r, g, b] = if let Some(rgb) = components(value) {
        rgb.map(|c| c.clamp(0.0, 1.0))
    } else {
        let crate::ColorRef::Rgba(c) = color_operand(value)? else { return None };
        [24, 16, 8].map(|shift| f64::from((c >> shift) & 255u32) / 255.0)
    };
    Some(0.2126 * r + 0.7152 * g + 0.0722 * b)
}

fn oklch(rgb: [f64; 3]) -> [f64; 3] {
    let [r, g, b] = rgb.map(|v| {
        let c = v.clamp(0.0, 1.0);
        if c <= 0.04045 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) }
    });
    let l = (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b).cbrt();
    let m = (0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b).cbrt();
    let s = (0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b).cbrt();
    let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
    let b = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;
    [0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s, (a * a + b * b).sqrt(), b.atan2(a)]
}

fn oklch_rgb([lightness, mut chroma, hue]: [f64; 3], steps: i64, factor: f64) -> [f64; 3] {
    let linear = |chroma: f64| {
        let a = chroma * hue.cos();
        let b = chroma * hue.sin();
        let l = lightness + 0.3963377774 * a + 0.2158037573 * b;
        let m = lightness - 0.1055613458 * a - 0.0638541728 * b;
        let s = lightness - 0.0894841775 * a - 1.2914855480 * b;
        let (l, m, s) = (l * l * l, m * m * m, s * s * s);
        [
            4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s,
        ]
    };
    let mut rgb = linear(chroma);
    for _ in 0..steps {
        if !rgb.iter().any(|&c| c < -0.001 || c > 1.001) {
            break;
        }
        chroma *= factor;
        rgb = linear(chroma);
    }
    rgb.map(|v| {
        let y = v.clamp(0.0, 1.0);
        if y <= 0.0031308 { 12.92 * y } else { 1.055 * y.powf(1.0 / 2.4) - 0.055 }
    })
}

fn color_operand(value: &Value) -> Option<ColorRef> {
    match value.as_str()? {
        "clear" | "none" => Some(ColorRef::Rgba(0)),
        name => ColorRef::parse(name),
    }
}

fn color_operation(f: Builtin, args: &[Value]) -> Option<ColorRef> {
    use crate::color::BlendMode;
    let operand = |at: usize| color_operand(args.get(at)?);
    let a = operand(0)?;
    match f {
        Builtin::Darker | Builtin::Lighter => {
            let t = args.get(1).map_or(Some(0.15), Value::as_double)?;
            a.shaded(if f == Builtin::Darker { 1. - t } else { 1. + t })
        }
        Builtin::Mix => {
            a.blend(operand(1)?, args.get(2).map_or(Some(0.5), Value::as_double)?, BlendMode::Premultiplied)
        }
        Builtin::MixColors if matches!(args.len(), 3 | 4) => {
            let mode = if args.get(3).and_then(Value::as_str) == Some("hsb") { BlendMode::Hsb } else { BlendMode::Rgb };
            a.blend(operand(1)?, args[2].as_double()?, mode)
        }
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::Record;
    use Builtin::*;
    use Value::{Double, Int, Null};

    fn s(text: &str) -> Value {
        Value::string(text)
    }

    fn list(items: &[Value]) -> Value {
        Value::list(items.to_vec())
    }

    fn record(pairs: &[(&str, Value)]) -> Value {
        Value::Record(Record::from_pairs(pairs.iter().map(|(key, value)| (Rc::from(*key), value.clone()))))
    }

    #[test]
    fn answers_are_those_of_swift() {
        let texts = |items: &[&str]| list(&items.iter().map(|text| s(text)).collect::<Vec<_>>());
        let nan = Double(f64::NAN);
        for (f, args, expected) in [
            (Str, vec![Double(2e15)], s("2000000000000000")),
            (Join, vec![list(&[Double(1e15), Double(9.2e18)]), s(" ")], s("1000000000000000 9.2e+18")),
            (Fixed, vec![Int((1 << 53) + 1), Int(2)], s("9007199254740993.00")),
            (Fixed, vec![Int(i64::MIN)], s("-9223372036854775808")),
            (Compact, vec![Int(999_949)], s("999.9K")),
            (Compact, vec![Int(999_950)], s("1.0M")),
            (Compact, vec![Int(-999_950_000)], s("-1.0B")),
            (Plural, vec![Int(-1), s("# day"), s("# days")], s("-1 day")),
            (Plural, vec![Int(-2), s("# day"), s("# days")], s("-2 days")),
            (Sum, vec![record(&[("a", Int(2)), ("b", Double(0.5))]), s("value")], Double(2.5)),
            (Sum, vec![record(&[("a", Int(2))]), s("a")], Null),
            (Sum, vec![Null, s("a")], Int(0)),
            (ParseInt, vec![Double(9.2e18)], Int(9_200_000_000_000_000_000)),
            (ParseInt, vec![Double(-9223372036854775808.0)], Int(i64::MIN)),
            (ParseInt, vec![Double(9223372036854775808.0)], Null),
            (Capitalize, vec![s("ǆep ǅEP ſtraße ﬁn")], s("ǅep ǅep Straße Fin")),
            (Capitalize, vec![s("თბილისი ᾳδω ⓐb ⅳc 🄰b ŉa")], s("თბილისი ᾼδω ⓐB ⅳC 🄰B ʼNa")),
            (Capitalize, vec![s("co\u{ad}op a^b a-b обʼєкт")], s("Co\u{ad}op A^b A-B Обʼєкт")),
            (Capitalize, vec![s(&"ŉ ".repeat(STRING_LIMIT / 3))], Null),
            (Min, vec![s("e\u{301}"), s("\u{e9}")], s("e\u{301}")),
            (Max, vec![s("f"), s("e\u{301}")], s("e\u{301}")),
            (Contains, vec![texts(&["e\u{301}"]), s("\u{e9}")], Value::Bool(true)),
            (Contains, vec![list(&[list(&[Int(1)])]), list(&[Double(1.0)])], Value::Bool(false)),
            (Contains, vec![s("cafe\u{301} \u{212a}"), s("\u{e9} K")], Value::Bool(true)),
            (Contains, vec![s("cafe\u{301}"), s("e")], Value::Bool(false)),
            (Contains, vec![s("a\r\nb"), s("\n")], Value::Bool(false)),
            (Contains, vec![s("\u{1100}\u{1161}\u{11a8}"), s("\u{1100}\u{1161}")], Value::Bool(false)),
            (Contains, vec![s("\u{304b}\u{3099}"), s("\u{304b}")], Value::Bool(false)),
            (Contains, vec![s("\u{304b}\u{3099}"), s("\u{304c}")], Value::Bool(true)),
            (StartsWith, vec![s("e\u{301}x"), s("\u{e9}")], Value::Bool(true)),
            (EndsWith, vec![s("xe\u{301}"), s("\u{e9}")], Value::Bool(true)),
            (EndsWith, vec![s("xe\u{301}"), s("\u{301}")], Value::Bool(false)),
            (IndexOf, vec![s("cafe\u{301} e\u{301}"), s("\u{e9}"), Int(4)], Int(5)),
            (Unique, vec![texts(&["\u{e9}", "e", "e\u{301}"])], texts(&["\u{e9}", "e"])),
            (Unique, vec![list(&[Int(1), Double(1.0), list(&[Int(1)]), list(&[Double(1.0)])])], {
                list(&[Int(1), list(&[Int(1)]), list(&[Double(1.0)])])
            }),
            (Keys, vec![record(&[("e\u{301}x", Int(1)), ("\u{e9}", Int(2)), ("a", Int(3))])], {
                texts(&["a", "\u{e9}", "e\u{301}x"])
            }),
            (Contains, vec![record(&[("\u{e9}", Int(2))]), s("e\u{301}")], Value::Bool(true)),
            (Sort, vec![list(&[Int(3), s("a"), Int(1), Null, Int(2)])], list(&[Int(3), s("a"), Int(1), Int(2), Null])),
            (Sort, vec![list(&[Int(3), Double(0.5), Null, Int(-1)])], list(&[Int(-1), Double(0.5), Int(3), Null])),
            (Sort, vec![list(&[Int(2), list(&[]), Int(1)])], list(&[Int(2), list(&[]), Int(1)])),
        ] {
            assert_eq!(call(f, &args), expected, "{f:?} {args:?}");
        }
        assert!(matches!(call(Sort, &[list(&[Int(2), nan, Int(1)])]).as_list(), Some([Int(2), Double(_), Int(1)])));
    }

    #[test]
    fn texts_that_swift_orders_in_a_circle_are_sorted() {
        let circle = ["\u{3b1}", "\u{3b1}\u{301}x\u{344}", "\u{3ad}"];
        for (a, b) in [(0, 1), (1, 2), (2, 0)] {
            assert!(loom_strings::less(circle[a], circle[b]));
        }
        let texts: Vec<Value> = (0..300).map(|i| s(circle[i * i % 7 % 3])).collect();
        assert!(!vm::has_total_order(&texts));
        let sorted = call(Sort, &[list(&texts)]);
        for text in circle {
            let count = |items: &[Value]| items.iter().filter(|item| item.as_str() == Some(text)).count();
            assert_eq!(count(sorted.as_list().unwrap()), count(&texts));
        }
    }

    #[test]
    fn one_key_in_two_spellings_keeps_the_first_spelling_and_the_last_value() {
        let Value::Record(mut found) = record(&[("\u{e9}", Int(1)), ("a", Int(2)), ("e\u{301}", Int(3))]) else {
            unreachable!()
        };
        assert_eq!(found.shape().keys().iter().map(|key| &**key).collect::<Vec<_>>(), ["a", "\u{e9}"]);
        assert_eq!(found.get("e\u{301}"), Some(&Int(3)));
        found.set("e\u{301}", Int(4));
        assert_eq!((found.len(), found.get("\u{e9}")), (2, Some(&Int(4))));
    }
}
