use super::*;
use safer_ffi::char_p;
use std::{
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicU32, Ordering},
        mpsc::{Receiver, Sender, channel},
    },
    time::Duration,
};
use windows::{
    Graphics::Imaging::{
        BitmapAlphaMode, BitmapDecoder, BitmapPixelFormat, BitmapTransform, ColorManagementMode,
        ExifOrientationMode,
    },
    Media::{
        Core::{CodecCategory, CodecKind, CodecQuery, CodecSubtypes},
        Editing::{MediaClip, MediaComposition, VideoFramePrecision},
    },
    Storage::StorageFile,
};

const SIDE: u32 = 256;
const SECOND: i64 = 10_000_000;

#[derive(Debug, PartialEq)]
enum Event {
    Wanted,
    Finished(bool),
}

static LISTENERS: LazyLock<Mutex<HashMap<u32, Sender<Event>>>> = LazyLock::new(Mutex::default);
static LAST: AtomicU32 = AtomicU32::new(900_000);

fn send(id: u32, event: Event) {
    let listener = LISTENERS.lock().unwrap().get(&id).cloned();
    listener.unwrap().send(event).unwrap();
}

extern "C" fn on_wanted(id: u32) {
    send(id, Event::Wanted);
}

extern "C" fn on_finished(id: u32, done: bool) {
    send(id, Event::Finished(done));
}

pub(super) fn has_encoder(subtype: Result<HSTRING>) -> bool {
    ensure_apartment();
    CodecQuery::new()
        .and_then(|query| {
            query
                .FindAllAsync(CodecKind::Video, CodecCategory::Encoder, &subtype?)?
                .join()
        })
        .and_then(|codecs| codecs.Size())
        .is_ok_and(|count| count > 0)
}

pub(super) struct Run {
    id: u32,
    pub(super) path: PathBuf,
    events: Receiver<Event>,
}

impl Run {
    pub(super) fn new(name: &str, format: LoomVideoFormat) -> Self {
        let path =
            std::env::temp_dir().join(format!("loom-video-{}-{name}.mp4", std::process::id()));
        let _ = fs::remove_file(&path);
        Self::at(path, format)
    }

    fn at(path: PathBuf, format: LoomVideoFormat) -> Self {
        let id = LAST.fetch_add(1, Ordering::Relaxed);
        let (sender, events) = channel();
        LISTENERS.lock().unwrap().insert(id, sender);
        let text = char_p::new(path.to_str().unwrap());
        assert!(loom_video_start(
            id,
            text.as_ref(),
            format,
            on_wanted,
            on_finished
        ));
        Self { id, path, events }
    }

    fn event(&self) -> Event {
        self.events.recv_timeout(Duration::from_secs(60)).unwrap()
    }

    pub(super) fn frames(&self, times: &[i64], end: i64, picture: impl Fn(usize) -> Vec<u8>) {
        for (index, &time) in times.iter().enumerate() {
            assert_eq!(self.event(), Event::Wanted);
            let next = times.get(index + 1).copied().unwrap_or(end);
            loom_video_frame(self.id, picture(index).as_slice().into(), time, next - time);
        }
    }

    pub(super) fn finish(&self) -> bool {
        assert_eq!(self.event(), Event::Wanted);
        loom_video_end(self.id);
        self.event() == Event::Finished(true)
    }
}

impl Drop for Run {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.path);
    }
}

pub(super) fn format(rate: u32, rate_base: u32, key_interval: u32) -> LoomVideoFormat {
    LoomVideoFormat {
        width: SIDE,
        height: SIDE,
        rate,
        rate_base,
        bit_rate: 2_000_000,
        key_interval,
        hevc: false,
    }
}

fn quarters(index: usize) -> Vec<u8> {
    quarters_of(SIDE, SIDE, index)
}

