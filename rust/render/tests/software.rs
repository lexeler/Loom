#![forbid(unsafe_code)]

use loom_compiler::{Options, libraries::Libraries};
use loom_render::{
    Frame,
    list::{BoxShape, Command, Cutout, DisplayList, Error, Layer, Quad, Surface, TextLine},
    runtime::{Display, Grid, PageLayout, RuntimeFrame, Size},
    scene_drawing::SceneDrawing,
    software::{GlyphMask, GlyphSource, PaintError, paint, paint_with_text},
};
use loom_runtime::{
    binary::DecodeProfile,
    display::Scene,
    document::decode,
    layout::{
        engine::TextAnswer,
        page::{TextHost, TextItem},
    },
    model::Trust,
    session::Session,
};

struct Boxes;
impl TextHost for Boxes {
    fn text(&mut self, _: TextItem<'_>, _: f64) -> TextAnswer {
        panic!("unexpected text")
    }
    fn image(&mut self, _: &str) -> Size {
        panic!("unexpected image")
    }
}

fn surface(scale: f32) -> Surface {
    Surface {
        width: 8.,
        height: 6.,
        scale,
        effects: true,
    }
}

fn frame() -> Frame {
    Frame {
        x: 0.,
        y: 0.,
        width: 8.,
        height: 6.,
    }
}

fn page(source: &str, width: usize, height: usize) -> PageLayout {
    let options = Options {
        trust: loom_compiler::Trust::App,
        prelude: None,
        libraries: &Libraries::standard(),
        resolver: None,
        source_id: None,
        lints: false,
        pixels: false,
    };
    let bytes = loom_compiler::compile(source, &options)
        .unwrap()
        .document
        .encoded()
        .unwrap();
    let mut session =
        Session::open(decode(&bytes, DecodeProfile::Bundled).unwrap(), Trust::App).unwrap();
    let mut page = PageLayout::default();
    let size = Size {
        width: width as f64,
        height: height as f64,
    };
    page.show(&mut session, &mut Boxes, size).unwrap();
    page
}

fn snapshot(
    page: &mut PageLayout,
    width: usize,
    height: usize,
    scale: usize,
) -> loom_render::picture_layer::PictureLayer {
    let size = Size {
        width: width as f64,
        height: height as f64,
    };
    let frame = Frame {
        width: size.width,
        height: size.height,
        ..Default::default()
    };
    let surface = Surface {
        width: width as f32,
        height: height as f32,
        ..surface(scale as f32)
    };
    let grid = Grid {
        backing: scale as f64,
        ..Grid::default()
    };
    let mut scene = Scene::default();
    page.scene(size, grid, &mut scene);
    let drawing = SceneDrawing::new(&scene, frame, &(), &Display::default()).unwrap();
    paint(surface, drawing.list(), &drawing.content).unwrap()
}

fn differences(pixels: &[u8], reference: &mut &[u8], over_white: bool) -> String {
    let (sample, rest) = reference.split_at(pixels.len());
    *reference = rest;
    let mut changed = 0;
    let mut max = [0; 4];
    for (&[b, g, r, a], expected) in pixels
        .as_chunks::<4>()
        .0
        .iter()
        .zip(sample.as_chunks::<4>().0)
    {
        let actual = if over_white {
            [r + (255 - a), g + (255 - a), b + (255 - a), 255]
        } else {
            [r, g, b, a]
        };
        changed += usize::from(actual != *expected);
        for i in 0..4 {
            max[i] = max[i].max(actual[i].abs_diff(expected[i]));
        }
    }
    let [r, g, b, a] = max;
    format!("{changed}/{r},{g},{b},{a}")
}

#[test]
fn boxes_against_desktop_and_mac_snapshots_at_both_scales() {
    let mut desktop = include_bytes!("../proof/software/desktop.rgba").as_slice();
    let mut mac = include_bytes!("../proof/software/mac.rgba").as_slice();
    for case in include_str!("../proof/software/pages.txt")
        .trim()
        .split("\n\n")
    {
        let (header, source) = case.split_once('\n').unwrap();
        let mut fields = header.split_whitespace();
        let name = fields.next().unwrap();
        let width = fields.next().unwrap().parse::<usize>().unwrap();
        let height = fields.next().unwrap().parse::<usize>().unwrap();
        let mut page = page(source, width, height);
        let [[desktop1, mac1], [desktop2, mac2]] = [1, 2].map(|scale| {
            let image = snapshot(&mut page, width, height, scale);
            assert_eq!(image.bgra().len(), width * height * scale * scale * 4);
            [
                differences(image.bgra(), &mut desktop, false),
                differences(image.bgra(), &mut mac, true),
            ]
        });
        assert_eq!(
            [desktop1, desktop2, mac1, mac2],
            fields.collect::<Vec<_>>().as_slice(),
            "{name}"
        );
    }
    assert!(desktop.is_empty() && mac.is_empty());
}

