use super::{Image, Options, dds, decode};
use loom_model_payload::Limits;
use loom_wire_bytes::crc32;

const RED: [u8; 8] = [0, 248, 0, 0, 0, 0, 0, 0];
const BLUE: [u8; 8] = [31, 0, 0, 0, 0, 0, 0, 0];
const GREEN: [u8; 8] = [224, 7, 0, 0, 0, 0, 0, 0];

fn file(
    payload: &[u8],
    code: &[u8; 4],
    dxgi: Option<u32>,
    width: u32,
    height: u32,
    levels: u32,
) -> Vec<u8> {
    let mut words = [0u32; 32];
    words[0] = 0x2053_4444;
    words[1] = 124;
    words[2] = if levels > 1 { 0xA1007 } else { 0x81007 };
    words[3] = height;
    words[4] = width;
    words[5] = payload.len() as u32;
    words[7] = levels;
    words[19] = 32;
    words[20] = 4;
    words[21] = u32::from_le_bytes(if dxgi.is_some() { *b"DX10" } else { *code });
    words[27] = if levels > 1 { 0x401008 } else { 0x1000 };
    let mut data: Vec<u8> = words.iter().flat_map(|w| w.to_le_bytes()).collect();
    if let Some(format) = dxgi {
        data.extend([format, 3, 0, 1, 0].iter().flat_map(|w| w.to_le_bytes()));
    }
    data.extend_from_slice(payload);
    data
}

fn old(payload: &[u8], code: &[u8; 4]) -> Vec<u8> {
    file(payload, code, None, 4, 4, 1)
}

fn new(payload: &[u8], format: u32) -> Vec<u8> {
    file(payload, b"DXT1", Some(format), 4, 4, 1)
}

fn options(pixels: usize, side: usize) -> Options {
    let mut options = Options::from(Limits::UNTRUSTED);
    options.source_pixels = pixels;
    options.limits.texture_dimension = side;
    options
}

fn limited(data: &[u8], pixels: usize, side: usize) -> Option<Image> {
    decode(data, options(pixels, side), true)
}

fn read(data: &[u8]) -> Option<Image> {
    limited(data, 1024, usize::MAX)
}

fn check_texture_sizes(data: &[u8]) {
    let full = read(data).unwrap();
    let (w, h) = (full.width, full.height);
    for limit in [1, 3, 7, 32] {
        let expected = Image::render(w, h, limit, |y, row| {
            row.copy_from_slice(&full.pixels[y * w * 4..(y + 1) * w * 4])
        });
        let texture = decode(data, options(w * h, limit), true).unwrap();
        assert_eq!(
            (texture.width, texture.height),
            (expected.width, expected.height)
        );
        assert_eq!(texture.pixels, expected.pixels, "at {limit}");
    }
}

#[test]
fn bc1_punch_through_and_four_colour_bc2() {
    let colors = [31, 0, 0, 248, 228, 228, 228, 228];
    let first = read(&old(&colors, b"DXT1")).unwrap();
    assert_eq!(
        first.pixels[..16],
        [0, 0, 255, 255, 255, 0, 0, 255, 127, 0, 127, 255, 0, 0, 0, 0]
    );
    let bc2 = [[0xF8; 8], colors].concat();
    let second = read(&old(&bc2, b"DXT3")).unwrap();
    assert_eq!(
        second.pixels[..16],
        [
            0, 0, 136, 136, 255, 0, 0, 255, 45, 0, 91, 136, 170, 0, 85, 255
        ]
    );
    let mut opaque = new(&bc2, 75);
    opaque[144] = 3;
    let opaque = read(&opaque).unwrap();
    let dropped = dds::decode(&new(&bc2, 74), options(1024, usize::MAX), false).unwrap();
    assert_eq!(opaque.pixels, dropped.pixels);
    assert_eq!(opaque.pixels[3], 255);
}