pub(super) fn quarters_of(width: u32, height: u32, index: usize) -> Vec<u8> {
    let moving = if index.is_multiple_of(2) {
        [255, 255, 255, 255]
    } else {
        [0, 0, 0, 255]
    };
    (0..width * height)
        .flat_map(|i| match (i % width < width / 2, i / width < height / 2) {
            (true, true) => [200, 30, 30, 255],
            (false, true) => [30, 160, 60, 255],
            (true, false) => [40, 60, 210, 0],
            (false, false) => moving,
        })
        .collect()
}

fn boxes<'a>(data: &'a [u8], name: &[u8; 4]) -> Vec<&'a [u8]> {
    let mut found = Vec::new();
    let mut rest = data;
    while rest.len() >= 8 {
        let short = u32::from_be_bytes(rest[..4].try_into().unwrap()) as usize;
        let (header, size) = match short {
            0 => (8, rest.len()),
            1 => (
                16,
                u64::from_be_bytes(rest[8..16].try_into().unwrap()) as usize,
            ),
            _ => (8, short),
        };
        let kind: &[u8; 4] = rest[4..8].try_into().unwrap();
        let body = &rest[header..size];
        if kind == name {
            found.push(body);
        } else if [b"moov", b"trak", b"mdia", b"minf", b"stbl"].contains(&kind) {
            found.extend(boxes(body, name));
        }
        rest = &rest[size..];
    }
    found
}

fn table(file: &[u8], name: &[u8; 4], columns: usize) -> Vec<Vec<u32>> {
    let body = boxes(file, name)[0];
    let words: Vec<u32> = body[8..]
        .as_chunks::<4>()
        .0
        .iter()
        .map(|word| u32::from_be_bytes(*word))
        .collect();
    words.chunks_exact(columns).map(<[u32]>::to_vec).collect()
}

pub(super) fn frame_count(path: &Path) -> u32 {
    table(&fs::read(path).unwrap(), b"stts", 2)
        .iter()
        .map(|entry| entry[0])
        .sum()
}

fn is_in_order(path: &Path) -> bool {
    boxes(&fs::read(path).unwrap(), b"ctts").is_empty()
}

fn key_frames(path: &Path) -> Vec<u32> {
    table(&fs::read(path).unwrap(), b"stss", 1).concat()
}

fn clip(path: &Path) -> MediaClip {
    let file = StorageFile::GetFileFromPathAsync(&HSTRING::from(path))
        .unwrap()
        .join()
        .unwrap();
    MediaClip::CreateFromFileAsync(&file)
        .unwrap()
        .join()
        .unwrap()
}

fn says_bt709(path: &Path) -> bool {
    let wanted = [b"colrnclx".as_slice(), &[0, 1, 0, 1, 0, 1]].concat();
    fs::read(path)
        .unwrap()
        .windows(wanted.len())
        .any(|part| part == wanted)
}

fn read_as_bt601(color: &[u8]) -> [u8; 3] {
    let [r, g, b] = [0, 1, 2].map(|channel| f32::from(color[channel]));
    let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    let (blue, red) = ((b - luma) / 1.8556, (r - luma) / 1.5748);
    [
        luma + 1.402 * red,
        luma - 0.344_136 * blue - 0.714_136 * red,
        luma + 1.772 * blue,
    ]
    .map(|value| value.round().clamp(0., 255.) as u8)
}

fn is_near(found: &[u8], wanted: &[u8]) -> bool {
    found.iter().zip(wanted).all(|(a, b)| a.abs_diff(*b) <= 8)
}

fn assert_pictures(path: &Path, width: u32, height: u32, times: &[i64], indices: &[usize]) {
    assert!(says_bt709(path));
    let mut ignores_the_file = None;
    for &index in indices {
        let pixels = picture(path, times[index] + SECOND / 50, width, height);
        let wanted = quarters_of(width, height, index);
        for (x, y) in [(1, 1), (3, 1), (1, 3), (3, 3)] {
            let start = ((height / 4 * y * width + width / 4 * x) * 4) as usize;
            let (found, wanted) = (&pixels[start..start + 3], &wanted[start..start + 3]);
            let ignores =
                *ignores_the_file.get_or_insert_with(|| is_near(found, &read_as_bt601(wanted)));
            let near = if ignores {
                is_near(found, &read_as_bt601(wanted))
            } else {
                is_near(found, wanted)
            };
            assert!(near, "frame {index} at {x},{y}: {found:?}, not {wanted:?}");
        }
    }
}