fn example(name: &str) -> PageLayout {
    let source = include_str!("../proof/software/pages.txt")
        .split("\n\n")
        .find_map(|case| {
            let (header, source) = case.split_once('\n')?;
            (header.split_whitespace().next()? == name).then_some(source)
        })
        .unwrap();
    page(source, 8, 6)
}

#[test]
fn only_the_rounded_clip_snaps_the_box_and_border_inside_it() {
    let plain = snapshot(&mut example("fractional-box"), 8, 6, 1);
    let clipped = snapshot(&mut example("fractional-box-in-rounded-clip"), 8, 6, 1);
    let row = |image: &loom_render::picture_layer::PictureLayer| {
        let pixels = image.bgra().as_chunks::<4>().0;
        [pixels[17], pixels[21], pixels[22]]
    };
    assert_eq!(
        row(&plain),
        [[0, 128, 127, 255], [0, 255, 0, 255], [0, 128, 64, 192]]
    );
    assert_eq!(row(&clipped), [[0, 0, 255, 255], [0, 255, 0, 255], [0; 4]]);
}

#[test]
fn clipped_page_fades_once_after_the_border_and_overlapping_fills() {
    let mut page = example("boxes");
    for scale in [1, 2] {
        let image = snapshot(&mut page, 8, 6, scale);
        let pixels = image.bgra().as_chunks::<4>().0;
        assert_eq!(pixels.len(), 8 * 6 * scale * scale);
        let at = |x: usize, y: usize| pixels[y * scale * 8 * scale + x * scale];
        assert_eq!(at(3, 0), [0, 128, 0, 128]);
        assert_eq!(at(1, 3), [0, 0, 128, 128]);
        assert_eq!(at(3, 3), [128, 0, 0, 128]);
        assert_eq!(at(7, 3), [0, 128, 0, 128]);
        assert!(pixels.iter().all(|p| p[3] <= 128));
        assert!(pixels[0][3] < 128);
        if scale == 2 {
            assert_eq!(pixels[0], [0; 4]);
        }
    }
}

#[test]
fn invalid_lists_and_missing_text_are_not_blank_pictures() {
    let mut list = DisplayList {
        commands: &[Command::Quad(0)],
        ..Default::default()
    };
    let content = Display::default();
    assert_eq!(
        paint(surface(1.), list, &content).err(),
        Some(PaintError::Invalid(Error::Index))
    );
    list.commands = &[
        Command::Group {
            layer: 0,
            children: 1,
        },
        Command::Text(0),
    ];
    list.layers = &[Layer::Opacity(0.)];
    list.text = &[TextLine {
        block: 0,
        line: 0,
        x: 0.,
        baseline: 0.,
        scale: 1.,
        opacity: 1.,
        tint: None,
    }];
    assert_eq!(
        paint(surface(1.), list, &content).err(),
        Some(PaintError::Unsupported("text"))
    );
    assert_eq!(
        paint(surface(f32::NAN), list, &content).err(),
        Some(PaintError::Invalid(Error::Surface))
    );
}

struct Letters;

