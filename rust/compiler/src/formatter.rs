use crate::{Lexer, TokenKind};

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum Kind {
    Value,
    Block,
    Group,
    Close,
    Member,
    Operator,
    Other,
}

impl Kind {
    fn of(token: &TokenKind) -> Self {
        match token {
            TokenKind::Ident(_) | TokenKind::Number(..) | TokenKind::Pixels(_) | TokenKind::String(_) => Self::Value,
            TokenKind::Symbol("{") => Self::Block,
            TokenKind::Symbol("(" | "[") => Self::Group,
            TokenKind::Symbol("}" | ")" | "]") => Self::Close,
            TokenKind::Symbol("." | "?.") => Self::Member,
            TokenKind::Symbol(
                "+" | "-" | "*" | "/" | "%" | "==" | "!=" | "<" | "<=" | ">" | ">=" | "&&" | "||" | "??" | "?" | ":"
                | "=" | "+=" | "-=" | "*=" | "=>" | "->",
            ) => Self::Operator,
            _ => Self::Other,
        }
    }

    fn ends_expression(self) -> bool {
        matches!(self, Self::Value | Self::Close)
    }
}

pub fn format(source: &str, indent: &str, tracked_line: usize) -> (String, usize) {
    let mut tokens = Vec::new();
    let ranges = Lexer::new(source, 0, 1).formatting_tokens(|offset, kind| tokens.push((offset, Kind::of(kind))));
    let mut tokens = tokens.into_iter().peekable();
    let mut previous = Kind::Other;
    let mut output = String::with_capacity(source.len());
    let mut written = 0;
    let mut keep = 0;
    let mut padding = String::new();
    let mut range = 0;
    let mut entered = None;
    let mut moved = ("", 0);
    let mut level: usize = 0;
    let mut statement_level = 0;
    let mut stack: Vec<(usize, bool)> = Vec::new();
    let mut offset = 0;
    let mut blank = false;
    let mut line_number = tracked_line;
    for (index, line) in source.split('\n').enumerate() {
        if index + 1 == tracked_line {
            line_number = written + 1;
        }
        let (raw, ending) = if offset + line.len() == source.len() {
            (line, "")
        } else if let Some(raw) = line.strip_suffix('\r') {
            (raw, "\r\n")
        } else {
            (line, "\n")
        };
        let end = offset + raw.len();
        let before = output.len();
        let mut emit = true;
        while range < ranges.len() && ranges[range].1 <= offset {
            range += 1;
        }
        if let Some(&(start, stop, comment)) = ranges.get(range).filter(|r| r.0 < offset) {
            if entered != Some(start) {
                entered = Some(start);
                let moves = comment
                    && source[offset..stop]
                        .split_terminator('\n')
                        .all(|l| l.starts_with(moved.0) || l.trim().is_empty());
                if !moves {
                    moved = ("", 0);
                }
            }
            if let Some(tail) = raw.strip_prefix(moved.0).filter(|_| !raw.trim().is_empty()) {
                output.push_str(&padding[..moved.1]);
                output.push_str(tail);
            } else {
                output.push_str(raw);
            }
            blank = false;
        } else {
            while range < ranges.len() && ranges[range].1 <= end {
                range += 1;
            }
            let verbatim = ranges.get(range).is_some_and(|r| r.0 < end);
            let trimmed = if verbatim {
                raw.trim_start()
            } else {
                raw.trim_matches(|c: char| {
                    c == '\t'
                        || c == ' '
                        || c == '\u{a0}'
                        || (c.is_whitespace()
                            && !matches!(c, '\r' | '\n' | '\u{b}' | '\u{c}' | '\u{85}' | '\u{2028}' | '\u{2029}'))
                })
            };
            level = stack.last().map_or(0, |(level, _)| level + 1);
            statement_level = level;
            if let Some(&(position, current)) = tokens.peek() {
                match current {
                    Kind::Close => {
                        if position < end {
                            level = stack.last().map_or(0, |p| p.0);
                        }
                    }
                    Kind::Member => {
                        if previous.ends_expression() {
                            level += 1;
                        }
                        statement_level = level;
                    }
                    _ if stack.last().is_none_or(|p| p.1)
                        && (previous == Kind::Operator
                            || (previous.ends_expression() && current == Kind::Operator)) =>
                    {
                        level += 1;
                    }
                    _ => {}
                }
            }
            if trimmed.is_empty() {
                emit = !blank;
                blank = true;
            } else {
                blank = false;
                let width = indent.len().checked_mul(level).expect("indentation too long");
                while padding.len() < width {
                    padding.push_str(indent);
                }
                if verbatim {
                    moved = (&raw[..raw.len() - trimmed.len()], width);
                }
                output.push_str(&padding[..width]);
                output.push_str(trimmed);
            }
        }
        if emit {
            written += 1;
            let content_end = output.len();
            output.push_str(ending);
            if written == 1 || content_end != before {
                keep = if source.ends_with('\n') { output.len() } else { content_end };
            }
        }
        while let Some((_, current)) = tokens.next_if(|&(position, _)| position < end) {
            match current {
                Kind::Block => {
                    if stack.last().is_none_or(|p| p.1) {
                        level = level.min(statement_level);
                    }
                    stack.push((level, true));
                }
                Kind::Group => stack.push((level, false)),
                Kind::Close => level = level.min(stack.pop().map_or(0, |p| p.0)),
                _ => {}
            }
            previous = current;
        }
        offset = end + ending.len();
    }
    output.truncate(keep);
    (output, line_number)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn formatting_positions_match_the_full_lexer() {
        let words = [
            "id",
            "a\u{301}",
            "δ",
            "42",
            "1_0.5px",
            "9%",
            "(",
            ")",
            "{",
            "}",
            "[",
            "]",
            "?.",
            "=>",
            ":",
            "-=",
            "\"👩‍💻\"",
            "\"x\\(name + \"!\")\"",
            "\"a\r\nb\"",
            "\"\"\"\n🍐\n\"\"\"",
            "/*\n } \n*/",
            "// }\r\n",
            "\n",
            "\t",
        ];
        let mut seed = 71u64;
        let mut next = |n: usize| {
            seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1);
            (seed >> 32) as usize % n
        };
        for _ in 0..12_000 {
            let source = (0..next(24)).map(|_| words[next(words.len())]).collect::<Vec<_>>().join(" ");
            let full = Lexer::new(&source, 0, 1).tokens().unwrap();
            let mut expected = full.iter();
            Lexer::new(&source, 0, 1).formatting_tokens(|at, kind| {
                let t = expected.next().unwrap();
                assert_eq!(Kind::of(kind), Kind::of(&t.kind), "{source:?}");
                assert_eq!(source[..at].encode_utf16().count() as u64, t.loc.offset, "{source:?}");
            });
            assert!(expected.next().is_none(), "{source:?}");
        }
    }

    #[test]
    fn formatting_keeps_the_last_ending_and_tracks_collapsed_lines() {
        for (source, tracked, text, mapped) in [
            ("", 1, "", 1),
            ("\r\n\n\n", 3, "\r\n", 2),
            (" \r\n \n  ", 2, "", 2),
            ("x \r\n\n\n", 4, "x\r\n", 3),
            ("x \r\n\n  ", 2, "x", 2),
            ("x\n\n\r\n  y \r\n", 4, "x\n\ny\r\n", 3),
            ("x\n\n\n", 9, "x\n", 9),
        ] {
            assert_eq!(format(source, "  ", tracked), (text.to_owned(), mapped), "{source:?}");
        }
    }

    #[test]
    fn formatting_moves_a_whole_comment_and_preserves_literal_spaces() {
        let source = "VStack {\r\n /* 🌿  \r\n   }\r\n */\r\nText(\"\"\"\r\n  x \r\n\"\"\")\r\n}\r\n";
        let expected = "VStack {\r\n  /* 🌿  \r\n    }\r\n  */\r\n  Text(\"\"\"\r\n  x \r\n\"\"\")\r\n}\r\n";
        assert_eq!(format(source, "  ", 4), (expected.to_owned(), 4));
        let source = "{\n    /* 🌿\n */\n   /* last  \n    ";
        assert_eq!(format(source, "\t", 1).0, "{\n\t/* 🌿\n */\n\t/* last  \n    ");
    }

    #[test]
    fn formatting_continues_after_pixels_and_steps_over_invalid_numbers() {
        assert_eq!(format("12px\n+ 1", "  ", 2).0, "12px\n  + 1");
        assert_eq!(format("3_4.5px\r\n?.x", "\t", 2).0, "3_4.5px\r\n\t?.x");
        let source = "VStack {\n² Text(\n\"x\")\n}";
        assert_eq!(format(source, " ", 3).0, "VStack {\n ² Text(\n  \"x\")\n}");
        assert!(Lexer::new(source, 0, 1).tokens().is_err());
    }

    #[test]
    fn formatting_recovers_line_by_line_after_an_unclosed_string() {
        let source = "VStack {\n  \"unfinished\n\n\nText(δ)\n?.font(\n.body)\n}";
        assert_eq!(format(source, " ", 5), ("VStack {\n \"unfinished\n\n Text(δ)\n  ?.font(\n   .body)\n}".into(), 4));
    }
}