fn picture(path: &Path, time: i64, width: u32, height: u32) -> Vec<u8> {
    let film = MediaComposition::new().unwrap();
    film.Clips().unwrap().Append(&clip(path)).unwrap();
    let picture = film
        .GetThumbnailAsync(
            TimeSpan { Duration: time },
            width.cast_signed(),
            height.cast_signed(),
            VideoFramePrecision::NearestFrame,
        )
        .unwrap()
        .join()
        .unwrap();
    let decoder = BitmapDecoder::CreateAsync(&picture)
        .unwrap()
        .join()
        .unwrap();
    assert_eq!(
        (
            decoder.PixelWidth().unwrap(),
            decoder.PixelHeight().unwrap()
        ),
        (width, height)
    );
    decoder
        .GetPixelDataTransformedAsync(
            BitmapPixelFormat::Rgba8,
            BitmapAlphaMode::Ignore,
            &BitmapTransform::new().unwrap(),
            ExifOrientationMode::IgnoreExifOrientation,
            ColorManagementMode::DoNotColorManage,
        )
        .unwrap()
        .join()
        .unwrap()
        .DetachPixelData()
        .unwrap()
        .to_vec()
}

#[test]
fn every_frame_keeps_its_time_color_and_place() {
    if !has_encoder(CodecSubtypes::VideoFormatH264()) {
        return;
    }
    let run = Run::new("quarters", format(10, 1, 3));
    let times: Vec<i64> = (0..10).map(|index| index * SECOND / 10).collect();
    run.frames(&times, SECOND, quarters);
    assert!(run.finish());
    assert_eq!(clip(&run.path).OriginalDuration().unwrap().Duration, SECOND);
    assert_eq!(frame_count(&run.path), 10);
    assert_eq!(key_frames(&run.path), [1, 4, 7, 10]);
    assert!(is_in_order(&run.path));
    assert_pictures(&run.path, SIDE, SIDE, &times, &[0, 3, 8]);
}

#[test]
fn frame_rates_are_kept() {
    if !has_encoder(CodecSubtypes::VideoFormatH264()) {
        return;
    }
    for (rate, base) in [
        (24, 1),
        (30, 1),
        (60, 1),
        (30_000, 1_001),
        (10_000_000, 333_333),
    ] {
        let run = Run::new(&format!("rate-{rate}-{base}"), format(rate, base, 30));
        let time = |index: i64| index * SECOND * i64::from(base) / i64::from(rate);
        let times: Vec<i64> = (0..48).map(time).collect();
        run.frames(&times, time(48), quarters);
        assert!(run.finish());
        assert_eq!(frame_count(&run.path), 48, "{rate}/{base}");
    }
}

#[test]
fn hevc_works_with_a_graphics_card_that_encodes_it() {
    if !has_encoder(CodecSubtypes::VideoFormatHevc()) {
        return;
    }
    let run = Run::new(
        "hevc",
        LoomVideoFormat {
            hevc: true,
            ..format(10, 1, 3)
        },
    );
    let first = run.event();
    if first == Event::Finished(false) {
        return;
    }
    send(run.id, first);
    let times: Vec<i64> = (0..10).map(|index| index * SECOND / 10).collect();
    run.frames(&times, SECOND, quarters);
    assert!(run.finish());
    assert_eq!(frame_count(&run.path), 10);
    assert_eq!(key_frames(&run.path), [1, 4, 7, 10]);
    assert!(is_in_order(&run.path));
}

#[test]
fn small_videos_work_without_the_graphics_card() {
    if !has_encoder(CodecSubtypes::VideoFormatH264()) {
        return;
    }
    let small = LoomVideoFormat {
        width: 96,
        height: 64,
        ..format(10, 1, 2)
    };
    let run = Run::new("small", small);
    let times: Vec<i64> = (0..6).map(|index| index * SECOND / 10).collect();
    run.frames(&times, 6 * SECOND / 10, |index| quarters_of(96, 64, index));
    assert!(run.finish());
    assert_eq!(frame_count(&run.path), 6);
    assert_eq!(key_frames(&run.path), [1, 3, 5]);
    assert!(is_in_order(&run.path));
    assert_pictures(&run.path, 96, 64, &times, &[0, 1, 4]);
}