impl GlyphSource for Letters {
    fn masks(
        &self,
        line: TextLine,
        scale: f32,
        draw: &mut dyn FnMut(GlyphMask<'_>) -> Result<(), PaintError>,
    ) -> Result<(), PaintError> {
        assert_eq!((line.block, line.line), (27, 3));
        assert_eq!(scale, 2.);
        draw(GlyphMask {
            origin: [
                (line.x * scale) as i32 - 1,
                (line.baseline * scale) as i32 - 1,
            ],
            width: 3,
            coverage: &[255, 0, 128, 128, 255, 0],
            rgba: [1., 0., 0., line.opacity],
        })
    }
}

fn letter() -> TextLine {
    TextLine {
        block: 27,
        line: 3,
        x: 0.,
        baseline: 1.,
        scale: 1.,
        opacity: 0.5,
        tint: None,
    }
}

#[test]
fn shaped_line_clips_at_the_left_edge_and_keeps_coverage() {
    let list = DisplayList {
        commands: &[Command::Text(0)],
        text: &[letter()],
        ..Default::default()
    };
    let frame = RuntimeFrame {
        display: &Display::default(),
        resources: &(),
    };
    let image = paint_with_text(surface(2.), list, frame, &Letters).unwrap();
    let pixels = image.bgra().as_chunks::<4>().0;
    for (i, &pixel) in pixels.iter().enumerate() {
        let alpha = match i {
            17 => 64,
            32 => 128,
            _ => 0,
        };
        assert_eq!(pixel, [0, 0, alpha, alpha], "{i}");
    }
}

#[test]
fn malformed_glyph_masks_are_refused_even_beyond_the_clip() {
    struct Mask(usize, usize, f32);
    impl GlyphSource for Mask {
        fn masks(
            &self,
            _: TextLine,
            _: f32,
            draw: &mut dyn FnMut(GlyphMask<'_>) -> Result<(), PaintError>,
        ) -> Result<(), PaintError> {
            draw(GlyphMask {
                origin: [i32::MAX, i32::MIN],
                width: self.0,
                coverage: &[255; 4097][..self.1],
                rgba: [1., 0., 0., self.2],
            })
        }
    }

    let list = DisplayList {
        commands: &[Command::Text(0)],
        text: &[letter()],
        ..Default::default()
    };
    let frame = RuntimeFrame {
        display: &Display::default(),
        resources: &(),
    };
    let draw = |mask: &Mask| paint_with_text(surface(1.), list, frame, mask);
    for (mask, error) in [
        (Mask(0, 0, 1.), Error::Resource),
        (Mask(2, 3, 1.), Error::Resource),
        (Mask(1, 1, -0.5), Error::Resource),
        (Mask(1, 1, f32::NAN), Error::Resource),
        (Mask(1, 4097, 1.), Error::Limit),
        (Mask(4097, 4097, 1.), Error::Limit),
    ] {
        assert_eq!(draw(&mask).err(), Some(PaintError::Invalid(error)));
    }
    let image = draw(&Mask(4096, 4096, 1.)).unwrap();
    assert!(image.bgra().iter().all(|&b| b == 0));
}

#[test]
fn runtime_letters_keep_layer_opacity_and_refuse_missing_text_effects() {
    use loom_render::{
        TableRange,
        page_text::{QuoteBox, TextBackground, TextLayer},
        quote_bar::QuoteBar,
        runtime::{Align, Bindings, DisplayLayer, Op, Rgba},
        search_icon::{IconMark, SearchIcon},
    };

    struct Labels(TextLine);
    impl Bindings for Labels {
        fn text(
            &self,
            _: &DisplayLayer,
            _: Frame,
            _: Rgba,
            _: Align,
        ) -> Result<&[TextLine], Error> {
            Ok(std::slice::from_ref(&self.0))
        }
    }

    struct Cached<'a>(TextLayer<'a>);
    impl Bindings for Cached<'_> {
        fn text_layer(&self, _: &DisplayLayer) -> Option<Result<TextLayer<'_>, Error>> {
            Some(Ok(self.0))
        }
    }

    let mut display = Display::default();
    display.layers.push(DisplayLayer {
        element: 0,
        instance: 0,
        frame: frame(),
        clip: frame(),
        opacity: 0.5,
        ops: 0,
    });
    display.ops.push(Op::Text {
        frame: frame(),
        color: [1.; 4],
        align: Align::Start,
    });
    let list = DisplayList {
        commands: &[Command::Layers(TableRange { start: 0, count: 1 })],
        ..Default::default()
    };
    let draw = |resources: &dyn Bindings| {
        paint_with_text(
            surface(2.),
            list,
            RuntimeFrame {
                display: &display,
                resources,
            },
            &Letters,
        )
    };
    assert_eq!(
        paint(surface(2.), list, &display).err(),
        Some(PaintError::Unsupported("text"))
    );
    let image = draw(&Labels(letter())).unwrap();
    assert_eq!(image.bgra().as_chunks::<4>().0[32], [0, 0, 64, 64]);
    let entry = TextLayer {
        lines: &[letter()],
        turns: &[],
        attachments: &[],
        icons: &[],
        backgrounds: &[],
        spoilers: &[],
        quotes: &[],
        clip: None,
    };
    assert_eq!(draw(&Cached(entry)).unwrap().bgra(), image.bgra());
    let backgrounds = [TextBackground {
        frame: frame(),
        radius: 0.,
        color: 0,
        covers_text: false,
    }];
    let spoilers = [frame()];
    let icons = [IconMark {
        frame: frame(),
        color: 0,
        icon: SearchIcon::Clear,
    }];
    let quotes = &[QuoteBox {
        frame: frame(),
        fill: 0,
        bar: QuoteBar::new([0.; 4], None, None),
        header: None,
    }];
    for (layer, reason) in [
        (
            TextLayer {
                backgrounds: &backgrounds,
                ..entry
            },
            "text background",
        ),
        (
            TextLayer {
                spoilers: &spoilers,
                ..entry
            },
            "text spoiler",
        ),
        (
            TextLayer {
                icons: &icons,
                ..entry
            },
            "text icon",
        ),
        (TextLayer { quotes, ..entry }, "text quote"),
    ] {
        assert_eq!(
            draw(&Cached(layer)).err(),
            Some(PaintError::Unsupported(reason))
        );
    }
}

#[test]
fn malformed_groups_and_out_of_range_geometry_are_rejected() {
    let content = Display::default();
    let group = DisplayList {
        commands: &[Command::Group {
            layer: 0,
            children: 1,
        }],
        layers: &[Layer::Opacity(0.5)],
        ..Default::default()
    };
    assert_eq!(
        paint(surface(1.), group, &content).err(),
        Some(PaintError::Invalid(Error::Group))
    );
    for scale in [0., -1., f32::INFINITY, f32::MAX] {
        assert_eq!(
            paint(surface(scale), DisplayList::default(), &content).err(),
            Some(PaintError::Invalid(Error::Surface))
        );
    }
    for width in [-1., f64::NAN, f64::MAX, f64::from(f32::MAX)] {
        let list = DisplayList {
            commands: &[Command::Quad(0)],
            quads: &[Quad {
                shape: BoxShape {
                    frame: Frame { width, ..frame() },
                    ..Default::default()
                },
                ..Default::default()
            }],
            ..Default::default()
        };
        assert_eq!(
            paint(surface(2.), list, &content).err(),
            Some(PaintError::Invalid(Error::Geometry))
        );
    }
}

