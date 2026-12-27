use super::{
    characters::{Characters, Clusters},
    field::FieldError,
};
use loom_regex::{Filter, PATTERN_LIMIT};
use std::{borrow::Cow, cell::RefCell};

#[derive(Default)]
struct Filters(Vec<(String, Option<Filter>)>);

thread_local! {
    static FILTERS: RefCell<Filters> = const { RefCell::new(Filters(Vec::new())) };
}

impl Filters {
    fn get(&mut self, pattern: &str) -> Option<&Filter> {
        if let Some(index) = self.0.iter().position(|(p, _)| p == pattern) {
            return self.0[index].1.as_ref();
        }
        if self.0.len() >= 32 {
            self.0.clear();
        }
        self.0.push((pattern.to_owned(), Filter::new(pattern)));
        self.0.last()?.1.as_ref()
    }
}

pub fn allows(pattern: &str, text: &str) -> bool {
    if text.is_empty() || pattern.is_empty() || pattern.len() > PATTERN_LIMIT {
        return true;
    }
    FILTERS.with_borrow_mut(|cache| {
        let Some(filter) = cache.get(pattern) else {
            return true;
        };
        if !filter.admits(text.len()) {
            return false;
        }
        if filter.matches(text) {
            return true;
        }
        let stripped = text
            .strip_suffix("\r\n")
            .or_else(|| text.strip_suffix(['\n', '\r', '\u{85}', '\u{2028}', '\u{2029}']));
        stripped.is_some_and(|prefix| filter.matches(prefix))
    })
}

pub fn admitted<'a>(
    rules: &impl Characters,
    pattern: &str,
    text: &'a str,
) -> Result<Option<Cow<'a, str>>, FieldError> {
    if allows(pattern, text) {
        return Ok(Some(Cow::Borrowed(text)));
    }
    if text.is_ascii() {
        return Ok(None);
    }
    let mut latin = String::new();
    let mut start = 0;
    let mut at = 0;
    for (s, g) in Clusters::new(rules, text)? {
        if let Some(digit @ 0..=9) = g.decimal
            && !s.is_ascii()
        {
            latin.push_str(&text[start..at]);
            latin.push(char::from(b'0' + digit));
            start = at + s.len();
        }
        at += s.len();
    }
    if start == 0 {
        return Ok(None);
    }
    latin.push_str(&text[start..]);
    Ok(allows(pattern, &latin).then_some(Cow::Owned(latin)))
}

pub fn can_commit_marked(
    has_marked: bool,
    allow: &str,
    limit: usize,
    text_count: usize,
) -> bool {
    !has_marked || (allow.is_empty() && (limit == 0 || text_count <= limit))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn filters_keep_invalid_patterns_open_and_valid_ones_bounded() {
        assert!(allows("[", "malformed"));
        assert!(allows(&"x".repeat(129), "anything"));
        assert!(allows("[0-9]+", ""));
        assert!(!allows("[0-9]+", &"1".repeat(4097)));
        assert!(!allows("[0-9]+", "a"));
        assert!(allows("[0-9]+", "987"));
        for i in 0..65 {
            let pattern = format!("x{i}");
            assert!(allows(&pattern, &pattern));
            assert!(!allows(&pattern, "other"));
        }
    }

    #[test]
    fn filter_accepts_a_single_trailing_line_break() {
        for end in ["\r\n", "\n", "\r", "\u{85}", "\u{2028}", "\u{2029}"] {
            assert!(allows("[a-z]+", &format!("abc{end}")));
            assert!(!allows("[a-z]+", &format!("abc{end}x")));
        }
    }

    #[test]
    fn marked_commit_guard_matches_swift_field_rules() {
        assert!(can_commit_marked(false, "[0-9]", 3, 10));
        assert!(can_commit_marked(true, "", 0, 100));
        assert!(can_commit_marked(true, "", 5, 5));
        assert!(!can_commit_marked(true, "", 5, 6));
        assert!(!can_commit_marked(true, "[0-9]", 0, 1));
        assert!(!can_commit_marked(true, "[0-9]", 5, 2));
    }
}
