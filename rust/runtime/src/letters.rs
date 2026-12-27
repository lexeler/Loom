use loom_strings::{character_length, characters, splits_between, stands_alone};
use std::sync::OnceLock;

mod lowered;
pub(crate) use lowered::{contains_lowered, find_lowered, is_lowered_query};

pub(crate) const MAX_BYTES: usize = 1 << 16;
const MAX_TRIES: usize = 8;

static SINGLE: [OnceLock<u64>; 1024] = [const { OnceLock::new() }; 1024];

fn singles(block: u32) -> u64 {
    let is_single = |c| c != '\r' && stands_alone(c) && splits_between(c, c);
    let letters = (0..64).map(|place| char::from_u32(block * 64 + place));
    letters.rev().fold(0, |singles, letter| {
        singles << 1 | u64::from(letter.is_some_and(is_single))
    })
}

pub(crate) fn is_single(c: char) -> bool {
    let block = c as u32 / 64;
    SINGLE
        .get(block as usize)
        .is_some_and(|letters| letters.get_or_init(|| singles(block)) >> (c as u32 % 64) & 1 == 1)
}

fn single(text: &str) -> bool {
    text.len() <= MAX_BYTES && text.chars().all(is_single)
}

fn kept(text: &str) -> bool {
    text.len() <= MAX_BYTES && text.chars().all(stands_alone)
}

fn is_edge(text: &str, at: usize) -> bool {
    let mut after = text[at..].chars().next();
    let mut end = at;
    for before in text[..at].chars().rev() {
        if after.is_none_or(|after| splits_between(before, after)) {
            break;
        }
        end -= before.len_utf8();
        after = Some(before);
    }
    while end < at {
        end += character_length(&text[end..]);
    }
    end == at
}

fn length(text: &str) -> usize {
    text.bytes().filter(|&byte| byte as i8 >= -64).count()
}

fn offset(text: &str, count: usize) -> Option<usize> {
    text.char_indices().nth(count).map(|(at, _)| at)
}

pub(crate) fn count(text: &str) -> Option<usize> {
    if single(text) {
        return Some(length(text));
    }
    (text.len() <= MAX_BYTES).then(|| characters(text).count())
}

fn has_one_spelling(part: &str) -> bool {
    part.len() <= MAX_BYTES
        && part.chars().all(|c| match c {
            '\n' | '\r' | ';' | 'K' | '`' | '\u{419}' | '\u{439}' => false,
            _ => matches!(c, '\0'..='\u{7f}' | '\u{410}'..='\u{44f}'),
        })
}

fn position(text: &str, part: &str) -> Option<usize> {
    const BLOCK: usize = 32;
    let (bytes, needle) = (text.as_bytes(), part.as_bytes());
    let (&first, &last) = (needle.first()?, needle.last()?);
    let reach = needle.len() - 1;
    let mut misses = 0;
    let mut at = 0;
    while let (Some(heads), Some(tails)) = (
        bytes.get(at..).and_then(|rest| rest.first_chunk::<BLOCK>()),
        bytes
            .get(at + reach..)
            .and_then(|rest| rest.first_chunk::<BLOCK>()),
    ) {
        let hits = heads.iter().zip(tails).fold(0, |hits, (&head, &tail)| {
            hits | u8::from(head == first) & u8::from(tail == last)
        });
        if hits != 0 {
            for place in at..at + BLOCK {
                if bytes[place] == first && bytes[place + reach] == last {
                    if &bytes[place..=place + reach] == needle {
                        return Some(place);
                    }
                    misses += 1;
                }
            }
        }
        at += BLOCK;
        if misses > BLOCK {
            while !text.is_char_boundary(at) {
                at -= 1;
            }
            return text[at..].find(part).map(|place| at + place);
        }
    }
    let mut rest = bytes[at..].windows(needle.len());
    rest.position(|place| place == needle)
        .map(|place| at + place)
}

fn is_compared_by_bytes(text: &str, part: &str) -> bool {
    has_one_spelling(part) || kept(part) && kept(text)
}

fn place(text: &str, part: &str) -> Option<Option<usize>> {
    if !is_compared_by_bytes(text, part) {
        return None;
    }
    let mut from = 0;
    for _ in 0..MAX_TRIES {
        let Some(at) = position(&text[from..], part).map(|at| from + at) else {
            return Some(None);
        };
        if is_edge(text, at) && is_edge(text, at + part.len()) {
            return Some(Some(at));
        }
        from = at + part.chars().next()?.len_utf8();
    }
    None
}

