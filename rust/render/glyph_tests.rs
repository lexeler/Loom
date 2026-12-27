use super::super::Paragraphs;
use super::*;
use std::fmt::Write;

const TEXTS: [&str; 16] = [
    "",
    " ",
    "8",
    "Ag",
    "café",
    "ЙДÉÇ",
    "A\0B",
    "a\r\nb\nc",
    "مرحبا 42!",
    "ab אב! ג",
    "字 形",
    "การทดสอบ",
    "😀a\u{301}",
    "a\tb",
    "אב 10 (Z)",
    "fiffl",
];

fn face(size: f32) -> Face<'static> {
    Face {
        family: ".SystemUIFont",
        size,
        weight: 400.,
        flags: 0,
        color: u32::MAX,
    }
}

#[test]
fn a_glyph_mask_needs_no_window() {
    std::thread::spawn(|| {
        assert!(text::system().is_none() && text::platform().is_none());
        for scale in [1., 2.] {
            let mask = face(20.).mask("Ag", scale, 0.25).unwrap().unwrap();
            assert_eq!(mask.bytes.len(), mask.width * mask.height);
            assert!(mask.bytes.iter().any(|&value| value != 0));
            assert!(text::system().is_none() && text::platform().is_none());
        }
    })
    .join()
    .unwrap();
}

fn row(source: &str, face: Face<'_>, paragraphs: &mut Paragraphs) -> String {
    let metric = face.metrics().unwrap();
    let mut row = format!(
        "{} {} b",
        f64::from(metric.ascent).to_bits(),
        f64::from(metric.descent).to_bits()
    );
    let mut breaks = Vec::new();
    line_breaks(source, &mut breaks).unwrap();
    for point in breaks {
        write!(row, " {point}").unwrap()
    }
    row.push_str(" l");
    let mut levels = Vec::new();
    reading_parts(source, &mut levels).unwrap();
    for part in levels {
        write!(row, " {} {} {}", part.end, part.level, part.paragraph).unwrap()
    }
    row.push_str(" c");
    let clusters = paragraphs.clusters(source, face, 0., true).unwrap();
    for c in clusters.iter() {
        write!(
            row,
            " {} {} {} {}",
            c.start,
            c.length,
            c.advance.to_bits(),
            u8::from(c.color)
        )
        .unwrap()
    }
    for scale in [1., 1.5, 2.] {
        row.push_str(" m");
        if let Some(m) = face.mask(source, scale, 0.25).unwrap() {
            write!(row, " {} {} {} {}", m.x, m.y, m.width, m.height).unwrap();
            for value in m.bytes {
                write!(row, " {value}").unwrap()
            }
        }
    }
    row
}

#[test]
#[ignore = "requires Swift HostTextShaper results on the same operating system"]
fn swift_shaper_matches_rust() {
    let borrowed = text::loom_ink_begin();
    let mut paragraphs = Paragraphs::default();
    let source = std::fs::read_to_string(std::env::var_os("LOOM_GLYPH_BITS").unwrap()).unwrap();
    let mut lines = source.lines();
    let mut differences = Vec::new();
    for size in [14., 23.5, 34.] {
        for sample in TEXTS {
            let actual = row(sample, face(size), &mut paragraphs);
            let expected = lines.next().unwrap();
            if actual != expected {
                let first = actual
                    .bytes()
                    .zip(expected.bytes())
                    .take_while(|(a, b)| a == b)
                    .count();
                let part = |s: &str| {
                    s[first.saturating_sub(10)..]
                        .chars()
                        .take(38)
                        .collect::<String>()
                };
                differences.push((sample, size, first, part(&actual), part(expected)));
            }
        }
    }
    if borrowed {
        text::loom_ink_end()
    }
    assert!(lines.next().is_none());
    assert!(
        differences.is_empty(),
        "{} rows, first {:?}",
        differences.len(),
        differences.first()
    );
}

#[test]
fn same_metrics_levels_breaks_and_ink_off_thread() {
    fn sample() -> Vec<String> {
        let borrowed = text::loom_ink_begin();
        let mut paragraphs = Paragraphs::default();
        let result = TEXTS
            .into_iter()
            .map(|s| row(s, face(28.), &mut paragraphs))
            .collect();
        if borrowed {
            text::loom_ink_end()
        }
        result
    }
    let own = sample();
    let other = std::thread::spawn(sample).join().unwrap();
    for (i, (a, b)) in own.iter().zip(other).enumerate() {
        assert!(a == &b, "sample {i}")
    }
}

