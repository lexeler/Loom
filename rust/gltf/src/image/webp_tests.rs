use super::{Image, Options, decode, webp};
use loom_model_payload::Limits;
use loom_wire_bytes::{crc32, decode_base64};

struct Sample {
    name: &'static str,
    width: usize,
    height: usize,
    checksum: u32,
    data: Vec<u8>,
}

fn samples() -> Vec<Sample> {
    let samples: Vec<_> = include_str!("../../tests/fixtures/webp.txt")
        .lines()
        .map(|line| {
            let field = |key: &str| {
                let rest = line.split_once(key).unwrap().1;
                rest.split([',', '"']).next().unwrap()
            };
            Sample {
                name: field("name: \""),
                width: field("width: ").parse().unwrap(),
                height: field("height: ").parse().unwrap(),
                checksum: u32::from_str_radix(field("checksum: 0x"), 16).unwrap(),
                data: decode_base64(field("webp: \"").as_bytes()).unwrap(),
            }
        })
        .collect();
    assert_eq!(samples.len(), 27);
    samples
}

fn sample(name: &str) -> Sample {
    samples().into_iter().find(|s| s.name == name).unwrap()
}

fn options(pixels: usize, side: usize) -> Options {
    let mut options = Options::from(Limits::UNTRUSTED);
    options.source_pixels = pixels;
    options.limits.texture_dimension = side;
    options
}

fn read(data: &[u8], pixels: usize) -> Option<Image> {
    webp::decode(data, options(pixels, usize::MAX), true)
}

#[test]
fn textures_keep_webp_images() {
    for s in samples() {
        let texture = decode(&s.data, options(4096, 64), true).unwrap();
        assert_eq!(
            (texture.width, texture.height),
            (s.width, s.height),
            "{}",
            s.name
        );
        assert_eq!(crc32(&texture.pixels), s.checksum, "{}", s.name);
    }
}

#[test]
fn a_frame_that_ends_early_is_refused() {
    let mut frames = 0;
    for s in samples() {
        let webp = &s.data;
        let Some(tag) = (12..webp.len() - 8).find(|&i| &webp[i..i + 4] == b"VP8 ") else {
            continue;
        };
        frames += 1;
        let body = tag + 8;
        let count = u32::from_le_bytes(*webp[tag + 4..].first_chunk().unwrap()) as usize;
        let pixels = read(webp, 4096).unwrap().pixels;
        for length in 0..count {
            let mut cut = webp[..body + length].to_vec();
            for (place, size) in [(4, cut.len() - 8), (tag + 4, length)] {
                cut[place..place + 4].copy_from_slice(&(size as u32).to_le_bytes());
            }
            let image = read(&cut, 4096);
            if length + 14 < count {
                assert!(image.is_none(), "{} {length}", s.name);
            }
            if let Some(image) = image {
                assert_eq!(image.pixels, pixels, "{} {length}", s.name);
            }
        }
    }
    assert!(frames > 0);
}

#[test]
fn a_container_longer_than_the_file_is_refused() {
    let mut webp = samples().swap_remove(1).data;
    webp[4] += 2;
    assert!(read(&webp, 4096).is_none());
    webp.extend([0, 0]);
    assert!(read(&webp, 4096).is_some());
}

#[test]
fn a_distance_symbol_outside_the_alphabet_reads_as_libwebp() {
    let webp = decode_base64(b"UklGRiIAAABXRUJQVlA4TBYAAAAvAwAAEGhCAQrQ/wMgAwAAAAAAAAAA").unwrap();
    assert_eq!(read(&webp, 4).unwrap().pixels, [0, 9, 0, 255].repeat(4));
}

#[test]
fn animations_and_another_canvas_size_are_refused() {
    let mut webp = sample("verticalAlpha").data;
    webp[20] |= 2;
    assert!(read(&webp, 1024).is_none());
    webp[20] &= !2;
    assert!(read(&webp, 1024).is_some());
    webp[24] += 1;
    assert!(read(&webp, 1024).is_none());
}

#[test]
fn the_alpha_hint_does_not_change_pixels() {
    let mut s = sample("predictor");
    s.data[24] ^= 0x10;
    assert_eq!(crc32(&read(&s.data, 1024).unwrap().pixels), s.checksum);
}

#[test]
fn reserved_alpha_bits_are_ignored() {
    let mut s = sample("verticalAlpha");
    assert_eq!(&s.data[30..34], b"ALPH");
    s.data[38] |= 0xC0;
    assert_eq!(crc32(&read(&s.data, 1024).unwrap().pixels), s.checksum);
    s.data[38] |= 0x20;
    assert!(read(&s.data, 1024).is_none());
}

fn sparse_groups(count: usize, side: usize) -> Vec<u8> {
    let mut bits = Vec::new();
    let mut put = |value: usize, width: usize| {
        bits.extend((0..width).map(|i| value >> i & 1 == 1));
    };
    put(0x2F, 8);
    put(side - 1, 14);
    put(side - 1, 14);
    put(0, 5);
    put(1, 1);
    put(11, 4);
    put(1, 1);
    put(7, 3);
    put(0, 1);
    for symbol in [(count - 1) & 255, (count - 1) >> 8, 0, 255, 0] {
        put(1, 1);
        put(0, 1);
        put(1, 1);
        put(symbol, 8);
    }
    for _ in 0..count * 5 {
        put(1, 4);
    }
    put(0, 32);
    put(0, 32);
    let body: Vec<u8> = bits
        .as_chunks::<8>()
        .0
        .iter()
        .map(|byte| (0..8).fold(0, |v, i| v | u8::from(byte[i]) << i))
        .collect();
    let size = |value: usize| (value as u32).to_le_bytes();
    [
        &b"RIFF"[..],
        &size(body.len() + 12),
        b"WEBPVP8L",
        &size(body.len()),
        &body,
    ]
    .concat()
}

#[test]
fn a_group_with_a_large_number_is_read() {
    for count in [2, 65_536] {
        let image = read(&sparse_groups(count, 1), 1).unwrap();
        assert_eq!(image.pixels, [0, 0, 0, 0], "{count}");
    }
}

#[test]
fn damaged_files_do_not_crash() {
    for s in samples() {
        for index in 12..s.data.len() {
            for change in [1, 0x10, 0x80, 0xFF] {
                let mut damaged = s.data.clone();
                damaged[index] ^= change;
                if let Some(image) = read(&damaged, 4096) {
                    assert_eq!(
                        image.pixels.len(),
                        image.width * image.height * 4,
                        "{} {index}",
                        s.name
                    );
                }
            }
        }
    }
}

#[test]
fn textures_shrink_webp_images() {
    let webp = sample("gradientAlpha").data;
    let pixels = read(&webp, 4096).unwrap().pixels;
    let texture = decode(&webp, options(4096, 9), true).unwrap();
    assert_eq!((texture.width, texture.height), (1, 9));
    for (index, &value) in texture.pixels.iter().enumerate() {
        let block = (index / 4 * 24 + index % 4..(index / 4 + 1) * 24).step_by(4);
        let sum: f64 = block.map(|i| f64::from(pixels[i])).sum();
        assert!((f64::from(value) - sum / 6.).abs() <= 0.51, "{index}");
    }
    assert!(
        pixels
            .iter()
            .skip(3)
            .step_by(4)
            .any(|a| (1..255).contains(a))
    );
}
