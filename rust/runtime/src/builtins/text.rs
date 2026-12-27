use super::numeric::exact_int;
use crate::binary::Constants;
use crate::letters;
use crate::model::Value::{self, *};
use crate::values::{Arena, COLLECTION_LIMIT, Error, Result, STRING_BYTES, Values};
use std::borrow::Cow;

pub(super) fn text(v: Values<'_>, value: Value) -> Result<Cow<'_, str>> {
    Ok(match value {
        Null => Cow::Borrowed(""),
        Bool(flag) => Cow::Borrowed(if flag { "true" } else { "false" }),
        String(id) => Cow::Borrowed(v.string(id)?),
        Spans(id) => Cow::Borrowed(v.string(v.spans(id)?.text)?),
        _ => Cow::Owned(v.text(value)?),
    })
}

pub(crate) fn utf16_count(text: &str) -> usize {
    if text.is_ascii() {
        return text.len();
    }
    let (chunks, tail) = text.as_bytes().as_chunks::<64>();
    let width = |&byte: &u8| u8::from((byte as i8) >= -64) + u8::from(byte >= 240);
    chunks
        .iter()
        .map(|bytes| usize::from(bytes.iter().map(width).sum::<u8>()))
        .sum::<usize>()
        + usize::from(tail.iter().map(width).sum::<u8>())
}

const GRAPHEMES: Error = Error::Unsupported("Swift grapheme boundaries");

fn plain(text: &str) -> Result<()> {
    if text.is_ascii() {
        Ok(())
    } else {
        Err(GRAPHEMES)
    }
}

fn boundaries(text: &str) -> impl Iterator<Item = usize> + '_ {
    (0..=text.len())
        .filter(|&i| i == 0 || i == text.len() || &text.as_bytes()[i - 1..=i] != b"\r\n")
}

fn offset(text: &str, count: usize) -> usize {
    if text.as_bytes().contains(&b'\r') {
        boundaries(text).nth(count).unwrap_or(text.len())
    } else {
        count.min(text.len())
    }
}

fn cluster_boundary(bytes: &[u8], i: usize) -> bool {
    i == 0 || i == bytes.len() || &bytes[i - 1..=i] != b"\r\n"
}

pub(super) fn find(text: &str, needle: &str, start: usize) -> Result<i64> {
    if needle.is_empty() && start == 0 {
        return Ok(0);
    }
    if let Some(place) = letters::find(text, needle, start) {
        return Ok(place);
    }
    plain(text)?;
    plain(needle)?;
    let count = text.len() - text.matches("\r\n").count();
    if start > count {
        return Ok(-1);
    }
    if needle.is_empty() {
        return Ok(start as i64);
    }
    let byte = offset(text, start);
    if !text.as_bytes().contains(&b'\r') {
        return Ok(text[byte..].find(needle).map_or(-1, |i| (byte + i) as i64));
    }
    let haystack = text.as_bytes();
    let pat = needle.as_bytes();
    let mut failure = vec![0; pat.len()];
    let mut matched = 0;
    for i in 1..pat.len() {
        while matched > 0 && pat[i] != pat[matched] {
            matched = failure[matched - 1]
        }
        if pat[i] == pat[matched] {
            matched += 1
        }
        failure[i] = matched;
    }
    matched = 0;
    for (i, &b) in haystack.iter().enumerate().skip(byte) {
        while matched > 0 && b != pat[matched] {
            matched = failure[matched - 1]
        }
        if b == pat[matched] {
            matched += 1
        }
        if matched == pat.len() {
            let begin = i + 1 - matched;
            if cluster_boundary(haystack, begin) && cluster_boundary(haystack, i + 1) {
                return Ok((begin - text[..begin].matches("\r\n").count()) as i64);
            }
            matched = failure[matched - 1];
        }
    }
    Ok(-1)
}

pub(super) fn contains(text: &str, needle: &str) -> Result<bool> {
    match letters::contains(text, needle) {
        Some(found) => Ok(found),
        None => Ok(find(text, needle, 0)? >= 0),
    }
}

fn swift_cased(c: char) -> bool {
    let contains = |bounds: &[[u8; 4]]| {
        bounds.partition_point(|&edge| u32::from_le_bytes(edge) <= u32::from(c)) % 2 == 1
    };
    c.is_ascii()
        || contains(include_bytes!("cased.bin").as_chunks().0)
        || (cfg!(target_vendor = "apple")
            && contains(include_bytes!("cased-darwin.bin").as_chunks().0))
}