#[test]
fn masks_have_a_clear_edge_and_independent_coverage() {
    let borrowed = text::loom_ink_begin();
    let mut cache = GlyphMasks::default();
    let mut paragraphs = Paragraphs::default();
    let mut seen = Vec::new();
    let face = Face {
        weight: 700.,
        ..face(34.)
    };
    for digit in 0..10 {
        let source = digit.to_string();
        let advance = paragraphs
            .clusters(&source, face, 0., true)
            .unwrap()
            .iter()
            .map(|c| f64::from(c.advance))
            .sum();
        let mask = cache.make(&source, face, 2., advance).unwrap().unwrap();
        assert!(Rc::ptr_eq(
            &mask,
            &cache.make(&source, face, 2., advance).unwrap().unwrap()
        ));
        assert_eq!(mask.bytes.len(), mask.width * mask.height);
        assert!(mask.bytes.iter().any(|&b| b > 250));
        assert!((mask.frame.x + mask.frame.width / 2.).abs() <= 5.);
        assert!((mask.frame.y + mask.frame.height - 1.5).abs() <= 1.5);
        assert!((mask.frame.height - 27.).abs() <= 4.);
        assert_eq!(mask.width as f64, mask.frame.width * 2.);
        for (i, row) in mask.bytes.chunks_exact(mask.width).enumerate() {
            assert_eq!((row[0], row[row.len() - 1]), (0, 0));
            if i == 0 || i + 1 == mask.height {
                assert!(row.iter().all(|&v| v == 0))
            }
        }
        assert!(!seen.iter().any(|m: &Rc<GlyphMask>| m.bytes == mask.bytes));
        seen.push(mask);
    }
    let a = cache.make("8", face, 1., 20.).unwrap().unwrap();
    let b = cache.make("8", face, 3., 20.).unwrap().unwrap();
    assert!(((b.height - 5) as f64 - (a.height - 5) as f64 * 3.).abs() <= 6.);
    let mid = |m: &GlyphMask| {
        [
            m.frame.x + m.frame.width / 2.,
            m.frame.y + m.frame.height / 2.,
        ]
    };
    for (x, y) in mid(&a).into_iter().zip(mid(&b)) {
        assert!((x - y).abs() <= 1.5)
    }
    assert!(cache.make(" ", face, 2., 0.).unwrap().is_none());
    assert!(cache.make("8", face, 9., 0.).unwrap().is_none());
    for i in 0..75 {
        cache.make("8", face, 1., i as f64).unwrap();
    }
    assert!(cache.masks.len() <= 64);
    if borrowed {
        text::loom_ink_end()
    }
}

#[test]
fn a_feature_of_the_font_changes_the_mask() {
    let borrowed = text::loom_ink_begin();
    let base = Face {
        family: "IBM Plex Sans",
        ..face(34.)
    };
    text::system()
        .unwrap()
        .add_fonts(vec![
            include_bytes!("../../Devkit/gpui/fonts/IBMPlexSans-Regular.ttf")
                .as_slice()
                .into(),
        ])
        .unwrap();
    set_features(917, &["ss01"]).unwrap();
    let normal = base.mask("a", 2., 0.).unwrap().unwrap();
    let changed = Face {
        flags: 917 << 16,
        ..base
    }
    .mask("a", 2., 0.)
    .unwrap()
    .unwrap();
    assert_ne!(normal.bytes, changed.bytes);
    if borrowed {
        text::loom_ink_end()
    }
}

#[test]
fn letters_are_centered_by_their_ink() {
    use super::super::{Row, ShapedText, Span};
    use crate::desktop::runtime_render::{
        Capture, Command, DisplayList, Revision, TableRange, TextLine,
    };
    let _guard = crate::desktop::media::tests::exclusive();
    let mut capture = Capture::open(60., 40., 2.).unwrap();
    for (i, s) in ["A", "g", "Ag", "-", "x."].into_iter().enumerate() {
        let face = Face {
            weight: 700.,
            ..face(20.)
        };
        let mask = face.mask(s, 2., 0.).unwrap().unwrap();
        let [x, y] = mask
            .centered_baseline(
                Frame {
                    width: 60.,
                    height: 40.,
                    ..Default::default()
                },
                2.,
            )
            .unwrap();
        let bytes = TableRange {
            start: 0,
            count: s.len() as u32,
        };
        let span = Span {
            bytes,
            face,
            gap: 0.,
            kern: 0.,
            attachment: None,
        };
        let shaped = ShapedText::prepare(s, face, &[span], &[Row { bytes, cut: None }]).unwrap();
        let line = TextLine {
            block: shaped.handle(),
            line: 0,
            x: x as f32,
            baseline: y as f32,
            scale: 1.,
            opacity: 1.,
            tint: None,
        };
        let list = DisplayList {
            commands: &[Command::Text(0)],
            text: &[line],
            ..Default::default()
        };
        let image = capture
            .render(
                Revision {
                    session: 1,
                    display: i as u64,
                    resources: 0,
                },
                list,
            )
            .unwrap()
            .unwrap();
        let (mut left, mut top, mut right, mut bottom) = (120, 80, 0, 0);
        for (x, y, p) in image.enumerate_pixels() {
            if p.0[3] > 20 {
                left = left.min(x);
                right = right.max(x);
                top = top.min(y);
                bottom = bottom.max(y);
            }
        }
        assert!(left <= right && top <= bottom);
        assert!(
            (f64::from(left + right) / 2. - 59.5).abs() <= 2.,
            "{s} x {left} {right}"
        );
        assert!(
            (f64::from(top + bottom) / 2. - 39.5).abs() <= 2.,
            "{s} y {top} {bottom}"
        );
    }
}
