use loom_media::*;
use std::{
    fs,
    time::{Duration, Instant},
};

fn frame(id: u64, at: f64) -> Vec<u8> {
    let mut buf = vec![0; (loom_media_width(id) * loom_media_height(id) * 4) as usize];
    assert!(loom_media_frame_at(id, at, buf.as_mut_slice().into()));
    buf
}

fn save(name: &str, idx: usize, width: u32, height: u32, mut pixels: Vec<u8>) {
    for p in pixels.chunks_exact_mut(4) {
        let alpha = u16::from(p[3]);
        for c in &mut p[..3] {
            *c = (u16::from(*c) * 255 + alpha / 2)
                .checked_div(alpha)
                .unwrap_or(0) as u8;
        }
    }
    image::save_buffer(
        format!("target/frames/{name}-{idx:03}.png"),
        &pixels,
        width,
        height,
        image::ColorType::Rgba8,
    )
    .unwrap();
}

#[test]
fn decode_fixtures() {
    fs::create_dir_all("target/frames").unwrap();
    for (name, count, duration) in [
        ("sample.png", 1, 0.0),
        ("sample.jpg", 1, 0.0),
        ("sample.webp", 1, 0.0),
        ("sample.gif", 4, 1.0),
        ("plane.tgs", 54, 0.9),
        ("sample.webm", 5, 1.0),
        ("sample.mp4", 5, 1.0),
    ] {
        let path = format!("fixtures/{name}");
        let bytes = fs::read(&path).unwrap();
        let mut opens = [Duration::ZERO; 7];
        for elapsed in &mut opens {
            let started = Instant::now();
            let id = loom_media_open_bytes(bytes.as_slice().into());
            *elapsed = started.elapsed();
            assert_ne!(id, 0, "{name}");
            loom_media_close(id);
        }
        opens.sort_unstable();
        let opened = opens[opens.len() / 2];
        let id = loom_media_open_bytes(bytes.as_slice().into());
        assert_ne!(id, 0, "{name}");
        let (w, h) = (loom_media_width(id), loom_media_height(id));
        assert_eq!(
            (w, h),
            if name.ends_with(".tgs") {
                (512, 512)
            } else {
                (64, 48)
            }
        );
        assert_eq!(loom_media_frame_count(id), count, "{name}");
        assert_eq!(loom_media_duration(id), duration, "{name}");
        let mut buf = vec![0; (w * h * 4) as usize];
        let mut total = Duration::ZERO;
        let repeats = if name.ends_with(".tgs") { 5 } else { 1000 };
        let first = frame(id, 0.0);
        let mut changed = false;
        for i in 0..count as usize {
            let t = if name.ends_with(".gif") {
                [0.0, 0.1, 0.3, 0.6][i]
            } else {
                duration * i as f64 / f64::from(count)
            };
            let start = Instant::now();
            for _ in 0..repeats {
                assert!(
                    loom_media_frame_at(id, t, buf.as_mut_slice().into()),
                    "{name} {i}"
                );
            }
            total += start.elapsed();
            assert!(
                buf.chunks_exact(4)
                    .all(|p| p[..3].iter().all(|&c| c <= p[3])),
                "{name} {i}"
            );
            changed |= buf != first;
            save(name, i, w, h, buf.clone());
        }
        println!(
            "{name} {w}x{h} {count} frames: median open {opened:.3?}, mean frame_at {:.3?}",
            total / (count * repeats)
        );
        assert_eq!(changed, count > 1, "{name}");
        assert_eq!(loom_media_clock(id, duration * 5.0, true), 0.0);
        assert_eq!(buf, frame(id, f64::MAX));
        assert_eq!(first, frame(id, -1.0));
        match name {
            "sample.png" | "sample.webp" => assert_eq!(&first[..4], &[126, 64, 32, 127]),
            "sample.webm" => {
                assert_eq!(&first[..4], &[0; 4]);
                assert!((125..=131).contains(&first[16 * 4 + 3]));
                assert_eq!(first[40 * 4 + 3], 255);
            }
            "sample.mp4" | "sample.jpg" => assert!(first.chunks_exact(4).all(|p| p[3] == 255)),
            _ => {}
        }
        loom_media_close(id);
        let from_path = loom_media_open_path(path.as_bytes().into());
        assert_ne!(from_path, 0);
        assert_eq!(first, frame(from_path, 0.0));
        loom_media_close(from_path);
    }
}