pub(crate) fn has_no_case(c: char) -> bool {
    matches!(c, '\0'..='\u{7f}' | '\u{600}'..='\u{109f}' | '\u{2e80}'..='\u{a63f}' | '\u{1f000}'..)
}

fn change_case<const UPPER: bool>(text: &str) -> Cow<'_, str> {
    let ascii = if UPPER {
        text.to_ascii_uppercase()
    } else {
        text.to_ascii_lowercase()
    };
    let bytes = text.as_bytes();
    let mut result = std::string::String::new();
    let (mut copied, mut at) = (0, 0);
    while let Some(&byte) = bytes.get(at) {
        if byte < 0x80 {
            let word = bytes[at..]
                .first_chunk()
                .map_or(!0, |word| u64::from_le_bytes(*word));
            at += ((word & 0x8080_8080_8080_8080).trailing_zeros() / 8).max(1) as usize;
            continue;
        }
        let start = at;
        let Some(c) = text[start..].chars().next() else {
            break;
        };
        at += c.len_utf8();
        let changed = match c {
            c if has_no_case(c) => continue,
            '\u{430}'..='\u{45f}' if !UPPER => continue,
            '\u{400}'..='\u{42f}' if UPPER => continue,
            '\u{410}'..='\u{42f}' => char::from_u32(c as u32 + 32),
            '\u{430}'..='\u{44f}' => char::from_u32(c as u32 - 32),
            _ => None,
        };
        let mut letters = [changed, None, None];
        if changed.is_none() {
            let (mut upper, mut lower) = (c.to_uppercase(), c.to_lowercase());
            letters = std::array::from_fn(|_| if UPPER { upper.next() } else { lower.next() });
            if letters == [Some(c), None, None] || !swift_cased(c) {
                continue;
            }
        }
        if copied == 0 {
            result.reserve(text.len());
        }
        result.push_str(&ascii[copied..start]);
        result.extend(letters.into_iter().flatten());
        copied = at;
    }
    if copied > 0 {
        result.push_str(&ascii[copied..]);
        Cow::Owned(result)
    } else if ascii == text {
        Cow::Borrowed(text)
    } else {
        Cow::Owned(ascii)
    }
}

