use super::*;
use crate::builtins::text::has_no_case;

fn is_lowered(c: char) -> bool {
    !c.is_ascii_uppercase() && (has_no_case(c) || matches!(c, '\u{430}'..='\u{44f}'))
}

pub(crate) fn is_lowered_query(part: &str) -> bool {
    !part.is_empty() && part.chars().all(is_lowered)
}

fn lowered(c: char) -> char {
    match c {
        'A'..='Z' | '\u{410}'..='\u{42f}' => char::from_u32(c as u32 + 32).unwrap_or(c),
        _ => c,
    }
}

fn lowered_place(text: &str, part: &str) -> Option<Option<usize>> {
    const BLOCK: usize = 32;
    if text.len() > MAX_BYTES
        || !is_lowered_query(part)
        || !is_compared_by_bytes(text, part)
        || part.contains('k') && text.contains('\u{212a}')
    {
        return None;
    }
    let ends = [part.chars().next()?.len_utf8() - 1, part.len() - 1];
    let [first, last] = ends.map(|at| part.as_bytes()[at] | 32);
    let [heads, tails] = ends.map(|at| text.as_bytes().get(at..).unwrap_or_default());
    let is_near = |(&head, &tail): (&u8, &u8)| (head | 32 == first) & (tail | 32 == last);
    let mut tries = 8 * BLOCK;
    for (block, (heads, tails)) in heads.chunks(BLOCK).zip(tails.chunks(BLOCK)).enumerate() {
        let mut pairs = heads.iter().zip(tails);
        if !{ pairs.clone() }.fold(false, |found, pair| found | is_near(pair)) {
            continue;
        }
        let mut at = block * BLOCK;
        while let Some(skipped) = pairs.position(is_near) {
            at += skipped;
            let letters = text.get(at..).unwrap_or_default().chars().map(lowered);
            let same = letters.zip(part.chars()).take_while(|(a, b)| a == b);
            let same = same.count();
            if same == length(part) {
                if text[..at].ends_with('\u{200d}') {
                    return None;
                }
                if is_edge(text, at) && is_edge(text, at + part.len()) {
                    return Some(Some(at));
                }
            }
            tries = tries.checked_sub(same + 1)?;
            at += 1;
        }
    }
    Some(None)
}

pub(crate) fn contains_lowered(text: &str, part: &str) -> Option<bool> {
    lowered_place(text, part).map(|at| at.is_some())
}

pub(crate) fn find_lowered(text: &str, part: &str) -> Option<i64> {
    let Some(at) = lowered_place(text, part)? else {
        return Some(-1);
    };
    single(&text[..at]).then(|| length(&text[..at]) as i64)
}