#[test]
fn a_cancelled_export_leaves_no_file() {
    if !has_encoder(CodecSubtypes::VideoFormatH264()) {
        return;
    }
    for sent in [0, 1, 5] {
        let run = Run::new(&format!("cancel-{sent}"), format(10, 1, 3));
        let times: Vec<i64> = (0..sent).map(|index| index * SECOND / 10).collect();
        run.frames(&times, sent * SECOND / 10, quarters);
        assert_eq!(run.event(), Event::Wanted);
        assert!(run.path.exists());
        loom_video_cancel(run.id);
        assert_eq!(run.event(), Event::Finished(false));
        assert!(!run.path.exists());
        loom_video_frame(run.id, quarters(0).as_slice().into(), 0, 1);
        loom_video_end(run.id);
        loom_video_cancel(run.id);
    }
}

#[test]
fn a_frame_of_another_size_stops_the_export() {
    if !has_encoder(CodecSubtypes::VideoFormatH264()) {
        return;
    }
    let run = Run::new("size", format(10, 1, 3));
    assert_eq!(run.event(), Event::Wanted);
    loom_video_frame(run.id, vec![0; 16].as_slice().into(), 0, SECOND);
    assert_eq!(run.event(), Event::Finished(false));
    assert!(!run.path.exists());
}

#[test]
fn an_existing_file_stays_as_it_is() {
    let path = std::env::temp_dir().join(format!("loom-video-{}-kept.mp4", std::process::id()));
    fs::write(&path, b"mine").unwrap();
    let run = Run::at(path, format(10, 1, 3));
    assert_eq!(run.event(), Event::Finished(false));
    assert_eq!(fs::read(&run.path).unwrap(), b"mine");
}

#[test]
fn a_format_that_windows_cannot_encode_leaves_no_file() {
    let run = Run::new(
        "format",
        LoomVideoFormat {
            width: 0,
            ..format(10, 1, 3)
        },
    );
    assert_eq!(run.event(), Event::Finished(false));
    assert!(!run.path.exists());
}

#[test]
fn nv12_matches_bt709_for_each_pixel_and_complete_block() {
    assert_eq!(nv12(&[0; 16], 2), [16, 16, 16, 16, 128, 128]);
    assert_eq!(nv12(&[255; 16], 2), [235, 235, 235, 235, 128, 128]);
    let mut seed = 17u32;
    for height in [2, 7, 8] {
        for width in [1, 2, 3, 6, 15, 16, 17, 63, 64, 65, 642] {
            let pixels: Vec<_> = (0..width * height)
                .map(|_| {
                    seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                    seed.to_le_bytes()
                })
                .collect();
            let mut expected = Vec::new();
            for &[r, g, b, _] in &pixels {
                let [r, g, b] = [r, g, b].map(i32::from);
                expected.push((16 + ((11_966 * r + 40_254 * g + 4_064 * b + 32_768) >> 16)) as u8);
            }
            for rows in pixels.chunks_exact(2 * width) {
                for x in (0..width - 1).step_by(2) {
                    let [r, g, b] = [0, 1, 2].map(|channel| {
                        [x, x + 1, x + width, x + width + 1]
                            .map(|i| i32::from(rows[i][channel]))
                            .into_iter()
                            .sum::<i32>()
                    });
                    expected.push(
                        (128 + ((-6_596 * r - 22_189 * g + 28_785 * b + 131_072) >> 18)) as u8,
                    );
                    expected.push(
                        (128 + ((28_784 * r - 26_145 * g - 2_639 * b + 131_072) >> 18)) as u8,
                    );
                }
            }
            assert_eq!(nv12(pixels.as_flattened(), width), expected);
        }
    }
}