#[test]
fn clips_trim_the_paint_without_moving_the_border() {
    let clip = Frame {
        x: 2.,
        y: 0.,
        width: 4.,
        height: 4.,
    };
    let shape = BoxShape {
        frame: frame(),
        ..Default::default()
    };
    let list = DisplayList {
        commands: &[
            Command::Group {
                layer: 0,
                children: 1,
            },
            Command::Quad(0),
        ],
        layers: &[Layer::Clip(clip)],
        quads: &[Quad {
            shape,
            color: 0xff0000ff,
            border_color: 0x0000ffff,
            border: 1.,
            ..Default::default()
        }],
        ..Default::default()
    };
    let image = paint(surface(1.), list, &Display::default()).unwrap();
    let pixels = image.bgra().as_chunks::<4>().0;
    for y in 0..6 {
        for x in 0..8 {
            let expected = if !(2..6).contains(&x) || y >= 4 {
                [0; 4]
            } else if y == 0 {
                [255, 0, 0, 255]
            } else {
                [0, 0, 255, 255]
            };
            assert_eq!(pixels[y * 8 + x], expected, "at {x}, {y}");
        }
    }
}

#[test]
fn straight_edges_keep_fractional_coverage_outside_rounded_clips() {
    let content = Display::default();
    for width in [0.5, 1.5] {
        let list = DisplayList {
            commands: &[Command::Quad(0)],
            quads: &[Quad {
                shape: BoxShape {
                    frame: frame(),
                    ..Default::default()
                },
                border: width,
                border_color: 0x00ff00ff,
                ..Default::default()
            }],
            ..Default::default()
        };
        for scale in [1, 2] {
            let image = paint(surface(scale as f32), list, &content).unwrap();
            let line = width * scale as f32;
            for (i, pixel) in image.bgra().as_chunks::<4>().0.iter().enumerate() {
                let (x, y) = (i % (8 * scale), i / (8 * scale));
                let across = (line - x.min(8 * scale - 1 - x) as f32).clamp(0., 1.);
                let down = (line - y.min(6 * scale - 1 - y) as f32).clamp(0., 1.);
                let alpha = ((across + down - across * down) * 255.).round() as u8;
                assert_eq!(*pixel, [0, alpha, 0, alpha], "{x},{y} at {scale}x");
            }
        }
    }
    let list = DisplayList {
        commands: &[
            Command::Group {
                layer: 0,
                children: 1,
            },
            Command::Quad(0),
        ],
        layers: &[Layer::Clip(Frame {
            width: 6.5,
            height: 4.5,
            ..Default::default()
        })],
        quads: &[Quad {
            shape: BoxShape {
                frame: frame(),
                ..Default::default()
            },
            color: 0xffffffff,
            ..Default::default()
        }],
        ..Default::default()
    };
    for scale in [1, 2] {
        let image = paint(surface(scale as f32), list, &content).unwrap();
        for (i, pixel) in image.bgra().as_chunks::<4>().0.iter().enumerate() {
            let (x, y) = (i % (8 * scale), i / (8 * scale));
            let across = (6.5 * scale as f32 - x as f32).clamp(0., 1.);
            let down = (4.5 * scale as f32 - y as f32).clamp(0., 1.);
            assert_eq!(
                *pixel,
                [(across * down * 255.).round() as u8; 4],
                "{x},{y} at {scale}x"
            );
        }
    }
}

fn reds(source: &str, scale: usize) -> Vec<(usize, usize)> {
    let image = snapshot(&mut page(source, 8, 6), 8, 6, scale);
    let (width, pixels) = (8 * scale, image.bgra().as_chunks::<4>().0);
    pixels
        .iter()
        .enumerate()
        .filter(|(_, p)| **p == [0, 0, 255, 255])
        .map(|(i, _)| (i % width, i / width))
        .collect()
}

fn square(modifier: &str) -> String {
    format!(
        "ZStack {{ Rect().frame(width: 4, height: 4).background(\"#FF0000\") }}.frame(width: 8, height: 6){modifier}"
    )
}

fn block(left: usize, top: usize, width: usize, height: usize) -> Vec<(usize, usize)> {
    (top..top + height)
        .flat_map(|y| (left..left + width).map(move |x| (x, y)))
        .collect()
}

