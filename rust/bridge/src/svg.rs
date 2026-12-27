#![forbid(unsafe_code)]

use crate::{LoomBridgeAnswer, bytes};
use loom_svg::{Limits, compile_counting};

const DRAWN: u8 = 0;
const REFUSED: u8 = 1;

fn limits_of(numbers: &[u64]) -> Option<Limits> {
    let [
        nodes,
        points,
        stops,
        depth,
        gradients,
        clips,
        dash,
        source,
        uses,
    ] = numbers
    else {
        return None;
    };
    let number = |value: &u64| usize::try_from(*value).ok();
    Some(Limits {
        max_nodes: number(nodes)?,
        max_points: number(points)?,
        max_stops: number(stops)?,
        max_depth: number(depth)?,
        max_gradients: number(gradients)?,
        max_clips: number(clips)?,
        max_dash: number(dash)?,
        max_source_bytes: number(source)?,
        max_use_depth: number(uses)?,
    })
}

fn put(out: &mut Vec<u8>, bytes: &[u8]) {
    out.extend_from_slice(&(bytes.len() as u64).to_le_bytes());
    out.extend_from_slice(bytes);
}

fn encode(source: &[u8], limits: &[u64]) -> Option<Vec<u8>> {
    let source = std::str::from_utf8(source).ok()?;
    let limits = limits_of(limits)?;
    let mut steps = 0;
    let result = compile_counting(source, &limits, &mut steps);
    let vector = result
        .as_ref()
        .map_or_else(|_| Vec::new(), |done| done.vector.encoded());
    let mut out = Vec::with_capacity(32 + vector.len());
    out.push(if result.is_ok() { DRAWN } else { REFUSED });
    out.extend_from_slice(&(steps as u64).to_le_bytes());
    match result {
        Ok(done) => {
            put(&mut out, &vector);
            out.extend_from_slice(&(done.warnings.len() as u64).to_le_bytes());
            for warning in &done.warnings {
                put(&mut out, warning.as_bytes());
            }
        }
        Err(error) => put(&mut out, error.message.as_bytes()),
    }
    Some(out)
}

pub(crate) fn compile(source: Option<&[u8]>, limits: Option<&[u64]>) -> LoomBridgeAnswer {
    bytes(|| encode(source?, limits?))
}

#[cfg(test)]
mod tests {
    use super::*;

    const APP: [u64; 9] = [50_000, 1_000_000, 256, 48, 4_096, 4_096, 32, 8 << 20, 8];

    fn take(out: &[u8], at: usize) -> (&[u8], usize) {
        let length = u64::from_le_bytes(out[at..at + 8].try_into().unwrap()) as usize;
        (&out[at + 8..at + 8 + length], at + 8 + length)
    }

    #[test]
    fn a_picture_comes_back_with_its_steps_and_warnings() {
        let source =
            "<svg viewBox='0 0 10 10'><rect width='5' height='5' fill='red'/><text/></svg>";
        let mut steps = 0;
        let expected = compile_counting(source, &Limits::APP, &mut steps).unwrap();
        assert!(!expected.warnings.is_empty());
        let out = encode(source.as_bytes(), &APP).unwrap();
        assert_eq!(out[0], DRAWN);
        assert_eq!(out[1..9], (steps as u64).to_le_bytes());
        let (vector, mut at) = take(&out, 9);
        assert_eq!(vector, expected.vector.encoded());
        let count = u64::from_le_bytes(out[at..at + 8].try_into().unwrap());
        at += 8;
        let mut warnings = Vec::new();
        for _ in 0..count {
            let (warning, next) = take(&out, at);
            warnings.push(String::from_utf8(warning.to_vec()).unwrap());
            at = next;
        }
        assert_eq!((warnings, at), (expected.warnings, out.len()));
    }

    #[test]
    fn a_refusal_carries_its_message() {
        let out = encode(b"<html/>", &APP).unwrap();
        assert_eq!(out[0], REFUSED);
        let (message, end) = take(&out, 9);
        assert_eq!(message, b"the root element is <html>, not <svg>");
        assert_eq!(end, out.len());
    }

    #[test]
    fn limits_and_text_that_cannot_be_read_are_refused_at_the_border() {
        assert!(encode(b"<svg/>", &APP[..8]).is_none());
        assert!(encode(&[0xff, 0xfe], &APP).is_none());
    }

    const OWN: [u64; 9] = [12, 64, 3, 6, 2, 4, 8, 4096, 5];
    const SQUARE: &str = r#"<rect width="1" height="1"/>"#;