pub(crate) fn contains(text: &str, part: &str) -> Option<bool> {
    if part.is_empty() {
        return Some(true);
    }
    place(text, part).map(|at| at.is_some())
}

pub(crate) fn find(text: &str, part: &str, start: usize) -> Option<i64> {
    if part.is_empty() {
        return count(text).map(|count| if start > count { -1 } else { start as i64 });
    }
    if start == 0 {
        return match place(text, part)? {
            Some(at) => count(&text[..at]).map(|count| count as i64),
            None => Some(-1),
        };
    }
    if !single(text) || !kept(part) {
        return None;
    }
    let Some(from) = offset(text, start) else {
        return Some(-1);
    };
    let found = position(&text[from..], part);
    Some(found.map_or(-1, |at| (start + length(&text[from..from + at])) as i64))
}

pub(crate) fn borders(text: &str, part: &str, is_end: bool) -> Option<bool> {
    if !is_compared_by_bytes(text, part) {
        return None;
    }
    let (rest, edge) = if is_end {
        let rest = text.strip_suffix(part);
        (rest, rest.map_or(0, str::len))
    } else {
        (text.strip_prefix(part), part.len())
    };
    if rest.is_none() {
        return Some(false);
    }
    if part.is_empty() {
        return Some(true);
    }
    Some(is_edge(text, edge))
}

pub(crate) fn slice(text: &str, from: usize, through: Option<usize>) -> Option<&str> {
    if !single(text) {
        return None;
    }
    let start = offset(text, from).unwrap_or(text.len());
    let count = through.map(|through| through.saturating_sub(from));
    let rest = &text[start..];
    Some(match count.and_then(|count| offset(rest, count)) {
        Some(end) => &rest[..end],
        None => rest,
    })
}

pub(crate) fn trimmed(text: &str) -> Option<&str> {
    single(text).then(|| text.trim_matches(char::is_whitespace))
}

#[cfg(test)]
mod tests {
    use super::{MAX_BYTES, contains_lowered, find_lowered, has_one_spelling, position};
    use crate::binary::Constants;
    use crate::builtin_table::call;
    use crate::builtins::batch::{Request, finish};
    use crate::model::Value;
    use crate::text_facts::reply;
    use crate::values::{Arena, STATE_BYTES, Values};

    #[rustfmt::skip]
    const PIECES: [&str; 51] = [
        "a", "b", "A", "K", " ", " ", "\t", "\n", "\r", "\r\n", ";", "é", "e\u{301}", "\u{301}", "П", "п", "и", "й",
        "и\u{306}", "ё", "Й", "日", "本", "か\u{3099}", "が", "ع", "ا", "آ", "ह\u{93f}", "한", "\u{1112}\u{1161}\u{11ab}",
        "\u{212a}", "\u{37e}", "\u{2028}", "\u{a0}", "\u{ad}", "\u{200d}", "👍", "👍🏽", "👩\u{200d}👧", "🇺🇦", "🇺",
        "☀\u{fe0f}", "ß", "\u{600}", "\u{f860}", "क", "\u{94d}", "\u{1100}", "น้ำ", "ำ",
    ];

    #[rustfmt::skip]
    const SEARCHED: [&str; 36] = [
        "a", "A", "m", "M", "k", "K", "i", "I", "п", "П", "р", "Р", "и", "И", "й", "Й", " ", "[", "@", "1", "日", "ع",
        "\u{130}", "ё", "Ё", "ß", "ẞ", "Å", "\u{11}", "\u{212a}", "\u{301}", "\u{306}", "🎉", "👩", "\u{200d}", "Ⓜ",
    ];

    struct Random(u64);

    impl Random {
        fn below(&mut self, limit: usize) -> usize {
            self.0 ^= self.0 << 13;
            self.0 ^= self.0 >> 7;
            self.0 ^= self.0 << 17;
            (self.0 >> 16) as usize % limit
        }

        fn text(&mut self, longest: usize, pieces: &[&str]) -> String {
            let count = self.below(longest + 1);
            (0..count)
                .map(|_| pieces[self.below(pieces.len())])
                .collect()
        }
    }