pub(super) fn transform(op: u8, source: &str) -> Result<Cow<'_, str>> {
    Ok(match op {
        2 | 3 if source.is_ascii() => {
            if op == 2 && source.bytes().any(|b| b.is_ascii_lowercase()) {
                Cow::Owned(source.to_ascii_uppercase())
            } else if op == 3 && source.bytes().any(|b| b.is_ascii_uppercase()) {
                Cow::Owned(source.to_ascii_lowercase())
            } else {
                Cow::Borrowed(source)
            }
        }
        2 => change_case::<true>(source),
        3 => change_case::<false>(source),
        24 => Cow::Borrowed(if source.is_ascii() {
            source.trim_matches(|c| matches!(c, ' ' | '\t'..='\r'))
        } else {
            letters::trimmed(source).ok_or(GRAPHEMES)?
        }),
        _ => return Err(Error::Builtin(op)),
    })
}
pub(super) fn call(
    constants: &Constants<'_>,
    arena: &mut Arena,
    op: u8,
    args: &[Value],
) -> Result<Value> {
    let v = Values { constants, arena };
    let a = args.first().copied().unwrap_or(Null);
    let b = args.get(1).copied().unwrap_or(Null);
    let c = args.get(2).copied().unwrap_or(Null);
    if op == 98 {
        let List(range) = a else { return Ok(Null) };
        let items = v.list(range)?;
        if items.len() > COLLECTION_LIMIT {
            return Ok(Null);
        }
        let mut out = std::string::String::with_capacity(items.len());
        for &item in items {
            let Some(scalar) = exact_int(item)
                .and_then(|i| u32::try_from(i).ok())
                .and_then(char::from_u32)
            else {
                return Ok(Null);
            };
            out.push(scalar);
        }
        return arena.string(out);
    }
    if (44..=47).contains(&op) || (96..=101).contains(&op) {
        if !matches!(a, String(_)) {
            return Ok(Null);
        }
    }
    let source = text(v, a)?;
    if matches!(op, 2 | 3 | 24) {
        let result = transform(op, &source)?;
        if matches!(a, String(_))
            && matches!(result, Cow::Borrowed(_))
            && result.len() == source.len()
        {
            return Ok(a);
        }
        return arena.string(result.into_owned());
    }
    if source.len() > STRING_BYTES {
        return Ok(Null);
    }
    let result = match op {
        20 => {
            if source.len() <= 1 || source == "\r\n" {
                return Ok(a);
            }
            plain(&source)?;
            let mut out = std::string::String::with_capacity(source.len());
            let mut end = source.len();
            while end > 0 {
                let start = if source[..end].ends_with("\r\n") {
                    end - 2
                } else {
                    end - 1
                };
                out.push_str(&source[start..end]);
                end = start;
            }
            out
        }
        31 => {
            let from = v.integer(b).unwrap_or(0).max(0) as usize;
            let through = v.integer(c).map(|n| n.max(0) as usize);
            let bytes = source.as_bytes();
            let (start, end) = if let Some(end) = through
                && end <= bytes.len()
                && from <= end
                && bytes[..(end + 1).min(bytes.len())].is_ascii()
                && !bytes[..end].contains(&b'\r')
            {
                (from, end)
            } else if !source.is_ascii() {
                let slice = letters::slice(&source, from, through).ok_or(GRAPHEMES)?;
                if slice.len() == source.len() && matches!(a, String(_)) {
                    return Ok(a);
                }
                return arena.string(slice.to_owned());
            } else {
                let start = offset(&source, from);
                (
                    start,
                    through
                        .map_or(source.len(), |n| offset(&source, n))
                        .max(start),
                )
            };
            if start == 0 && end == source.len() && matches!(a, String(_)) {
                return Ok(a);
            }
            let slice = &source[start..end];
            let mut short = [0; 32];
            if let Some(dest) = short.get_mut(..slice.len()) {
                dest.copy_from_slice(slice.as_bytes());
                return arena.push_text(std::str::from_utf8(dest).unwrap());
            }
            slice.to_owned()
        }
        32 | 33 => {
            let pad = if args.len() > 2 {
                text(v, c)?
            } else {
                Cow::Borrowed(" ")
            };
            plain(&source)?;
            plain(&pad)?;
            let width = v.integer(b).unwrap_or(0).clamp(0, STRING_BYTES as i64) as usize;
            let count = source.len() - source.matches("\r\n").count();
            if width <= count || pad.is_empty() {
                if matches!(a, String(_)) {
                    return Ok(a);
                }
                source.into_owned()
            } else {
                let period = pad.len() - pad.matches("\r\n").count();
                let repeats = (width - count) / period;
                let tail = offset(&pad, (width - count) % period);
                let size = source.len() + tail + repeats * pad.len();
                if size > STRING_BYTES {
                    return Ok(Null);
                }
                let mut out = std::string::String::with_capacity(size);
                if op == 33 {
                    out.push_str(&source)
                }
                for _ in 0..repeats {
                    out.push_str(&pad)
                }
                out.push_str(&pad[..tail]);
                if op == 32 {
                    out.push_str(&source)
                }
                out
            }
        }
        44 | 96 => {
            let parts: Vec<_> = if op == 44 {
                let String(id) = b else { return Ok(Null) };
                let separator = v.string(id)?;
                if separator.is_empty() || separator.len() > STRING_BYTES {
                    return Ok(Null);
                }
                source.split(separator).take(COLLECTION_LIMIT + 1).collect()
            } else {
                plain(&source)?;
                source
                    .split(|c| matches!(c, ' ' | '\t'..='\r'))
                    .filter(|s| !s.is_empty())
                    .take(COLLECTION_LIMIT + 1)
                    .collect()
            };
            if parts.len() > COLLECTION_LIMIT {
                return Ok(Null);
            }
            if parts.len() == 1 && parts[0].len() == source.len() {
                return arena.list(&[a]);
            }
            let strings: Vec<_> = parts.into_iter().map(str::to_owned).collect();
            let items = strings
                .into_iter()
                .map(|s| arena.string(s))
                .collect::<Result<Vec<_>>>()?;
            return arena.list(&items);
        }
        45 => {
            let (String(n), String(r)) = (b, c) else {
                return Ok(Null);
            };
            if args.len() != 3 {
                return Ok(Null);
            }
            let needle = v.string(n)?;
            let replacement = v.string(r)?;
            if needle.len() > STRING_BYTES || replacement.len() > STRING_BYTES {
                return Ok(Null);
            }
            if needle.is_empty() || replacement == needle {
                return Ok(a);
            }
            if needle.len() == 1 {
                let byte = needle.as_bytes()[0];
                if !source.as_bytes().contains(&byte) {
                    return Ok(a);
                }
                let count = source.bytes().filter(|&b| b == byte).count();
                let size = source.len() - count + count * replacement.len();
                if size > STRING_BYTES {
                    return Ok(Null);
                }
                let mut out = Vec::with_capacity(size);
                match replacement.as_bytes() {
                    [one, two] => {
                        for b in source.bytes() {
                            if b == byte {
                                out.push(*one);
                                out.push(*two);
                            } else {
                                out.push(b);
                            }
                        }
                    }
                    [one] => out.extend(source.bytes().map(|b| if b == byte { *one } else { b })),
                    [] => out.extend(source.bytes().filter(|&b| b != byte)),
                    bytes => {
                        for b in source.bytes() {
                            if b == byte {
                                out.extend_from_slice(bytes);
                            } else {
                                out.push(b);
                            }
                        }
                    }
                }
                return arena.string(
                    std::string::String::from_utf8(out).map_err(|_| Error::InvalidReference)?,
                );
            }
            if !source.contains(needle) {
                return Ok(a);
            }
            if replacement.len() > needle.len() {
                let extra = replacement.len() - needle.len();
                let capacity = (STRING_BYTES - source.len()) / extra;
                if capacity < source.len() / needle.len()
                    && source.matches(needle).nth(capacity).is_some()
                {
                    return Ok(Null);
                }
            }
            source.replace(needle, replacement)
        }
        74 => {
            let String(id) = b else { return Ok(Null) };
            return Ok(Int(find(
                &source,
                v.string(id)?,
                v.integer(c).unwrap_or(0).max(0) as usize,
            )?));
        }
        105 => match loom_strings::capitalized(&source) {
            Cow::Borrowed(_) if matches!(a, String(_)) => return Ok(a),
            capitalized if capitalized.len() > STRING_BYTES => return Ok(Null),
            capitalized => capitalized.into_owned(),
        },
        108 => {
            let mode = match b {
                Null => "path",
                String(id) => v.string(id)?,
                _ => return Ok(Null),
            };
            let Some(encoded) = loom_strings::percent_encoded(&source, mode) else {
                return Ok(Null);
            };
            if encoded.len() > STRING_BYTES {
                return Ok(Null);
            }
            if matches!(encoded, Cow::Borrowed(_)) && matches!(a, String(_)) {
                return Ok(a);
            }
            encoded.into_owned()
        }
        97 => {
            let items: Vec<_> = source
                .chars()
                .take(COLLECTION_LIMIT + 1)
                .map(|c| Int(c as i64))
                .collect();
            return arena.list(&items);
        }
        99 => {
            let removed = |c: char| matches!(c, '\u{fe0f}' | '\u{1f3fb}'..='\u{1f3ff}');
            if !source.contains(removed) {
                return Ok(a);
            }
            source.chars().filter(|&c| !removed(c)).collect()
        }
        100 => {
            let String(id) = b else { return Ok(Null) };
            let modifier = v.string(id)?;
            if modifier.is_empty() {
                return Ok(a);
            }
            let count = source.matches('\u{200d}').count();
            let added = count.max(1) * modifier.len();
            if added > STRING_BYTES - source.len() {
                return Ok(Null);
            }
            let mut out = std::string::String::with_capacity(source.len() + added);
            for c in source.chars() {
                if c == '\u{200d}' {
                    out.push_str(modifier)
                }
                out.push(c);
            }
            if count == 0 {
                out.push_str(modifier)
            }
            out
        }
        _ => return Err(Error::Builtin(op)),
    };
    arena.string(result)
}

#[cfg(test)]
mod tests {
    use super::{change_case, swift_cased};
    use std::borrow::Cow;

    #[test]
    fn every_letter_changes_its_case_like_before() {
        let slow = |text: &str, is_upper: bool| -> String {
            let change = |c: char| -> String {
                if is_upper {
                    c.to_uppercase().collect()
                } else {
                    c.to_lowercase().collect()
                }
            };
            text.chars()
                .map(|c| {
                    if swift_cased(c) {
                        change(c)
                    } else {
                        c.to_string()
                    }
                })
                .collect()
        };
        for c in '\0'..=char::MAX {
            for text in [format!("{c}"), format!("aB{c}é{c}ZÉ, maybe LATER{c}")] {
                let found = [change_case::<true>(&text), change_case::<false>(&text)];
                for (found, is_upper) in found.into_iter().zip([true, false]) {
                    assert_eq!(found, slow(&text, is_upper));
                    assert_eq!(matches!(found, Cow::Borrowed(_)), found == text);
                }
            }
        }
    }
}
