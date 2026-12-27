use super::{Image, Options, ktx};
use loom_model_payload::Limits;
use loom_wire_bytes::{crc32, decode_base64};

struct Sample {
    name: &'static str,
    width: usize,
    height: usize,
    data: Vec<u8>,
}

fn samples() -> Vec<Sample> {
    let samples: Vec<_> = include_str!("../../tests/fixtures/ktx2.txt")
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
                data: decode_base64(field("ktx: \"").as_bytes()).unwrap(),
            }
        })
        .collect();
    assert_eq!(samples.len(), 5);
    samples
}

fn sample(name: &str) -> Sample {
    samples().into_iter().find(|s| s.name == name).unwrap()
}

fn read_with(data: &[u8], pixels: usize, side: usize, alpha: bool) -> Option<Image> {
    let mut options = Options::from(Limits::UNTRUSTED);
    options.source_pixels = pixels;
    options.limits.texture_dimension = side;
    ktx::decode(data, options, alpha)
}

fn read(data: &[u8], pixels: usize) -> Option<Image> {
    read_with(data, pixels, usize::MAX, true)
}

fn on_a_small_stack(body: impl FnOnce() + Send + 'static) {
    std::thread::Builder::new()
        .stack_size(512 << 10)
        .spawn(body)
        .unwrap()
        .join()
        .unwrap();
}

#[test]
fn a_stored_level_is_used_only_when_large_enough() {
    let opaque = sample("opaque").data;
    for (limit, size) in [
        (38, (38, 27)),
        (37, (37, 26)),
        (20, (20, 14)),
        (19, (19, 13)),
        (9, (9, 6)),
        (5, (5, 3)),
        (1, (1, 1)),
    ] {
        let image = read_with(&opaque, 1026, limit, true).unwrap();
        assert_eq!((image.width, image.height), size, "{limit}");
    }
    assert!(read_with(&opaque, 1025, 20, true).is_none());
    assert!(read_with(&opaque, 247, 19, true).is_some());
}

#[test]
fn alpha_is_kept_only_when_asked() {
    for name in ["alpha", "packed", "everyMode"] {
        let s = sample(name);
        let pixels = s.width * s.height;
        let clear = read(&s.data, pixels).unwrap().pixels;
        let solid = read_with(&s.data, pixels, usize::MAX, false)
            .unwrap()
            .pixels;
        assert_eq!(clear.len(), solid.len());
        assert!(clear.iter().skip(3).step_by(4).any(|&a| a < 255), "{name}");
        for (c, s) in clear.chunks_exact(4).zip(solid.chunks_exact(4)) {
            assert_eq!(s[3], 255);
            for i in 0..3 {
                assert_eq!(
                    u32::from(c[i]),
                    (u32::from(s[i]) * u32::from(c[3]) + 127) / 255
                );
            }
        }
    }
}

#[test]
fn cut_files_are_refused() {
    for s in samples() {
        let word = |at: usize| u32::from_le_bytes(*s.data[at..].first_chunk().unwrap()) as usize;
        let end = word(80) + word(88);
        assert!(read(&s.data, 4096).is_some(), "{}", s.name);
        for length in 0..end.min(s.data.len()) {
            assert!(
                read(&s.data[..length], 4096).is_none(),
                "{} {length}",
                s.name
            );
        }
    }
}

fn changed(data: &[u8], words: &[(usize, u64, usize)]) -> Vec<u8> {
    let mut bytes = data.to_vec();
    for &(place, value, count) in words {
        bytes[place..place + count].copy_from_slice(&value.to_le_bytes()[..count]);
    }
    bytes
}