#[test]
fn sticker_loops_keep_the_authored_frame_rate() {
    use flate2::{
        Compression,
        read::{GzDecoder, GzEncoder},
    };
    use std::io::Read;

    let mut json = String::new();
    GzDecoder::new(include_bytes!("../fixtures/plane.tgs").as_slice())
        .read_to_string(&mut json)
        .unwrap();
    let shortened = json.replacen("\"op\":74", "\"op\":72", 1);
    let mut data = Vec::new();
    GzEncoder::new(shortened.as_bytes(), Compression::fast())
        .read_to_end(&mut data)
        .unwrap();
    let id = loom_media_open_bytes(data.as_slice().into());
    assert_eq!(loom_media_frame_count(id), 52);
    let duration = 52.0 / 60.0;
    assert_eq!(loom_media_clock(id, 2.0 * duration, true), 0.0);
    assert_eq!(loom_media_duration(id), duration);
    assert_eq!(loom_media_clock(id, -duration, true), 0.0);
    assert_eq!(loom_media_clock(id, 2.0 * duration, false), duration);
    let last = frame(id, duration);
    assert!(last != frame(id, 0.0));
    assert!(last == frame(id, loom_media_clock(id, 2.0 * duration - 0.000001, true)));
    for index in [0, 1, 3, 26, 51] {
        let expected = frame(id, f64::from(index) / 60.0);
        let elapsed = f64::from(2 * 52 + index) / 60.0;
        assert!(
            frame(id, loom_media_clock(id, elapsed, true)) == expected,
            "frame {index}"
        );
    }
    loom_media_close(id);
}

#[test]
fn truncated_gif_keeps_its_complete_frames() {
    let bytes = include_bytes!("../fixtures/sample.gif");
    let id = loom_media_open_bytes(bytes[..bytes.len() - 1].into());
    assert_ne!(id, 0);
    assert_eq!(loom_media_frame_count(id), 4);
    assert_eq!(loom_media_duration(id), 1.0);
    assert_eq!(frame(id, 0.0), frame(id, 0.09));
    assert_ne!(frame(id, 0.0), frame(id, 0.1));
    loom_media_close(id);
}

#[test]
fn only_a_sticker_is_rendered_at_the_asked_size() {
    let open = |name: &str| {
        let id = loom_media_open_path(format!("fixtures/{name}").as_bytes().into());
        assert_ne!(id, 0, "{name}");
        id
    };
    let size = |id, edge| {
        let (width, height, pixels) = loom_media_take_frame(id, 0.5, edge).unwrap();
        assert_eq!(pixels.len(), width as usize * height as usize * 4);
        (width, height)
    };
    let plane = open("plane.tgs");
    assert!(loom_media_scales(plane));
    for edge in [1, 36, 152, 511] {
        assert_eq!(size(plane, edge), (edge, edge));
    }
    assert_eq!(size(plane, 0), (1, 1));
    for edge in [512, 513, u32::MAX] {
        let (_, _, pixels) = loom_media_take_frame(plane, 0.5, edge).unwrap();
        assert!(pixels == frame(plane, 0.5));
    }
    assert_eq!((loom_media_width(plane), loom_media_height(plane)), (512, 512));
    let gif = open("sample.gif");
    assert!(!loom_media_scales(gif) && !loom_media_scales(0));
    assert_eq!(size(gif, 8), (64, 48));
    let wide = loom_media_open_lottie_json(
        br#"{"v":"5.5.2","fr":60,"ip":0,"op":60,"w":300,"h":100,"layers":[]}"#,
    );
    assert_eq!([size(wide, 100), size(wide, 3), size(wide, 1)], [(100, 34), (3, 1), (1, 1)]);
    for id in [plane, gif, wide] {
        loom_media_close(id);
    }
}

