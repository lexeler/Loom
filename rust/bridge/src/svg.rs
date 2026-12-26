#![forbid(unsafe_code)]

use crate::{LoomBridgeAnswer, bytes};
use loom_svg::{Limits, compile_counting};

const DRAWN: u8 = 0;
const REFUSED: u8 = 1;

fn limits_of(numbers: &[u64]) -> Option<Limits> {
    let [nodes, points, stops, depth, gradients, clips, dash, source, uses] = numbers else {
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
    let mut out = vec![if result.is_ok() { DRAWN } else { REFUSED }];
    out.extend_from_slice(&(steps as u64).to_le_bytes());
    match result {
        Ok(done) => {
            put(&mut out, &done.vector.encoded());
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
        let source = "<svg viewBox='0 0 10 10'><rect width='5' height='5' fill='red'/><text/></svg>";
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
}