#[test]
fn a_scaled_group_is_drawn_smaller_around_its_middle_at_both_scales() {
    assert_eq!(reds(&square(""), 1), block(2, 1, 4, 4));
    assert_eq!(reds(&square(".scale(0.5)"), 1), block(3, 2, 2, 2));
    assert_eq!(reds(&square(".scale(0.5)"), 2), block(6, 4, 4, 4));
    // Doubled, the square reaches past the picture; the outer pixels sample
    // the clear neighbour of the layer and stay partly covered.
    assert_eq!(reds(&square(".scale(2)"), 1), block(1, 0, 6, 6));
}

#[test]
fn a_turned_square_stays_a_square_and_a_collapsed_group_shows_nothing() {
    for scale in [1, 2] {
        assert_eq!(reds(&square(".rotation(90)"), scale), reds(&square(""), scale));
        assert_eq!(reds(&square(".rotation(180)"), scale), reds(&square(""), scale));
        assert_eq!(reds(&square(".scale(0)"), scale), vec![]);
    }
}

#[test]
fn a_group_that_is_moved_out_of_its_clip_is_cut_by_the_clip() {
    let clipped = "ZStack { ZStack { Rect().frame(width: 4, height: 4).background(\"#FF0000\") }.frame(width: 8, height: 6).scale(2) }.frame(width: 8, height: 6).clip()";
    assert_eq!(reds(clipped, 1), block(1, 0, 6, 6));
    let inner = "ZStack { ZStack { ZStack { Rect().frame(width: 4, height: 4).background(\"#FF0000\") }.frame(width: 8, height: 6).scale(2) }.frame(width: 6, height: 4).clip() }.frame(width: 8, height: 6)";
    // The inner box starts at the clip's left edge, so its soft first column stays
    // soft, and nothing is left outside the 6 x 4 clip.
    assert_eq!(reds(inner, 1), block(2, 1, 5, 4));
}

const CROP: [usize; 2] = [120, 100];

/// The middle of a 400 x 700 page at 2x, straight RGBA over white.
fn middle(image: &loom_render::picture_layer::PictureLayer) -> Vec<u8> {
    let (width, height) = (800, 1400);
    let (left, top) = ((width - CROP[0]) / 2, (height - CROP[1]) / 2);
    let pixels = image.bgra().as_chunks::<4>().0;
    let mut out = Vec::new();
    for y in top..top + CROP[1] {
        for x in left..left + CROP[0] {
            let [b, g, r, a] = pixels[y * width + x];
            out.extend([r + (255 - a), g + (255 - a), b + (255 - a), 255]);
        }
    }
    out
}

#[test]
fn transformed_groups_against_the_mac_snapshots_at_2x() {
    let mut mac = include_bytes!("../proof/software/mac_layers.rgba").as_slice();
    let mut seen = Vec::new();
    for case in include_str!("../proof/software/layers.txt").trim().split("\n\n") {
        let (name, source) = case.split_once('\n').unwrap();
        let image = snapshot(&mut page(source, 400, 700), 400, 700, 2);
        let actual = middle(&image);
        let (expected, rest) = mac.split_at(actual.len());
        mac = rest;
        let mut changed = 0;
        let mut max = 0;
        for (a, b) in actual.as_chunks::<4>().0.iter().zip(expected.as_chunks::<4>().0) {
            changed += usize::from(a != b);
            max = max.max((0..3).map(|i| a[i].abs_diff(b[i])).max().unwrap());
        }
        seen.push(format!("{name} {changed}/{max}"));
    }
    assert!(mac.is_empty());
    assert_eq!(
        seen,
        [
            "scale-half 0/0",
            "scale-three-quarters 180/1",
            "scale-one-and-a-half 720/31",
            "turn-quarter 0/0",
            "turn-thirty 295/46",
            "turn-and-scale 268/55",
            "rounded-scaled 260/28",
            "two-boxes-turned 720/76",
            "mask-box 92/23",
            "mask-faded 0/0",
        ]
    );
}

/// The alpha along the middle row of a picture at 2x, from the left edge.
fn alpha_row(source: &str, row: usize) -> Vec<u8> {
    let image = snapshot(&mut page(source, 8, 6), 8, 6, 2);
    image.bgra().as_chunks::<4>().0[row * 16..(row + 1) * 16].iter().map(|p| p[3]).collect()
}

#[test]
fn a_blurred_group_spreads_by_a_gaussian_of_sigma_points() {
    // A box whose right edge is a step between pixel 11 and 12 (6 points at
    // 2x); sigma 0.5 points is 1 pixel, and the edge reads the kernel of rust/pixels.
    let source = |blur: &str| format!("ZStack {{ Rect().frame(width: 6, height: 6).background(\"#FF0000\") }}.frame(width: 8, height: 6).alignment(.leading){blur}");
    let sharp = alpha_row(&source(""), 6);
    assert_eq!(&sharp[..12], &[255; 12]);
    assert_eq!(&sharp[12..], &[0; 4]);
    let soft = alpha_row(&source(".blur(0.5)"), 6);
    let kernel = loom_pixels::kernel(1.);
    let reach = kernel.len() / 2;
    for (x, &alpha) in soft.iter().enumerate() {
        let expected: f32 = kernel
            .iter()
            .enumerate()
            .map(|(k, w)| {
                let at = x as i64 + k as i64 - reach as i64;
                // outside the picture is clear
                if (0..12).contains(&at) { *w } else { 0. }
            })
            .sum();
        assert!(
            (f32::from(alpha) - expected * 255.).abs() <= 1.01,
            "x {x}: {alpha} against {}",
            expected * 255.
        );
    }
    assert!(soft[12] > 0 && soft[12] < 128 && soft[11] > 127 && soft[11] < 255);
}