#[test]
fn gif_clock_and_caller_buffer() {
    let id = loom_media_open_bytes(include_bytes!("../fixtures/sample.gif").as_slice().into());
    assert_ne!(id, 0);
    for (start, end) in [(0.0, 0.1), (0.1, 0.3), (0.3, 0.6), (0.6, 1.0)] {
        assert_eq!(frame(id, start), frame(id, end - 0.000001));
        let next = loom_media_clock(id, end, true);
        assert_ne!(frame(id, start), frame(id, next));
    }
    assert_eq!(loom_media_clock(id, 5.25, true), 0.25);
    assert_eq!(loom_media_clock(id, 2.5, false), 1.0);
    let size = 64 * 48 * 4;
    let mut buf = vec![77; size + 8];
    assert!(!loom_media_frame_at(id, 0.0, (&mut buf[..size - 1]).into()));
    for t in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
        assert!(!loom_media_frame_at(id, t, buf.as_mut_slice().into()));
        assert_eq!(loom_media_clock(id, t, true), 0.0);
    }
    assert!(buf.iter().all(|&b| b == 77));
    assert!(loom_media_frame_at(id, 0.0, buf.as_mut_slice().into()));
    assert_eq!(&buf[size..], &[77; 8]);
    loom_media_close(id);
    loom_media_close(id);
    assert!(!loom_media_frame_at(id, 0.0, buf.as_mut_slice().into()));
    assert_eq!(loom_media_frame_count(id), 0);
    assert_eq!(loom_media_width(id), 0);
    assert_eq!(loom_media_height(id), 0);
    assert_eq!(loom_media_duration(id), 0.0);
}

fn jpeg_frame(orientation: Option<u8>) -> image::RgbaImage {
    let jpeg = include_bytes!("../fixtures/sample.jpg");
    let mut bytes = jpeg[..2].to_vec();
    if let Some(orientation) = orientation {
        bytes.extend_from_slice(b"\xff\xe1\x00\x22Exif\0\0MM\0*\0\0\0\x08\0\x01");
        bytes.extend_from_slice(b"\x01\x12\0\x03\0\0\0\x01");
        bytes.extend_from_slice(&[0, orientation, 0, 0, 0, 0, 0, 0]);
    }
    bytes.extend_from_slice(&jpeg[2..]);
    let id = loom_media_open_bytes(bytes.as_slice().into());
    assert_ne!(id, 0);
    let image =
        image::RgbaImage::from_raw(loom_media_width(id), loom_media_height(id), frame(id, 0.0))
            .unwrap();
    loom_media_close(id);
    image
}

#[test]
fn rgb_stills_keep_every_channel_and_add_opaque_alpha() {
    use image::{
        ExtendedColorType, ImageEncoder,
        codecs::{png::PngEncoder, webp::WebPEncoder},
    };

    for (width, height) in [(1, 1), (2, 1), (3, 5), (35, 7)] {
        let rgb = image::RgbImage::from_fn(width, height, |x, y| {
            image::Rgb([x as u8, (x * 3 + y) as u8, (255 - y) as u8])
        });
        let expected = image::DynamicImage::ImageRgb8(rgb.clone())
            .into_rgba8()
            .into_raw();
        let mut png = Vec::new();
        PngEncoder::new(&mut png)
            .write_image(&rgb, width, height, ExtendedColorType::Rgb8)
            .unwrap();
        let mut webp = Vec::new();
        WebPEncoder::new_lossless(&mut webp)
            .write_image(&rgb, width, height, ExtendedColorType::Rgb8)
            .unwrap();
        for bytes in [png, webp] {
            let id = loom_media_open_bytes(bytes.as_slice().into());
            assert_ne!(id, 0);
            assert_eq!(frame(id, 0.0), expected);
            let (w, h, pixels) = loom_media_take_still(id, u32::MAX).unwrap();
            assert_eq!((w, h), (width, height));
            assert_eq!(pixels, expected);
        }
    }
}

#[test]
fn rotates_jpeg_frame_and_display_size() {
    let image = jpeg_frame(Some(6));
    assert_eq!(image.dimensions(), (48, 64));
    assert!(image == image::imageops::rotate90(&jpeg_frame(None)));
}

#[test]
fn mirrors_jpeg_frame_without_swapping_display_size() {
    let image = jpeg_frame(Some(2));
    assert_eq!(image.dimensions(), (64, 48));
    assert!(image == image::imageops::flip_horizontal(&jpeg_frame(None)));
}

fn opened(name: &str) -> u64 {
    let bytes = fs::read(format!("fixtures/{name}")).unwrap();
    let id = loom_media_open_bytes(bytes.as_slice().into());
    assert_ne!(id, 0, "{name}");
    id
}

