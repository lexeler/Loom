//! The Rust side of the code editor comparison (see `rust/tools/proof/code_editor.py`): it reads the same scripts as
//! the Swift driver and prints the same lines.
use loom_code_editor::{
    CodeBuffer, CodeDiagnosticMarks, CodeJsonCompletion, CodeLineChanges, CodeMatches, CodeTyping, Diagnostic, Move, NsRange, Syntax,
};
use std::io::{BufRead, Write};

fn hex(text: &str) -> String {
    if text.is_empty() { "-".into() } else { text.bytes().map(|byte| format!("{byte:02x}")).collect() }
}

fn unhex(text: &str) -> String {
    if text == "-" {
        return String::new();
    }
    let bytes: Vec<u8> = (0..text.len() / 2).map(|at| u8::from_str_radix(&text[at * 2..at * 2 + 2], 16).unwrap_or(0)).collect();
    String::from_utf8_lossy(&bytes).into_owned()
}

fn pair(range: NsRange) -> String {
    format!("{},{}", range.location, range.length)
}

fn syntax(name: &str) -> Syntax {
    match name {
        "json" => Syntax::Json,
        "plain" => Syntax::Plain,
        _ => Syntax::Loom,
    }
}

fn movement(name: &str) -> Move {
    match name {
        "left" => Move::Left,
        "right" => Move::Right,
        "wordLeft" => Move::WordLeft,
        "wordRight" => Move::WordRight,
        "lineStart" => Move::LineStart,
        "lineEnd" => Move::LineEnd,
        "start" => Move::Start,
        _ => Move::End,
    }
}

struct Driver {
    code: CodeBuffer,
    matches: CodeMatches,
    query: String,
}

fn number(text: &str) -> usize {
    text.parse().unwrap_or(0)
}

impl Driver {
    fn fraction(&self, per: &str) -> usize {
        number(per) * self.code.length() / 1000
    }

    fn range(&self, per: &str, length: &str) -> NsRange {
        let location = self.fraction(per);
        NsRange::new(location, number(length).min(self.code.length() - location))
    }

    fn state(&mut self) -> String {
        let change = self.code.take_change();
        if let Some(change) = change {
            self.matches.replace(change, &self.code);
        }
        let typing = CodeTyping::new(self.code.units(), self.code.syntax);
        let brackets = self.code.matching_brackets(|_| false).map_or("-".into(), |(a, b)| format!("{a},{b}"));
        let around = typing.empty_pair(self.code.head()).map_or("-".into(), pair);
        let characters = self.code.selected_characters();
        let whole = CodeMatches::new(&self.query, &self.code);
        let at = self.code.head();
        let list = |matches: &CodeMatches| matches.ranges().iter().map(|range| pair(*range)).collect::<Vec<_>>().join(";");
        let starts: Vec<String> = self.code.lines().starts().iter().map(usize::to_string).collect();
        [
            format!("text={}", hex(&self.code.text())),
            format!("sel={}", pair(self.code.selection())),
            format!("head={}", self.code.head()),
            format!("undo={}", u8::from(self.code.can_undo())),
            format!("redo={}", u8::from(self.code.can_redo())),
            format!("chars={}-{}", characters.start, characters.end),
            format!("change={}", change.map_or("-".into(), |c| format!("{},{},{}", c.location, c.removed, c.inserted))),
            format!("lines={}", starts.join(",")),
            format!("mi={}", list(&self.matches)),
            format!("mw={}", list(&whole)),
            format!("selected={}", hex(&self.code.selected_text())),
            format!("brackets={brackets}"),
            format!("pair={around}"),
            format!("u1={}", pair(self.code.unit(1, at))),
            format!("u2={}", pair(self.code.unit(2, at))),
            format!("u3={}", pair(self.code.unit(3, at))),
        ]
        .join(" ")
    }

    fn run(&mut self, parts: &[&str]) -> String {
        match parts[0] {
            "S" => {
                self.code = CodeBuffer::new(&unhex(parts[2]), syntax(parts[1]));
                self.query = unhex(parts[3]);
                self.matches = CodeMatches::new(&self.query, &self.code);
            }
            "sel" => self.code.select(self.range(parts[1], parts[2])),
            "type" => self.code.type_text(&unhex(parts[1])),
            "nl" => self.code.newline(),
            "indent" => self.code.indent(),
            "ins" => {
                let range = self.range(parts[2], parts[3]);
                self.code.insert(&unhex(parts[1]), Some(range));
            }
            "insel" => self.code.insert(&unhex(parts[1]), None),
            "del" => self.code.delete(movement(parts[1])),
            "mov" => self.code.move_caret(movement(parts[1]), parts[2] == "1"),
            "head" => {
                let to = self.fraction(parts[1]);
                self.code.move_head(to, parts[2] == "1");
            }
            "cmt" => self.code.toggle_comment(),
            "snip" => self.code.insert_snippet(&unhex(parts[1]), None),
            "imp" => self.code.import_library(&unhex(parts[1])),
            "undo" => self.code.undo(),
            "redo" => self.code.redo(),
            "reset" => {
                self.code.reset(&unhex(parts[1]));
                self.matches = CodeMatches::new(&self.query, &self.code);
            }
            _ => {}
        }
        self.state()
    }
}

fn pure(parts: &[&str]) -> String {
    match parts[1] {
        "caret" => CodeTyping::caret_in_inserted(&unhex(parts[2])).map_or("-".into(), |at| at.to_string()),
        "lines" => CodeLineChanges::lines(&unhex(parts[2]), &unhex(parts[3])).iter().map(usize::to_string).collect::<Vec<_>>().join(","),
        "json" => {
            let items: Vec<String> = parts[4].split(',').filter(|part| *part != "-").map(unhex).collect();
            let (range, kept) = CodeJsonCompletion::complete(&unhex(parts[2]), parts[3].parse().unwrap_or(0), &items, |item| item.as_str());
            format!("{} {}", pair(range), kept.iter().map(|label| hex(label)).collect::<Vec<_>>().join(","))
        }
        "diag" => {
            let diagnostics: Vec<Diagnostic> = parts[3..]
                .chunks(3)
                .filter(|chunk| chunk.len() == 3)
                .map(|chunk| Diagnostic { line: number(chunk[0]), column: number(chunk[1]), message: "m".into(), is_error: chunk[2] == "1" })
                .collect();
            let marks = CodeDiagnosticMarks::new(&diagnostics, &unhex(parts[2]));
            let shown: Vec<String> =
                marks.marks().iter().map(|mark| format!("{},{},{}", mark.line, mark.column, pair(mark.range))).collect();
            let lines: Vec<String> = marks.lines().iter().map(|(line, error)| format!("{line}:{}", u8::from(*error))).collect();
            format!("{} {} {}", shown.join(";"), lines.join(","), marks.error_line().map_or("-".into(), |line| line.to_string()))
        }
        _ => "?".into(),
    }
}

fn main() {
    let code = CodeBuffer::default();
    let matches = CodeMatches::new("", &code);
    let mut driver = Driver { code, matches, query: String::new() };
    let mut out = std::io::BufWriter::new(std::io::stdout().lock());
    for line in std::io::stdin().lock().lines().map_while(Result::ok) {
        let parts: Vec<&str> = line.split(' ').filter(|part| !part.is_empty()).collect();
        let Some(first) = parts.first() else { continue };
        let answer = if *first == "P" { pure(&parts) } else { driver.run(&parts) };
        let _ = writeln!(out, "{answer}");
    }
}
