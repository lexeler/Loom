use crate::binary::Constants;
use crate::model::Value::{self, Null, String};
use crate::values::{Arena, Error, Result, STRING_BYTES, Values};

fn candidate(c: char) -> bool {
    matches!(c as u32, 0x23 | 0x2a | 0x30..=0x39 | 0xa9 | 0xae | 0x203c..=0x3299 | 0x1f000..)
}

pub(crate) fn normalize(
    c: &Constants<'_>,
    arena: &mut Arena,
    value: Value,
    facts: Option<&[u8]>,
) -> Result<Value> {
    let String(id) = value else { return Ok(Null) };
    let source = Values {
        constants: c,
        arena,
    }
    .string(id)?;
    let mut facts = facts.map(|f| f.iter());
    let mut out = std::string::String::new();
    let mut start = 0;
    let mut pending = false;
    for (index, ch) in source.char_indices() {
        let property = if let Some(facts) = &mut facts {
            let p = *facts.next().ok_or(Error::InvalidReference)?;
            if p > 7 {
                return Err(Error::InvalidReference);
            }
            p
        } else if ch.is_ascii() {
            u8::from(candidate(ch))
        } else if candidate(ch) || pending {
            loom_strings::emoji_properties(ch)
        } else {
            0
        };
        if pending && property & 4 == 0 && !matches!(ch as u32, 0x1f3fb..=0x1f3ff) {
            if out.len() + source.len() - start + 3 > STRING_BYTES {
                return Ok(Null);
            }
            out.push_str(&source[start..index]);
            out.push('\u{fe0f}');
            start = index;
        }
        pending = candidate(ch) && property & 3 == 1;
    }
    if facts.is_some_and(|mut f| f.next().is_some()) {
        return Err(Error::InvalidReference);
    }
    if !pending && out.is_empty() {
        return Ok(value);
    }
    if out.len() + source.len() - start + usize::from(pending) * 3 > STRING_BYTES {
        return Ok(Null);
    }
    out.push_str(&source[start..]);
    if pending {
        out.push('\u{fe0f}');
    }
    arena.string(out)
}

fn standalone(scalar: u32) -> bool {
    matches!(scalar, 0x20d0..=0x20ff | 0x238c..=0x2454 | 0x2603 | 0x265f | 0x267e | 0x2692 | 0x26c4 | 0x26c8 | 0x26ce..=0x26cf | 0x26d1..=0x26d3 | 0x26e9 | 0x26f0..=0x26f9 | 0x2705 | 0x270a..=0x270b | 0x2728 | 0x274c | 0x274e | 0x2753..=0x2755 | 0x2795..=0x2797 | 0x27b0 | 0x27bf | 0xfe00..=0xfe0f | 0x1f004 | 0x1f018..=0x1f0f5 | 0x1f18e | 0x1f191..=0x1f19a | 0x1f1e6..=0x1f270 | 0x1f300..=0x1f64f | 0x1f680..=0x1f6ff | 0x1f900..=0x1f9ff | 0x1fa70..=0x1faff | 0xe0020..=0xe007f)
}

fn optional(scalar: u32) -> bool {
    matches!(scalar, 0x23 | 0x2a | 0x30..=0x39 | 0xa9 | 0xae | 0x203c | 0x2049 | 0x2122 | 0x2139 | 0x2194..=0x2199 | 0x21a9..=0x21aa | 0x231a..=0x231b | 0x2328 | 0x24c2 | 0x25aa..=0x25ab | 0x25b6 | 0x25c0 | 0x25fb..=0x25fe | 0x2600..=0x27bf | 0x2934..=0x2935 | 0x2b05..=0x2b07 | 0x2b1b..=0x2b1e | 0x2b50 | 0x2b55 | 0x3030 | 0x303d | 0x3297 | 0x3299 | 0x1f100..=0x1f1ff)
}

#[derive(Default)]
struct Sequence {
    pending: bool,
    joined: bool,
    takes_tone: bool,
    text: bool,
}
impl Sequence {
    fn push(&mut self, scalar: u32, flags: u8) {
        if self.pending {
            if scalar != 0xfe0f && !(self.takes_tone && flags & 8 != 0) {
                self.text = true;
            }
            self.pending = false;
            return;
        }
        self.takes_tone = flags & 4 != 0;
        if flags & 2 == 0 && !standalone(scalar) {
            if optional(scalar) {
                self.pending = !self.joined;
            } else if scalar != 0x200d {
                self.text = true;
            }
        }
        self.joined = scalar == 0x200d;
    }

    fn keep(&self) -> bool {
        self.text || self.pending
    }
}
pub(super) fn without(source: &str, properties: &[u8]) -> Result<Option<std::string::String>> {
    let mut sequence = Sequence::default();
    let mut start = 0;
    let mut retained = 0;
    let mut output = std::string::String::new();
    let mut facts = properties.iter();
    for (i, ch) in source.char_indices() {
        let flags = facts
            .next()
            .and_then(|v| v.checked_sub(b'A'))
            .filter(|&f| f < 16)
            .ok_or(Error::InvalidReference)?;
        if i == 0 && flags & 1 == 0 {
            return Err(Error::InvalidReference);
        }
        if flags & 1 != 0 {
            if i > 0 && !sequence.keep() {
                output.push_str(&source[retained..start]);
                retained = i;
            }
            sequence = Sequence::default();
            start = i;
        }
        sequence.push(ch as u32, flags);
    }
    if facts.next().is_some() {
        return Err(Error::InvalidReference);
    }
    if !sequence.keep() {
        output.push_str(&source[retained..start]);
    } else if retained == 0 {
        return Ok(None);
    } else {
        output.push_str(&source[retained..]);
    }
    Ok(Some(output))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalization_uses_scalar_properties_without_host_facts() {
        let c = Constants::default();
        let mut arena = Arena::default();
        for (source, expected) in [
            ("✈a", "✈️a"),
            ("✈️", "✈️"),
            ("☝🏻", "☝🏻"),
            ("😀", "😀"),
            ("©字", "©️字"),
        ] {
            let value = arena.push_text(source).unwrap();
            let result = normalize(&c, &mut arena, value, None).unwrap();
            assert_eq!(
                Values {
                    constants: &c,
                    arena: &arena
                }
                .text(result)
                .unwrap(),
                expected
            );
        }
    }
}