#[test]
fn a_still_hands_its_pixels_over_once() {
    for name in ["sample.png", "sample.jpg", "sample.webp"] {
        let (kept, taken) = (opened(name), opened(name));
        let expected = (loom_media_width(kept), loom_media_height(kept), frame(kept, 0.0));
        assert_eq!(loom_media_take_still(taken, u32::MAX), Some(expected), "{name}");
        assert_eq!(loom_media_take_still(taken, u32::MAX), None, "{name}");
        assert_eq!(loom_media_width(taken), 0, "{name}");
        loom_media_close(taken);
        loom_media_close(kept);
    }
    assert_eq!(loom_media_take_still(0, u32::MAX), None);
}

#[test]
fn an_animation_keeps_its_frames() {
    for name in ["sample.gif", "plane.tgs"] {
        let id = opened(name);
        let first = frame(id, 0.0);
        assert_eq!(loom_media_take_still(id, u32::MAX), None, "{name}");
        assert_eq!(frame(id, 0.0), first, "{name}");
        assert_ne!(frame(id, 0.4), first, "{name}");
        loom_media_close(id);
    }
}

#[test]
fn a_still_taken_while_others_read_it_stays_whole() {
    let reference = opened("sample.png");
    let expected = frame(reference, 0.0);
    for round in 0..200 {
        let id = opened("sample.png");
        let start = std::sync::Barrier::new(6);
        let (start, expected) = (&start, &expected);
        let taken: usize = std::thread::scope(|scope| {
            let takers: Vec<_> = (0..3)
                .map(|_| {
                    scope.spawn(move || {
                        start.wait();
                        let taken = loom_media_take_still(id, u32::MAX);
                        taken.is_some_and(|(_, _, pixels)| {
                            assert!(pixels == *expected);
                            true
                        })
                    })
                })
                .collect();
            for _ in 0..3 {
                scope.spawn(move || {
                    let mut buffer = vec![0; expected.len()];
                    start.wait();
                    while loom_media_frame_at(id, 0.0, buffer.as_mut_slice().into()) {
                        assert!(buffer == *expected);
                    }
                });
            }
            takers.into_iter().map(|t| usize::from(t.join().unwrap())).sum()
        });
        assert_eq!(taken, 1, "round {round}");
    }
    loom_media_close(reference);
}

#[test]
fn a_video_with_wide_pixels_keeps_its_display_shape() {
    let mut data = include_bytes!("../fixtures/sample.mp4").to_vec();
    let ratio = data.windows(4).position(|name| name == b"pasp").unwrap() + 4;
    for (across, down, width) in [(2u32, 1u32, 128), (1280, 1281, 64)] {
        data[ratio..ratio + 4].copy_from_slice(&across.to_be_bytes());
        data[ratio + 4..ratio + 8].copy_from_slice(&down.to_be_bytes());
        let id = loom_media_open_bytes(data.as_slice().into());
        assert_eq!((loom_media_width(id), loom_media_height(id)), (width, 48));
        frame(id, 0.0);
        loom_media_close(id);
    }
}

#[test]
fn gif_keeps_transparency_and_delays_when_seeking_backwards() {
    use image::{Delay, Frame, RgbaImage, codecs::gif::GifEncoder};

    let mut data = Vec::new();
    let red = [240, 10, 20, 255];
    let clear = [73, 80, 255, 0];
    {
        let mut gif = GifEncoder::new(&mut data);
        for (pixels, delay) in [([red, clear], 0), ([clear, red], 30), ([red, red], 20)] {
            let image = RgbaImage::from_fn(2, 1, |x, _| image::Rgba(pixels[x as usize]));
            gif.encode_frame(Frame::from_parts(
                image,
                0,
                0,
                Delay::from_numer_denom_ms(delay, 1),
            ))
            .unwrap();
        }
    }
    let id = loom_media_open_bytes(data.as_slice().into());
    assert_eq!(loom_media_frame_count(id), 3);
    assert_eq!(loom_media_duration(id), 0.15);
    assert_eq!(frame(id, 0.13), [red, red].concat());
    assert_eq!(frame(id, 0.1), [[0; 4], red].concat());
    assert_eq!(frame(id, 0.099999), [red, [0; 4]].concat());
    assert_eq!(frame(id, 0.129999), [[0; 4], red].concat());
    loom_media_close(id);
}

fn pixel(data: &[u8]) -> [u8; 4] {
    let id = loom_media_open_bytes(data.into());
    assert_ne!(id, 0);
    let pixel = *frame(id, 0.).first_chunk().unwrap();
    loom_media_close(id);
    pixel
}

