use crate::buffer::{CodeBuffer, CodeChange};
use crate::range::NsRange;
use crate::text::{composed, units};

/// The places of a search text in a buffer, found without regard to case.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CodeMatches {
    query: String,
    ranges: Vec<NsRange>,
}

/// The few letters whose case folding is not their lower case.
fn fold(letter: char) -> std::vec::IntoIter<char> {
    let folded: &'static str = match letter {
        'ß' => "ss",
        'ς' => "σ",
        'ſ' => "s",
        'ŉ' => "\u{2bc}n",
        '\u{fb00}' => "ff",
        '\u{fb01}' => "fi",
        '\u{fb02}' => "fl",
        '\u{fb03}' => "ffi",
        '\u{fb04}' => "ffl",
        '\u{fb05}' | '\u{fb06}' => "st",
        _ => "",
    };
    let letters: Vec<char> = if folded.is_empty() { vec![letter] } else { folded.chars().collect() };
    letters.into_iter()
}

/// A composed character sequence without case, in one canonical form, so that `é` and `e` with an accent are one.
fn key(units: &[u16]) -> String {
    let folded: String = char::decode_utf16(units.iter().copied())
        .map(|letter| letter.unwrap_or('\u{FFFD}'))
        .flat_map(char::to_lowercase)
        .flat_map(fold)
        .collect();
    loom_strings::canonical(&folded).into_owned()
}

impl CodeMatches {
    pub const LIMIT: usize = 5000;

    pub fn new(query: &str, buffer: &CodeBuffer) -> Self {
        Self { query: query.to_string(), ranges: Self::find(query, buffer.units(), 0, buffer.length()) }
    }

    pub fn query(&self) -> &str {
        &self.query
    }

    pub fn ranges(&self) -> &[NsRange] {
        &self.ranges
    }

    /// Searches only the lines a change touched, and moves the matches after it.
    pub fn replace(&mut self, change: CodeChange, buffer: &CodeBuffer) {
        if self.ranges.len() >= Self::LIMIT || self.query.encode_utf16().any(|unit| unit == 10) {
            return *self = Self::new(&self.query, buffer);
        }
        let lines = buffer.lines();
        let last = lines.line(change.location + change.inserted);
        let delta = change.inserted as i64 - change.removed as i64;
        let start = lines.offset(lines.line(change.location));
        let end = if last < lines.line_count() { lines.offset(last + 1) } else { buffer.length() };
        let first = self.ranges.partition_point(|range| range.location < start);
        let next = self.ranges.partition_point(|range| (range.location as i64) < end as i64 - delta);
        let found = Self::find(&self.query, buffer.units(), start, end);
        let count = found.len();
        self.ranges.splice(first..next.max(first), found);
        if delta != 0 {
            for range in &mut self.ranges[first + count..] {
                range.location = (range.location as i64 + delta) as usize;
            }
        }
        self.ranges.truncate(Self::LIMIT);
    }

    fn find(query: &str, text: &[u16], from: usize, to: usize) -> Vec<NsRange> {
        let query_units = units(query);
        let wanted = key(&query_units);
        let inside = query_units.first().is_some_and(|&first| composed(&[97, first], 1).start == 0);
        let mut found = Vec::new();
        let mut start = from;
        while !wanted.is_empty() && found.len() < Self::LIMIT {
            let Some(range) = search(text, &wanted, inside, start, to) else { break };
            found.push(range);
            start = range.max();
        }
        found
    }
}

/// The first place at or after `from` where the composed character sequences of the text hold `wanted`. A search that
/// begins with a mark may begin inside a character, after its base letter.
fn search(text: &[u16], wanted: &str, inside: bool, from: usize, to: usize) -> Option<NsRange> {
    (from..to).find_map(|at| {
        let range = composed(&text[..to], at);
        if range.start < at && !inside && at > from {
            return None;
        }
        matches_at(text, wanted, at, to).map(|stop| NsRange::new(at, stop - at))
    })
}

fn matches_at(text: &[u16], wanted: &str, at: usize, to: usize) -> Option<usize> {
    let mut index = at;
    let mut seen = String::new();
    while index < to {
        let end = composed(&text[..to], index).end.max(index + 1).min(to);
        if let Some(joiner) = text[index..end].iter().position(|&unit| unit == 0x200D).filter(|&place| place > 0) {
            if format!("{seen}{}", key(&text[index..index + joiner])) == wanted {
                return Some(index + joiner);
            }
        }
        seen.push_str(&key(&text[index..end]));
        if seen == wanted {
            return Some(end);
        }
        if !wanted.starts_with(&seen) {
            return None;
        }
        index = end;
    }
    None
}