#[test]
fn a_group_without_blur_and_a_blur_of_nothing_are_not_changed() {
    for modifier in [".blur(0)", ""] {
        let source = format!("ZStack {{ Rect().frame(width: 4, height: 4).background(\"#FF0000\") }}.frame(width: 8, height: 6){modifier}");
        assert_eq!(reds(&source, 1), block(2, 1, 4, 4));
    }
}

fn solid(x: f64, y: f64, width: f64, height: f64, color: u32) -> Quad {
    Quad {
        shape: BoxShape {
            frame: Frame { x, y, width, height },
            radii: [0.; 4],
            smooth: false,
        },
        color,
        border: 0.,
        border_color: 0,
        gradient: None,
    }
}

fn pixel(image: &loom_render::picture_layer::PictureLayer, x: usize, y: usize) -> [u8; 4] {
    image.bgra().as_chunks::<4>().0[y * 8 + x]
}

fn painted(layer: Layer, commands: &[Command], quads: &[Quad]) -> loom_render::picture_layer::PictureLayer {
    let layers = [layer];
    let list = DisplayList {
        commands,
        quads,
        layers: &layers,
        ..Default::default()
    };
    paint(surface(1.), list, &Display::default()).unwrap()
}

#[test]
fn a_mask_keeps_the_body_where_its_stencil_is_drawn() {
    // The body fills the picture; the stencil is a half-clear box in a corner.
    let quads = [solid(0., 0., 8., 6., 0xff0000ff), solid(0., 0., 4., 3., 0x000000ff), solid(4., 3., 4., 3., 0x00000080)];
    let commands = [
        Command::Group { layer: 0, children: 3 },
        Command::Quad(0),
        Command::Quad(1),
        Command::Quad(2),
    ];
    let image = painted(Layer::Mask { bounds: frame(), content: 1 }, &commands, &quads);
    assert_eq!(pixel(&image, 1, 1), [0, 0, 255, 255]);
    assert_eq!(pixel(&image, 6, 4), [0, 0, 128, 128]);
    assert_eq!(pixel(&image, 6, 1), [0; 4]);
    assert_eq!(pixel(&image, 1, 4), [0; 4]);
}

#[test]
fn a_cross_fade_mixes_the_old_and_the_new_picture() {
    let quads = [solid(0., 0., 8., 6., 0xff0000ff), solid(0., 0., 4., 6., 0x0000ffff)];
    let commands = [Command::Group { layer: 0, children: 2 }, Command::Quad(0), Command::Quad(1)];
    for (progress, left, right) in [
        (0., [0, 0, 255, 255], [0, 0, 255, 255]),
        (0.5, [128, 0, 128, 255], [0, 0, 128, 128]),
        (1., [255, 0, 0, 255], [0; 4]),
    ] {
        let image = painted(Layer::CrossFade { before: 1, progress }, &commands, &quads);
        assert_eq!(pixel(&image, 1, 1), left, "{progress}");
        assert_eq!(pixel(&image, 6, 1), right, "{progress}");
    }
}

fn shaded(offset: [f32; 2], sigma: f32, color: u32, scale: f32) -> loom_render::picture_layer::PictureLayer {
    let quads = [solid(1., 1., 2., 2., 0xff0000ff)];
    let commands = [Command::Group { layer: 0, children: 1 }, Command::Quad(0)];
    let layers = [Layer::ContentShadow { offset, sigma, color }];
    let list = DisplayList {
        commands: &commands,
        quads: &quads,
        layers: &layers,
        ..Default::default()
    };
    paint(surface(scale), list, &Display::default()).unwrap()
}

#[test]
fn a_content_shadow_lies_under_the_shape_moved_by_its_offset_in_points() {
    for scale in [1_usize, 2] {
        let s = scale as f32;
        let image = shaded([2., 1.], 0., 0x00000080, s);
        let at = |x: usize, y: usize| image.bgra().as_chunks::<4>().0[y * 8 * scale + x];
        // The box covers points 1..3 across and 1..3 down; the shadow 3..5 and 2..4.
        assert_eq!(at(scale, scale), [0, 0, 255, 255]);
        assert_eq!(at(scale * 2 - 1, scale * 2 - 1), [0, 0, 255, 255]);
        assert_eq!(at(scale * 4 - 1, scale * 2), [0, 0, 0, 128]);
        assert_eq!(at(scale * 3, scale * 2), [0, 0, 0, 128]);
        assert_eq!(at(scale * 3, scale * 4 - 1), [0, 0, 0, 128]);
        assert_eq!(at(scale * 5, scale * 2), [0; 4]);
        assert_eq!(at(scale * 3, scale * 4), [0; 4]);
        // The box stays on top where the two overlap.
        assert_eq!(at(scale * 3 - 1, scale * 3 - 1), [0, 0, 255, 255]);
    }
}