fn near(left: [u8; 4], right: [u8; 4], most: u8) -> bool {
    left.iter().zip(right).all(|(left, right)| left.abs_diff(right) <= most)
}

#[test]
fn a_video_shows_the_colour_it_was_made_from() {
    for name in ["hd", "hd-709", "hd-601", "sd-709"] {
        let shown = pixel(&fs::read(format!("fixtures/{name}.mp4")).unwrap());
        assert!(near(shown, [32, 128, 64, 255], 4), "{name}: {shown:?}");
    }
}

#[test]
fn a_colour_tag_inside_of_the_video_stream_is_enough() {
    for name in ["hd-709", "hd-601"] {
        let mut data = fs::read(format!("fixtures/{name}.mp4")).unwrap();
        let tag = data.windows(4).position(|kind| kind == b"colr").unwrap();
        data[tag..tag + 4].copy_from_slice(b"free");
        let shown = pixel(&data);
        assert!(near(shown, [32, 128, 64, 255], 4), "{name}: {shown:?}");
    }
}

#[test]
fn only_a_large_video_without_a_colour_tag_is_read_as_bt709() {
    let data = include_bytes!("../fixtures/sample.mp4");
    let place = data.windows(4).rposition(|name| name == b"avc1").unwrap() + 4;
    let shown = |width: u16, height: u16, detail: &[u8]| {
        let mut data = data.to_vec();
        data[place + 24..place + 26].copy_from_slice(&width.to_be_bytes());
        data[place + 26..place + 28].copy_from_slice(&height.to_be_bytes());
        let last = data.windows(4).position(|name| name == b"btrt").unwrap();
        data[last..last + detail.len()].copy_from_slice(detail);
        let id = loom_media_open_bytes(data.as_slice().into());
        assert_ne!(id, 0);
        let pixels = frame(id, 0.);
        loom_media_close(id);
        pixels
    };
    let small = shown(64, 48, b"btrt");
    let large = shown(1280, 48, b"btrt");
    assert!(small != large);
    assert!(shown(1279, 576, b"btrt") == small);
    assert!(shown(64, 577, b"btrt") == large);
    assert!(shown(1920, 1080, b"btrt") == large);
    for kind in [b"nclx", b"nclc"] {
        let tag = |matrix: u8| [b"colr", &kind[..], &[0, 2, 0, 2, 0, matrix]].concat();
        assert!(shown(1920, 1080, &tag(6)) == small);
        assert!(shown(1920, 1080, &tag(2)) == large);
    }
    assert!(shown(1920, 1080, b"colrprof") == large);
}

fn lottie(width: &str, height: &str, rate: &str, first: &str, last: &str) -> String {
    let rect = r#"{"ty":"rc","p":{"k":[8,8]},"s":{"k":[16,16]},"r":{"k":0}},{"ty":"fl","c":{"k":[1,0,0]},"o":{"k":100}},{"ty":"tr"}"#;
    let turn = r#"{"a":1,"k":[{"t":0,"s":[0],"o":{"x":0,"y":0},"i":{"x":1,"y":1}},{"t":9,"s":[90]}]}"#;
    format!(
        r#"{{"w":{width},"h":{height},"fr":{rate},"ip":{first},"op":{last},"layers":[{{"ty":4,"ip":{first},"op":{last},"ks":{{"r":{turn}}},"shapes":[{{"ty":"gr","it":[{rect}]}}]}}]}}"#
    )
}

#[test]
fn the_swipe_icons_of_the_chat_list_play() {
    for name in ["pin", "unpin", "mute", "unmute", "delete"] {
        let json = std::fs::read(format!("fixtures/anim_{name}.json")).unwrap();
        let id = loom_media_open_lottie_json(&json);
        assert_ne!(id, 0, "{name} is refused: {:?}", loom_media_refusal());
        assert_eq!((loom_media_width(id), loom_media_height(id)), (228, 228));
        assert_eq!((loom_media_frame_count(id), loom_media_duration(id)), (3600, 60.));
        let shown = |at: f64| frame(id, at).iter().filter(|value| **value != 0).count();
        assert!(shown(0.5) > 1000 && shown(59.99) > 1000, "{name} is empty");
        assert!(frame(id, 0.) != frame(id, 0.25), "{name} stands still");
        loom_media_close(id);
    }
}