    #[test]
    fn single_letters_answer_like_whole_clusters() {
        let constants = Constants::default();
        let mut random = Random(0x9e37_79b9_7f4a_7c15);
        for round in 0..40_000 {
            let pieces = match round % 8 {
                0 => &PIECES[..],
                1 => &PIECES[..44],
                2 => &PIECES[14..31],
                3 => &PIECES[13..44],
                4 => &PIECES[..6],
                5 | 6 => &PIECES[44..],
                _ => &PIECES[37..43],
            };
            let longest = if round % 7 == 0 { 90 } else { 9 };
            let source = random.text(longest, pieces);
            let part = if round % 3 == 0 {
                let mut letters = source.chars();
                let skipped = random.below(longest);
                letters.by_ref().take(skipped).count();
                letters.take(random.below(5)).collect()
            } else {
                random.text(if round % 11 == 0 { 40 } else { 2 }, pieces)
            };
            let mut arena = Arena::default();
            let values = [
                arena.push_text(&source).unwrap(),
                arena.push_text(&part).unwrap(),
            ];
            let numbers = [0; 2].map(|_| Value::Int(random.below(longest) as i64 - 1));
            for op in [0, 2, 3, 11, 20, 24, 31, 32, 33, 46, 47, 74, 96] {
                let args = match op {
                    31 if round % 3 == 0 => vec![values[0], numbers[0]],
                    31 => vec![values[0], numbers[0], numbers[1]],
                    32 | 33 => vec![values[0], numbers[0], values[1]],
                    11 | 46 | 47 => values.to_vec(),
                    74 => vec![values[0], values[1], Value::Int(random.below(4) as i64)],
                    _ => vec![values[0]],
                };
                let text = |arena: &Arena, value| {
                    Values {
                        constants: &constants,
                        arena,
                    }
                    .text(value)
                    .unwrap()
                };
                let found = call(&constants, &mut arena, op, &args)
                    .map(|value| (text(&arena, value), value == values[0]));
                if matches!(op, 2 | 3) {
                    continue;
                }
                let facts = reply(
                    Values {
                        constants: &constants,
                        arena: &arena,
                    },
                    op,
                    &args,
                    &mut { STATE_BYTES },
                );
                let request = Request {
                    opcode: op,
                    arguments: &args,
                };
                let slow = facts.and_then(|facts| finish(&constants, &mut arena, request, facts));
                let slow = slow.map(|value| (text(&arena, value), value == values[0]));
                assert!(
                    slow.is_err() || found == slow,
                    "{op} {source:?} {part:?} {numbers:?}"
                );
            }
        }
    }

    #[test]
    fn a_search_that_lowers_on_its_way_answers_like_one_in_lowered_text() {
        let mut random = Random(0x9e37_79b9_7f4a_7c15);
        let mut answers = 0;
        for round in 0..20_000 {
            let pieces = [&SEARCHED[..22], &SEARCHED, &SEARCHED[32..], &PIECES][round % 4];
            let source = random.text([6, 30, 200][round % 3], pieces);
            let mut arena = Arena::default();
            let constants = Constants::default();
            let text = arena.push_text(&source).unwrap();
            let whole = call(&constants, &mut arena, 3, &[text]).unwrap();
            let values = Values {
                constants: &constants,
                arena: &arena,
            };
            let lowered = values.text(whole).unwrap();
            let part: String = if round % 5 == 0 {
                random.text(2, &SEARCHED)
            } else {
                let letters = lowered.chars().skip(random.below(lowered.len() + 1));
                letters.take(1 + random.below(4)).collect()
            };
            let needle = arena.push_text(&part).unwrap();
            for (op, found) in [
                (11, contains_lowered(&source, &part).map(Value::Bool)),
                (74, find_lowered(&source, &part).map(Value::Int)),
            ] {
                if let Some(found) = found {
                    answers += 1;
                    let expected = call(&constants, &mut arena, op, &[whole, needle]);
                    assert_eq!(expected, Ok(found), "{op} {source:?} {part:?}");
                }
            }
        }
        assert!(answers > 5_000, "{answers}");
    }

    #[test]
    fn a_search_that_lowers_on_its_way_leaves_hard_texts_alone() {
        let near = "a".repeat(20) + "b" + &"a".repeat(20);
        for (text, part) in [
            ("a".repeat(MAX_BYTES).as_str(), near.as_str()),
            (&"a".repeat(MAX_BYTES + 1), "b"),
            ("\u{212a}", "k"),
            ("Ⓜ\u{200d}👩", "👩"),
            ("Aé", "é"),
            ("a", "A"),
        ] {
            assert_eq!(contains_lowered(text, part), None);
        }
    }

    #[test]
    fn letters_with_one_spelling_are_never_another_spelling() {
        let check = |text: String| {
            let whole = loom_strings::canonical(&text);
            let is_letter = whole.chars().count() == 1;
            assert!(
                whole == text || !is_letter || !has_one_spelling(&whole),
                "{text:?}"
            );
        };
        ('\0'..=char::MAX).for_each(|c| check(c.to_string()));
        for letter in ('\0'..'\u{3100}').filter(|c| c.is_alphabetic() || c.is_ascii()) {
            ('\u{300}'..'\u{370}').for_each(|mark| check(format!("{letter}{mark}")));
        }
    }