#[test]
fn a_blurred_shadow_keeps_its_weight_and_spreads_past_the_shape() {
    let sharp = shaded([0., 0.], 0., 0x000000ff, 2.);
    let soft = shaded([0., 0.], 1., 0x000000ff, 2.);
    let alpha = |image: &loom_render::picture_layer::PictureLayer| {
        image.bgra().as_chunks::<4>().0.iter().map(|p| usize::from(p[3])).sum::<usize>()
    };
    // The box is opaque and over the shadow, so only the part around it counts.
    let ring = |image: &loom_render::picture_layer::PictureLayer, from: usize| {
        let pixels = image.bgra().as_chunks::<4>().0;
        (0..pixels.len()).filter(|i| !(2..6).contains(&(i % 16)) || !(2..6).contains(&(i / 16))).map(|i| usize::from(pixels[i][3])).sum::<usize>() + from
    };
    assert_eq!(ring(&sharp, 0), 0);
    assert!(ring(&soft, 0) > 100, "{}", ring(&soft, 0));
    assert!(alpha(&soft) > alpha(&sharp));
    // A clear shadow draws nothing under the box.
    assert_eq!(shaded([0., 0.], 1., 0, 1.).bgra(), shaded([0., 0.], 0., 0, 1.).bgra());
}

fn cut(mode: Cutout, bounds: Frame) -> loom_render::picture_layer::PictureLayer {
    // Red everywhere but the right column; the children are a box at 2..6 x 1..5,
    // half clear on its left side.
    let quads = [
        solid(0., 0., 7., 6., 0xff0000ff),
        solid(2., 1., 2., 4., 0x0000ff80),
        solid(4., 1., 2., 4., 0x0000ffff),
    ];
    let commands = [
        Command::Quad(0),
        Command::Group { layer: 0, children: 2 },
        Command::Quad(1),
        Command::Quad(2),
    ];
    painted(Layer::Cut { bounds, mode }, &commands, &quads)
}

#[test]
fn a_cut_takes_the_children_out_of_the_picture_or_leaves_only_them() {
    let all = Frame { x: 0., y: 0., width: 8., height: 6. };
    let out = cut(Cutout::DestinationOut, all);
    assert_eq!(pixel(&out, 0, 0), [0, 0, 255, 255]);
    assert_eq!(pixel(&out, 2, 2), [0, 0, 127, 127]);
    assert_eq!(pixel(&out, 4, 2), [0; 4]);
    assert_eq!(pixel(&out, 6, 2), [0, 0, 255, 255]);
    assert_eq!(pixel(&out, 7, 2), [0; 4]);
    let only = cut(Cutout::SourceOut, all);
    // The children survive only where nothing was drawn, the rest of the area is cleared.
    assert_eq!(pixel(&only, 0, 0), [0; 4]);
    assert_eq!(pixel(&only, 2, 2), [0; 4]);
    assert_eq!(pixel(&only, 7, 2), [0; 4]);
    let quads = [solid(0., 0., 4., 6., 0xff0000ff), solid(2., 1., 4., 4., 0x0000ffff)];
    let commands = [Command::Quad(0), Command::Group { layer: 0, children: 1 }, Command::Quad(1)];
    let only = painted(Layer::Cut { bounds: all, mode: Cutout::SourceOut }, &commands, &quads);
    assert_eq!(pixel(&only, 0, 0), [0; 4]);
    assert_eq!(pixel(&only, 3, 2), [0; 4]);
    assert_eq!(pixel(&only, 5, 2), [255, 0, 0, 255]);
    let copied = cut(Cutout::Copy, all);
    assert_eq!(pixel(&copied, 4, 2), [255, 0, 0, 255]);
    assert_eq!(pixel(&copied, 0, 0), [0, 0, 255, 255]);
}

#[test]
fn a_cut_leaves_the_picture_outside_its_bounds_alone() {
    let near = Frame { x: 3., y: 0., width: 2., height: 6. };
    let out = cut(Cutout::DestinationOut, near);
    // The area is a pixel wider on each side: columns 2..6 change, 1 and 6 do not.
    assert_eq!(pixel(&out, 1, 2), [0, 0, 255, 255]);
    assert_eq!(pixel(&out, 6, 2), [0, 0, 255, 255]);
    assert_eq!(pixel(&out, 5, 2), [0; 4]);
    let only = cut(Cutout::SourceOut, near);
    assert_eq!(pixel(&only, 0, 0), [0, 0, 255, 255]);
    assert_eq!(pixel(&only, 3, 3), [0; 4]);
}