#[test]
fn a_lottie_file_opens_without_gzip() {
    let path = "fixtures/anim_pin.json";
    let json = std::fs::read(path).unwrap();
    let ids = [
        loom_media_open_path(path.as_bytes().into()),
        loom_media_open_bytes(json.as_slice().into()),
        loom_media_open_bytes([b" \n".as_slice(), &json].concat().as_slice().into()),
    ];
    let same = loom_media_open_lottie_json(&json);
    let expected = frame(same, 0.25);
    loom_media_close(same);
    for id in ids {
        assert_ne!(id, 0);
        assert!(frame(id, 0.25) == expected);
        loom_media_close(id);
    }
}

#[test]
fn a_large_animation_opens_with_as_many_pixels_as_a_sticker_may_have() {
    for (width, height, size) in [
        (1024, 1024, (1024, 1024)),
        (1025, 1023, (1025, 1023)),
        (1080, 1080, (1024, 1024)),
        (1920, 1080, (1365, 768)),
        (1080, 1920, (768, 1365)),
        (8192, 128, (8192, 128)),
        (8192, 2048, (2048, 512)),
        (4000, 4000, (1024, 1024)),
    ] {
        let json = lottie(&width.to_string(), &height.to_string(), "30", "0", "10");
        let id = loom_media_open_lottie_json(json.as_bytes());
        assert_eq!((loom_media_width(id), loom_media_height(id)), size, "{width}x{height}");
        assert_eq!(frame(id, 0.1).len(), size.0 as usize * size.1 as usize * 4);
        loom_media_close(id);
    }
}

#[test]
fn a_refused_animation_says_why() {
    for ([width, height, rate, first, last], reason) in [
        (["8192", "2049", "30", "0", "10"], "8192x2049 is too large"),
        (["8193", "1", "30", "0", "10"], "limit"),
        (["1e9", "512", "30", "0", "10"], "limit"),
        (["0", "512", "30", "0", "10"], "limit"),
        (["-1", "512", "30", "0", "10"], "limit"),
        (["512", "512", "0", "0", "10"], "frame rate"),
        (["512", "512", "-30", "0", "10"], "frame rate"),
        (["512", "512", "0.5", "0", "10"], "0.5 frames per second"),
        (["512", "512", "1e9", "0", "10"], "frame rate"),
        (["512", "512", "30", "10", "0"], ""),
        (["512", "512", "30", "5", "5"], ""),
        (["512", "512", "60", "0", "18001"], "longer than 300 seconds"),
        (["512", "512", "60", "0", "1e9"], "longer than 300 seconds"),
        (["512", "512", "60", "-1e9", "1e9"], "longer than 300 seconds"),
    ] {
        let json = lottie(width, height, rate, first, last);
        assert_eq!(loom_media_open_lottie_json(json.as_bytes()), 0, "{json}");
        let said = loom_media_refusal().unwrap();
        println!("{width}x{height}, {rate} fps, {first} to {last}: {said}");
        assert!(!said.is_empty() && said.contains(reason), "{said}");
        assert_eq!(loom_media_refusal(), None);
    }
    for json in ["", "{", "[]", "{}"] {
        assert_eq!(loom_media_open_lottie_json(json.as_bytes()), 0);
        assert!(loom_media_refusal().is_some());
    }
    assert_eq!(loom_media_open_bytes(b"\x1f\x8bno gzip".as_slice().into()), 0);
    assert!(loom_media_refusal().unwrap().contains("gzip"));
    assert_eq!(loom_media_open_bytes(b"text".as_slice().into()), 0);
    assert_eq!(loom_media_refusal(), None);
}

#[test]
fn the_longest_animation_opens() {
    for (rate, first, last, frames, seconds) in [
        ("60", "0", "18000", 18_000, 300.),
        ("240", "0", "72000", 72_000, 300.),
    ] {
        let id = loom_media_open_lottie_json(lottie("64", "64", rate, first, last).as_bytes());
        assert_eq!(loom_media_frame_count(id), frames, "{rate} fps, {first} to {last}");
        assert!((loom_media_duration(id) - seconds).abs() < 1e-5);
        let mut starts = vec![-1.; frames as usize];
        assert!(loom_media_frame_starts(id, &mut starts));
        for index in [0, 1, frames / 2, frames - 1] {
            assert_eq!(starts[index as usize], loom_media_frame_start(id, index));
        }
        assert!(starts.is_sorted() && starts[0] == 0.);
        assert!(!loom_media_frame_starts(id, &mut starts[1..]));
        for at in [0., seconds / 2., seconds, 1e9] {
            assert_eq!(frame(id, at).len(), 64 * 64 * 4);
        }
        loom_media_close(id);
        assert!(!loom_media_frame_starts(id, &mut starts));
    }
}