#[test]
fn bc3_bc4_and_bc5_use_both_ramps() {
    let six = [240, 30, 136, 198, 250, 136, 198, 250];
    let four = [20, 120, 136, 198, 250, 136, 198, 250];
    let alpha = [240, 30, 210, 180, 150, 120, 90, 60];
    let other = [20, 120, 40, 60, 80, 100, 0, 255];
    let explicit = [six, RED].concat();
    let both = [six, four].concat();
    let bc3 = read(&old(&explicit, b"DXT5")).unwrap();
    let bc4 = read(&old(&four, b"BC4U")).unwrap();
    let bc5 = read(&old(&both, b"ATI2")).unwrap();
    for i in 0..8 {
        let range = 4 * i..4 * i + 4;
        assert_eq!(bc3.pixels[range.clone()], [alpha[i], 0, 0, alpha[i]]);
        assert_eq!(bc4.pixels[range.clone()], [other[i], 0, 0, 255]);
        assert_eq!(bc5.pixels[range], [alpha[i], other[i], 0, 255]);
    }
    assert_eq!(read(&new(&explicit, 78)).unwrap().pixels, bc3.pixels);
    assert_eq!(read(&new(&four, 80)).unwrap().pixels, bc4.pixels);
    assert_eq!(read(&new(&both, 83)).unwrap().pixels, bc5.pixels);
}

#[test]
fn every_bc7_image_matches_basis_universal() {
    let checksums = [
        0x34BC_8F29u32,
        0x15D2_B897,
        0x13D0_9525,
        0xF0AA_59EB,
        0xCEBE_320E,
        0x4812_FCFF,
        0x4FD3_1509,
        0x3ADB_A2C6,
    ];
    for (mode, expected) in checksums.into_iter().enumerate() {
        let mut state = 4567u32;
        let mut blocks = Vec::new();
        for i in 0..1024 {
            state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            let value = (state >> 24) as u8;
            let prefix = 1u8 << mode;
            blocks.push(if i % 16 == 0 {
                (value & !(prefix - 1)) | prefix
            } else {
                value
            });
        }
        let data = file(
            &blocks,
            b"DXT1",
            Some(if mode % 2 == 0 { 98 } else { 99 }),
            32,
            32,
            1,
        );
        assert_eq!(crc32(&read(&data).unwrap().pixels), expected, "mode {mode}");
        check_texture_sizes(&data);
    }
}

#[test]
fn edge_blocks_and_mip_choice_before_the_pixel_limit() {
    let top = [RED, BLUE, GREEN, RED].concat();
    let all = [&top[..], &BLUE, &GREEN].concat();
    let data = file(&all, b"DXT1", Some(72), 7, 5, 3);
    let full = read(&data).unwrap();
    assert_eq!((full.width, full.height), (7, 5));
    assert_eq!(
        full.pixels[full.pixels.len() - 16..],
        [
            0, 255, 0, 255, 255, 0, 0, 255, 255, 0, 0, 255, 255, 0, 0, 255
        ]
    );
    assert!(limited(&data, 34, 4).is_none());
    let middle = limited(&data, 6, 3).unwrap();
    assert_eq!((middle.width, middle.height), (3, 2));
    assert_eq!(middle.pixels, [0, 0, 255, 255].repeat(6));
    assert_eq!(limited(&data, 1, 1).unwrap().pixels, [0, 255, 0, 255]);
    check_texture_sizes(&file(&top, b"DXT1", None, 7, 5, 1));
}

#[test]
fn truncation_and_unsupported_layouts_drop_the_image() {
    let data = file(&[RED, BLUE].concat(), b"DXT1", Some(71), 4, 4, 2);
    assert!(read(&data).is_some());
    for end in 0..data.len() {
        assert!(read(&data[..end]).is_none(), "cut at {end}");
    }
    for (offset, value) in [
        (0, 0),
        (4, 0),
        (10, 128),
        (12, 0),
        (19, 1),
        (24, 2),
        (28, 4),
        (76, 0),
        (80, 0),
        (113, 2),
        (114, 32),
        (128, 70),
        (128, 81),
        (128, 95),
        (132, 4),
        (136, 4),
        (140, 2),
        (144, 2),
    ] {
        let mut changed = data.clone();
        changed[offset] = value;
        assert!(read(&changed).is_none(), "offset {offset}, value {value}");
    }
    assert!(read(&old(&[RED, RED].concat(), b"DXT2")).is_none());
    assert!(read(&new(&[0; 16], 98)).is_none());
}