    fn said(numbers: &[u64; 9], source: &str) -> String {
        let out = encode(source.as_bytes(), numbers).unwrap();
        if out[0] == REFUSED {
            return String::from_utf8(take(&out, 9).0.to_vec()).unwrap();
        }
        let (_, mut at) = take(&out, 9);
        let count = u64::from_le_bytes(out[at..at + 8].try_into().unwrap());
        at += 8;
        let mut warnings = Vec::new();
        for _ in 0..count {
            let (warning, next) = take(&out, at);
            warnings.push(String::from_utf8(warning.to_vec()).unwrap());
            at = next;
        }
        warnings.join("\n")
    }

    fn page(body: &str) -> String {
        format!(r#"<svg viewBox="0 0 9 9">{body}</svg>"#)
    }

    fn gradient(id: usize, stops: usize) -> String {
        format!(
            r#"<linearGradient id="g{id}">{}</linearGradient><rect width="1" height="1" fill="url(#g{id})"/>"#,
            r#"<stop offset="0"/>"#.repeat(stops)
        )
    }

    fn clipped(count: usize) -> String {
        (0..count)
            .map(|i| format!(r#"<clipPath id="c{i}">{SQUARE}</clipPath><rect width="1" height="1" clip-path="url(#c{i})"/>"#))
            .collect()
    }

    fn uses(count: usize) -> String {
        let groups: String = (1..count)
            .map(|i| format!(r##"<g id="u{i}"><use href="#u{}"/></g>"##, i + 1))
            .collect();
        format!(
            r##"<defs>{groups}<rect id="u{count}" width="1" height="1"/></defs><use href="#u1"/>"##
        )
    }

    fn at_each_limit(numbers: &[u64; 9]) -> Vec<String> {
        let exact = {
            let empty = page("").len();
            format!(
                r#"<svg viewBox="0 0 9 9">{}</svg>"#,
                " ".repeat(4096 - empty)
            )
        };
        let nested = |n: usize| page(&format!("{}{}", "<g>".repeat(n), "</g>".repeat(n)));
        let cases = [
            (
                "nodes",
                page(&SQUARE.repeat(12)),
                page(&SQUARE.repeat(13)),
                "more than 12 drawn elements",
            ),
            (
                "points",
                page(&format!(r#"<path d="M0 0{}"/>"#, "l1 1".repeat(63))),
                page(&format!(r#"<path d="M0 0{}"/>"#, "l1 1".repeat(64))),
                "path data has an error; drawn up to it",
            ),
            (
                "stops",
                page(&gradient(0, 3)),
                page(&gradient(0, 4)),
                "a gradient has more than 3 stops",
            ),
            (
                "depth",
                nested(20),
                nested(21),
                "elements nested deeper than 22",
            ),
            (
                "gradients",
                page(&(gradient(0, 2) + &gradient(1, 2))),
                page(&(gradient(0, 2) + &gradient(1, 2) + &gradient(2, 2))),
                "more than 2 gradients",
            ),
            (
                "clips",
                page(&clipped(4)),
                page(&clipped(5)),
                "more than 4 clip paths",
            ),
            (
                "dash",
                page(r#"<path d="M0 0H9" stroke="red" stroke-dasharray="1 2 3 4 5 6 7 8"/>"#),
                page(r#"<path d="M0 0H9" stroke="red" stroke-dasharray="1 2 3 4 5 6 7 8 9 10"/>"#),
                "stroke-dasharray longer than 8 is cut",
            ),
            (
                "source",
                exact.clone(),
                format!("{exact} "),
                "document is larger than 4096 bytes",
            ),
            (
                "use depth",
                page(&uses(5)),
                page(&uses(6)),
                "<use> nested deeper than 5",
            ),
        ];
        let mut wrong = Vec::new();
        for (name, inside, over, text) in cases {
            let (before, after) = (said(numbers, &inside), said(numbers, &over));
            if before != "" || after != text {
                wrong.push(format!("{name}: {before:?} then {after:?}"));
            }
        }
        wrong
    }

    #[test]
    fn each_of_the_nine_limits_stops_where_its_own_text_says() {
        assert_eq!(at_each_limit(&OWN), Vec::<String>::new());
        for first in 0..9 {
            for second in first + 1..9 {
                let mut swapped = OWN;
                swapped.swap(first, second);
                assert!(!at_each_limit(&swapped).is_empty(), "{first} and {second}");
            }
        }
    }
}