#[test]
fn sizes_the_data_cannot_fill_are_refused() {
    let files = ["everyMode", "packed", "opaque", "alpha"].map(sample);
    on_a_small_stack(move || {
        for s in &files {
            let name = s.name;
            for (width, height) in [(8192u64, 8192u64), (16384, 1), (1, 16384)] {
                let blocks = width.div_ceil(4) * height.div_ceil(4) * 16;
                let size = [(20, width, 4), (24, height, 4), (40, 1, 4)];
                let unpacked = (96, blocks, 8);
                let stored = (88, blocks, 8);
                for extra in [&[][..], &[unpacked], &[unpacked, stored]] {
                    let words = [&size[..], extra].concat();
                    assert!(
                        read(&changed(&s.data, &words), 64 << 20).is_none(),
                        "{name} {width}x{height}"
                    );
                }
            }
            for place in [80, 88] {
                for value in [u64::MAX, 1 << 63, 1 << 32, s.data.len() as u64] {
                    let bytes = changed(&s.data, &[(place, value, 8)]);
                    assert!(read(&bytes, 4096).is_none(), "{name} {place} {value}");
                }
            }
        }
        for s in &files[2..] {
            let books = usize::from(s.data[64]) | usize::from(s.data[65]) << 8;
            for (place, count) in [(0, 2), (2, 2), (4, 4), (8, 4), (12, 4)] {
                let bytes = changed(&s.data, &[(books + place, u64::MAX, count)]);
                assert!(read(&bytes, 4096).is_none(), "{} {place}", s.name);
            }
        }
    });
}

#[test]
fn only_flat_universal_textures_are_read() {
    for name in ["everyMode", "alpha"] {
        let data = sample(name).data;
        assert!(read(&data, 4096).is_some());
        let description = usize::from(data[48]);
        for (place, value) in [
            (12, 37),
            (20, 0),
            (24, 0),
            (28, 1),
            (32, 2),
            (36, 6),
            (40, 30),
            (44, 3),
            (68, 1),
            (84, 1),
            (92, 1),
            (description + 4, 1),
            (description + 12, 1),
        ] {
            if name != "alpha" && place == 68 {
                continue;
            }
            let mut bytes = data.clone();
            bytes[place] = value;
            assert!(read(&bytes, 4096).is_none(), "{name} {place}");
        }
    }
}

#[test]
fn random_blocks_keep_their_pixels() {
    let data = sample("everyMode").data;
    let start = usize::from(data[80]);
    let mut state = 1u64;
    let mut pixels = Vec::new();
    for _ in 0..4000 {
        let mut bytes = data.clone();
        for byte in &mut bytes[start..start + 16] {
            state = state
                .wrapping_mul(6_364_136_223_846_793_005)
                .wrapping_add(1_442_695_040_888_963_407);
            *byte = (state >> 56) as u8;
        }
        let Some(image) = read(&bytes, 608) else {
            continue;
        };
        for row in 0..4 {
            pixels.extend_from_slice(&image.pixels[row * 304..row * 304 + 16]);
        }
    }
    assert_eq!(pixels.len() / 64, 3856);
    assert_eq!(crc32(&pixels), 0xA4FE_134A);
}

#[test]
fn unknown_modes_and_patterns_are_refused() {
    let data = sample("everyMode").data;
    let start = usize::from(data[80]);
    let reads = |block: &[u8]| {
        let mut bytes = data.clone();
        bytes[start..start + 16].fill(0);
        bytes[start..start + block.len()].copy_from_slice(block);
        read(&bytes, 608).is_some()
    };
    assert!(!reads(&[0x45]));
    for (code, shift, count) in [
        (0x1Du64, 20, 30u64),
        (0x03, 20, 11),
        (0x13, 20, 30),
        (0x07, 20, 19),
        (0x0F, 28, 30),
        (0x15, 29, 30),
    ] {
        let block = |pattern: u64| (code | pattern << shift).to_le_bytes();
        assert!(reads(&block(count - 1)), "{code}");
        assert!(!reads(&block(count)), "{code}");
    }
}

#[test]
fn damaged_files_do_not_crash() {
    let files = samples();
    on_a_small_stack(move || {
        for s in &files {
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
    });
}