    #[test]
    fn position_is_the_first_place() {
        let mut random = Random(0x2545_f491_4f6c_dd1d);
        for round in 0..60_000 {
            let pieces = [
                &["a", "b"][..],
                &["a", "a", "a", "a", "a", "a", "a", "b"],
                &["п", "р", "a"],
            ][round % 3];
            let text = random.text([20, 140, 400][round / 3 % 3], pieces);
            let part = random.text([3, 8, 60][round / 9 % 3], pieces);
            let found = position(&text, &part);
            assert_eq!(
                found,
                text.find(&part).filter(|_| !part.is_empty()),
                "{text:?} {part:?}"
            );
        }
    }

    #[test]
    fn long_and_joining_text_keeps_its_limits() {
        let constants = Constants::default();
        let long = "é".repeat(MAX_BYTES / 2);
        for (source, is_known) in [
            (long.clone(), true),
            (long + "a", false),
            ("é\u{600}".to_owned(), true),
        ] {
            let mut arena = Arena::default();
            let source = arena.push_text(&source).unwrap();
            let part = arena.push_text("日").unwrap();
            for args in [&[source][..], &[source, part]] {
                let op = if args.len() == 1 { 0 } else { 11 };
                assert_eq!(call(&constants, &mut arena, op, args).is_ok(), is_known);
            }
            let part = arena.push_text("б").unwrap();
            assert_eq!(
                call(&constants, &mut arena, 11, &[source, part]),
                Ok(Value::Bool(false))
            );
        }
    }

    #[test]
    fn letters_that_join_answer_like_swift() {
        let constants = Constants::default();
        let mut arena = Arena::default();
        let mut answer = |op: u8, texts: &[&str]| {
            let texts = texts.iter().map(|text| arena.push_text(text).unwrap());
            let args: Vec<Value> = texts.collect();
            let found = call(&constants, &mut arena, op, &args).unwrap();
            let values = Values {
                constants: &constants,
                arena: &arena,
            };
            values.text(found).unwrap()
        };
        assert_eq!(answer(0, &["น้ำ"]), "1");
        assert_eq!(answer(20, &["น้ำz"]), "zน้ำ");
        assert_eq!(answer(74, &["น้ำใจ", "ใ"]), "1");
        assert_eq!(answer(11, &["น้ำ", "น้"]), "false");
        assert_eq!(answer(0, &["\u{600}1\u{600}क"]), "2");
        assert_eq!(answer(0, &["\u{1000}\u{1039}\u{1000}"]), "2");
        assert_eq!(answer(0, &["\u{f860}a"]), "2");
        assert_eq!(answer(0, &["\u{1100}\u{1100}\u{1161}"]), "1");
        assert_eq!(answer(0, &["क्षत्रिय"]), "3");
        assert_eq!(answer(11, &["\u{600}éAا\u{200d}пп", "пп"]), "true");
        assert_eq!(answer(11, &["\u{600}é", "é"]), "false");
        assert_eq!(answer(47, &["é\u{600}", ""]), "true");
    }

    #[test]
    fn long_code_points_keep_their_other_spelling() {
        let constants = Constants::default();
        let mut arena = Arena::default();
        let source = arena.push_text("a\u{1d15e}").unwrap();
        let part = arena.push_text("\u{1d157}\u{1d165}").unwrap();
        let found = call(&constants, &mut arena, 11, &[source, part]);
        assert_eq!(found, Ok(Value::Bool(true)));
    }

    #[test]
    fn letters_inside_other_letters_are_passed_over() {
        let constants = Constants::default();
        for count in [1, 7, 8, 9, 30] {
            for (other, letter) in [("👍🏽", "👍"), ("🇺🇦", "🇦🇺")] {
                let mut arena = Arena::default();
                let source = arena.push_text(&(other.repeat(count) + letter)).unwrap();
                let part = arena.push_text(letter).unwrap();
                let start = Value::Int(0);
                let found = call(&constants, &mut arena, 74, &[source, part, start]);
                assert_eq!(found, Ok(Value::Int(count as i64)));
                let source = arena.push_text(&other.repeat(count)).unwrap();
                let found = call(&constants, &mut arena, 11, &[source, part]);
                assert_eq!(found, Ok(Value::Bool(false)));
            }
        }
    }
}