#[test]
fn an_animated_webp_plays_like_the_gif_it_was_made_from() {
    let open = |name: &str| loom_media_open_path(format!("fixtures/{name}").as_bytes().into());
    let (gif, webp) = (open("sample.gif"), open("sample-animated.webp"));
    assert_eq!(loom_media_frame_count(webp), 4);
    assert_eq!(loom_media_duration(webp), loom_media_duration(gif));
    for index in [2, 0, 3, 1] {
        let start = loom_media_frame_start(gif, index);
        assert_eq!(loom_media_frame_start(webp, index), start);
        assert!(frame(webp, start) == frame(gif, start), "frame {index}");
    }
    let clear = open("clear-animated.webp");
    assert_eq!((loom_media_frame_count(clear), loom_media_duration(clear)), (5, 0.5));
    for index in 0..5_u8 {
        let pixels = frame(clear, f64::from(index) / 10.);
        let (across, green) = (|x: usize| &pixels[x * 4..x * 4 + 4], index * 50);
        let half = ((u16::from(green) * 128 + 127) / 255) as u8;
        assert_eq!(across(0), [0; 4]);
        assert_eq!(across(8), [128, half, 0, 128]);
        assert_eq!(across(15), [255, green, 0, 255]);
    }
    for id in [gif, webp, clear] {
        loom_media_close(id);
    }
}

#[test]
fn a_cut_animated_webp_shows_what_is_left() {
    let data = include_bytes!("../fixtures/sample-animated.webp");
    let whole = loom_media_open_bytes(data.as_slice().into());
    let first = frame(whole, 0.);
    loom_media_close(whole);
    let mut opened = 0;
    for length in (0..data.len()).step_by(7) {
        let id = loom_media_open_bytes(data[..length].into());
        if id != 0 {
            assert!(frame(id, 0.) == first, "{length} bytes");
            opened += 1;
        }
        loom_media_close(id);
    }
    println!("{opened} cut files open");
}

#[test]
fn an_animated_webp_opens_before_its_later_frames_are_read() {
    let mut data = include_bytes!("../fixtures/sample-animated.webp").to_vec();
    let whole = loom_media_open_bytes(data.as_slice().into());
    let third = data.windows(4).enumerate().filter(|(_, name)| name == b"VP8L").nth(2).unwrap().0;
    data[third + 8] = 0;
    let damaged = loom_media_open_bytes(data.as_slice().into());
    assert_eq!(loom_media_frame_count(damaged), 4);
    assert_eq!(loom_media_duration(damaged), loom_media_duration(whole));
    for (index, shown) in [(0, 0), (3, 1), (1, 1), (2, 1), (0, 0)] {
        let [at, expected] = [index, shown].map(|index| loom_media_frame_start(whole, index));
        assert_eq!(loom_media_frame_start(damaged, index), at);
        assert!(frame(damaged, at) == frame(whole, expected), "frame {index}");
    }
    for id in [whole, damaged] {
        loom_media_close(id);
    }
}

#[test]
fn a_gif_with_an_unknown_extension_opens() {
    let data = include_bytes!("../fixtures/sample.gif");
    let table = 13 + if data[10] & 128 != 0 { 6 << (data[10] & 7) } else { 0 };
    let unknown = [0x21, 0x42, 3, 1, 2, 3, 2, 4, 5, 0];
    let longer = [&data[..table], &unknown, &data[table..]].concat();
    let (plain, extended) = (loom_media_open_bytes(data.as_slice().into()), loom_media_open_bytes(longer.as_slice().into()));
    assert_ne!(extended, 0);
    assert_eq!(loom_media_frame_count(extended), loom_media_frame_count(plain));
    for at in [0., 0.15, 0.4, 0.9] {
        assert!(frame(extended, at) == frame(plain, at));
    }
    for id in [plain, extended] {
        loom_media_close(id);
    }
}