/// A picture of one opaque `below` colour, a box of `top` over it, mixed by `mode`.
fn blended(mode: u32, linear: bool, below: u32, top: u32) -> [u8; 4] {
    let quads = [solid(0., 0., 8., 6., below), solid(0., 0., 4., 6., top)];
    let commands = [Command::Quad(0), Command::Group { layer: 0, children: 1 }, Command::Quad(1)];
    let image = painted(Layer::Blend { mode, linear }, &commands, &quads);
    assert_eq!(pixel(&image, 6, 3), bgra_of(below), "outside the children");
    pixel(&image, 1, 3)
}

fn bgra_of(rgba: u32) -> [u8; 4] {
    let [r, g, b, a] = rgba.to_be_bytes();
    [b, g, r, a]
}

#[test]
fn a_blend_mixes_the_children_into_the_picture_by_the_formulas_of_the_window() {
    // Every number is the shader's formula worked out by hand for these colours.
    let red = 0xff0000ff;
    let grey = 0x808080ff;
    assert_eq!(blended(1, false, red, grey), [0, 0, 128, 255]); // multiply: 1 * 128/255
    assert_eq!(blended(2, false, red, grey), [128, 128, 255, 255]); // screen
    assert_eq!(blended(4, false, red, grey), [0, 0, 128, 255]); // darken
    assert_eq!(blended(5, false, red, grey), [128, 128, 255, 255]); // lighten
    assert_eq!(blended(10, false, red, grey), [128, 128, 127, 255]); // difference
    assert_eq!(blended(17, false, 0x404040ff, grey), [192, 192, 192, 255]); // plus
    // The same multiply in linear light: both go through the sRGB curve and back.
    assert_eq!(blended(1, true, 0x808080ff, 0x808080ff), [61, 61, 61, 255]);
    // Where the picture was clear, the children are kept as they are.
    assert_eq!(blended(1, false, 0x00000000, 0x336699ff), [153, 102, 51, 255]);
}

fn shadowed(shadow: loom_render::list::Shadow, scale: f32) -> loom_render::picture_layer::PictureLayer {
    let list = DisplayList {
        commands: &[Command::Shadow(0)],
        shadows: &[shadow],
        ..Default::default()
    };
    paint(surface(scale), list, &Display::default()).unwrap()
}

fn shadow(blur: f32, offset: [f32; 2], spread: f32, radius: f32) -> loom_render::list::Shadow {
    loom_render::list::Shadow {
        shape: BoxShape {
            frame: Frame { x: 2., y: 1., width: 3., height: 3. },
            radii: [radius; 4],
            smooth: false,
        },
        offset,
        blur,
        spread,
        inset: false,
        color: 0x000000ff,
    }
}

#[test]
fn a_box_shadow_is_the_box_moved_grown_and_blurred() {
    for scale in [1_usize, 2] {
        let s = scale as f32;
        // Sharp: the box moved by (1, 1) and grown by half a point on every side.
        let image = shadowed(shadow(0., [1., 1.], 0.5, 0.), s);
        let at = |x: usize, y: usize| image.bgra().as_chunks::<4>().0[y * 8 * scale + x];
        let device = |points: f32| (points * s) as usize;
        assert_eq!(at(device(3.), device(2.)), [0, 0, 0, 255]);
        assert_eq!(at(device(5.), device(4.)), [0, 0, 0, 255]);
        assert_eq!(at(device(2.5) - 1, device(2.5)), [0; 4]);
        assert_eq!(at(device(6.5) + 1, device(2.5)), [0; 4]);
    }
    // Blurred with sigma 2 px, a 6 px box peaks at 0.866^2 and is 0.43 of that on its edge.
    let soft = shadowed(shadow(1., [0., 0.], 0., 0.), 2.);
    let at = |x: usize, y: usize| soft.bgra().as_chunks::<4>().0[y * 16 + x][3];
    assert!((170..210).contains(&at(7, 5)), "{}", at(7, 5));
    assert!((100..160).contains(&at(4, 5)), "{}", at(4, 5));
    assert!(at(1, 5) > 0 && at(1, 5) < 40);
}

#[test]
fn rounded_clear_and_inset_shadows() {
    let rounded = shadowed(shadow(0., [0., 0.], 0., 1.5), 1.);
    // The corner pixel of a 3 x 3 box with a radius of 1.5 is only partly covered.
    let corner = rounded.bgra().as_chunks::<4>().0[8 + 2][3];
    assert!(corner > 0 && corner < 200, "{corner}");
    assert_eq!(rounded.bgra().as_chunks::<4>().0[2 * 8 + 3], [0, 0, 0, 255]);
    let mut clear = shadow(2., [0., 0.], 0., 0.);
    clear.color = 0x00000000;
    assert!(shadowed(clear, 1.).bgra().iter().all(|&v| v == 0));
    let mut inset = shadow(2., [0., 0.], 0., 0.);
    inset.inset = true;
    let list = DisplayList { commands: &[Command::Shadow(0)], shadows: &[inset], ..Default::default() };
    assert_eq!(paint(surface(1.), list, &Display::default()).err(), Some(PaintError::Unsupported("inset shadow")));
}
