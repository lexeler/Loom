#![forbid(unsafe_code)]

mod colors;
mod frames;
mod gif;
mod heif;
mod jpeg;
mod large_png;
mod png_thumb;
mod process;
mod resample;
mod sound;
mod stickers;
mod still;
mod video;
mod vp8;
mod webp;
#[cfg(unix)]
mod writer;

pub use sound::{SOUND_RATE, decode_sound};
pub use stickers::{STICKER_REST, loom_media_rest};
#[cfg(unix)]
pub use writer::{VideoFormat, VideoTime, VideoWriter};

use colors::Colors;
use flate2::read::GzDecoder;
use frames::Frames;
use image::{ColorType, ImageDecoder, ImageFormat, ImageReader, Limits, metadata::Orientation};
use jpeg::Jpeg;
use safer_ffi::{prelude::*, slice};
use std::{
    cell::RefCell,
    collections::HashMap,
    fs::File,
    io::{Cursor, Read},
    panic::{AssertUnwindSafe, catch_unwind},
    sync::{Arc, LazyLock, Mutex},
};
use tlottie::Composition;

const MAX_INPUT: usize = 32 << 20;
const MAX_INFO: usize = 128 << 10;
pub const MAX_LOTTIE_JSON_BYTES: usize = 4 << 20;
const MAX_EDGE: u32 = 8192;
const MAX_PIXELS: usize = 16 << 20;
const MAX_STICKER_PIXELS: usize = 1 << 20;
const MAX_OUTPUT: usize = 256 << 20;
const MAX_FRAMES: usize = 600;
const SECOND: u64 = 1_000_000;
const MAX_DURATION: u64 = 300 * SECOND;

fn shown_for(delay: u64) -> u64 {
    if delay < 11_000 { 100_000 } else { delay }
}

fn read_bounded(input: impl Read, limit: usize) -> Option<Vec<u8>> {
    read_bounded_with_hint(input, limit, 0)
}

fn read_bounded_with_hint(mut input: impl Read, limit: usize, hint: usize) -> Option<Vec<u8>> {
    let mut data = Vec::new();
    data.try_reserve_exact(hint.min(limit)).ok()?;
    input
        .by_ref()
        .take(limit as u64)
        .read_to_end(&mut data)
        .ok()?;
    if data.len() == limit && input.read(&mut [0]).ok()? != 0 {
        return None;
    }
    Some(data)
}

#[derive(Clone, Copy)]
struct Size {
    width: u32,
    height: u32,
    bytes: usize,
}

impl Size {
    fn new(width: u32, height: u32) -> Option<Self> {
        if !(1..=MAX_EDGE).contains(&width) || !(1..=MAX_EDGE).contains(&height) {
            return None;
        }
        let pixels = width as usize * height as usize;
        (pixels <= MAX_PIXELS).then_some(Self {
            width,
            height,
            bytes: pixels * 4,
        })
    }

    fn at_most(self, pixels: usize) -> Self {
        if self.bytes / 4 <= pixels {
            return self;
        }
        let scale = (pixels as f64 / (self.bytes / 4) as f64).sqrt();
        let side = |side: u32| ((f64::from(side) * scale) as u32).max(1);
        Self::new(side(self.width), side(self.height)).unwrap_or(self)
    }
}

enum Source {
    Pixels(Vec<u8>),
    Frames(Frames),
    Gif(gif::Gif),
    Webp(webp::Webp),
    Sticker(Arc<Composition>),
    Clip(video::Clip),
    Packed(still::Packed),
}

fn premultiplied(pixel: [u8; 4]) -> [u8; 4] {
    const LOW: u32 = 0x00ff_00ff;
    let word = u32::from_le_bytes(pixel);
    let alpha = word >> 24;
    let scaled = |pair: u32| {
        let pair = pair * alpha + 0x007f_007f;
        (pair + 0x0001_0001 + (pair >> 8 & LOW)) >> 8 & LOW
    };
    let (red_blue, green) = (scaled(word & LOW), scaled(word >> 8 & 0xff));
    (red_blue | green << 8 | alpha << 24).to_le_bytes()
}

fn premultiply(pixels: &mut [u8]) {
    for block in pixels.as_chunks_mut::<4>().0.chunks_mut(32) {
        let (all, any) = block.iter().fold((u32::MAX, 0), |(all, any), &pixel| {
            let word = u32::from_ne_bytes(pixel);
            (all & word, any | word)
        });
        match [all, any].map(|word| word.to_ne_bytes()[3]) {
            [255, _] => {}
            [_, 0] => block.fill([0; 4]),
            _ => block.iter_mut().for_each(|pixel| *pixel = premultiplied(*pixel)),
        }
    }
}

struct Media {
    size: Size,
    starts: Vec<u64>,
    duration: u64,
    source: Source,
}

impl Media {
    fn open(data: &[u8]) -> Option<Self> {
        if data.is_empty() || data.len() > MAX_INPUT {
            return None;
        }
        if data.starts_with(&[0x1f, 0x8b]) {
            return refusing(Self::sticker(data));
        }
        if data.trim_ascii_start().starts_with(b"{") {
            return refusing(Self::lottie(data));
        }
        if data.starts_with(b"\x1aE\xdf\xa3") {
            return video::decode(data, "matroska", "libvpx-vp9");
        }
        if matches!(data.get(4..8), Some(b"ftyp" | b"wide" | b"mdat" | b"moov")) {
            return refusing(if heif::is_picture(data) {
                heif::decode(data)
            } else {
                video::film(data)
            });
        }
        let mut limits = Limits::default();
        limits.max_image_width = Some(MAX_EDGE);
        limits.max_image_height = Some(MAX_EDGE);
        limits.max_alloc = Some(128 << 20);
        let format = image::guess_format(data).ok()?;
        if format == ImageFormat::WebP
            && let Some(animation) = webp::animation(data)
        {
            return Some(animation);
        }
        match format {
            ImageFormat::Gif => gif::decode(data),
            ImageFormat::WebP => {
                let mut decoder = vp8::Webp::new(data).ok()?;
                decoder.set_limits(limits).ok()?;
                Self::photo(decoder)
            }
            ImageFormat::Jpeg => Self::photo(Jpeg::new(data)?),
            ImageFormat::Png => {
                let mut reader = ImageReader::with_format(Cursor::new(data), format);
                reader.limits(limits);
                let decoder = reader.into_decoder().ok().filter(|decoder| {
                    let (width, height) = decoder.dimensions();
                    Size::new(width, height).is_some()
                });
                match decoder {
                    Some(decoder) => Self::photo(decoder),
                    None => large_png::decode(data),
                }
            }
            _ => None,
        }
    }

    fn still(size: Size, premultiplied: Vec<u8>) -> Option<Self> {
        if premultiplied.len() != size.bytes {
            return None;
        }
        Some(Self {
            size,
            starts: vec![0],
            duration: 0,
            source: Source::Pixels(premultiplied),
        })
    }

    fn photo(mut decoder: impl ImageDecoder) -> Option<Self> {
        let (width, height) = decoder.dimensions();
        let size = Size::new(width, height)?;
        let orientation = decoder.orientation().unwrap_or(Orientation::NoTransforms);
        let opaque = match decoder.color_type() {
            ColorType::Rgb8 => still::opaque::<3>,
            ColorType::L8 => still::opaque::<1>,
            _ => return Self::blended(decoder, orientation),
        };
        let (size, source) = opaque(decoder, size, orientation)?;
        Some(Self {
            size,
            starts: vec![0],
            duration: 0,
            source,
        })
    }

    fn blended(mut decoder: impl ImageDecoder, orientation: Orientation) -> Option<Self> {
        let colors = Colors::of::<4>(&mut decoder);
        let mut image = image::DynamicImage::from_decoder(decoder).ok()?;
        image.apply_orientation(orientation);
        let pixels = image.into_rgba8();
        let size = Size::new(pixels.width(), pixels.height())?;
        let mut pixels = pixels.into_raw();
        if let Some(colors) = colors {
            colors.apply::<4>(&mut pixels);
        }
        premultiply(&mut pixels);
        Self::still(size, pixels)
    }

    fn animation(starts: Vec<u64>, duration: u64, frames: Frames) -> Option<Self> {
        if starts.is_empty()
            || starts.len() > MAX_FRAMES
            || duration > MAX_DURATION
            || starts.len() != frames.len()
        {
            return None;
        }
        Some(Self {
            size: frames.size,
            starts,
            duration,
            source: Source::Frames(frames.finish()),
        })
    }

    fn sticker(data: &[u8]) -> Result<Self, String> {
        let json = read_bounded(GzDecoder::new(data), MAX_LOTTIE_JSON_BYTES)
            .ok_or("broken gzip data or more than 4 MiB of JSON")?;
        Self::lottie(&json)
    }

    fn lottie(json: &[u8]) -> Result<Self, String> {
        if json.len() > MAX_LOTTIE_JSON_BYTES {
            return Err("more than 4 MiB of JSON".into());
        }
        let limits = tlottie::Limits {
            max_input_bytes: MAX_LOTTIE_JSON_BYTES,
            max_dimension: MAX_EDGE,
            ..Default::default()
        };
        let comp = Composition::parse(json, &limits).map_err(|e| e.to_string())?;
        let size = Size::new(comp.width, comp.height)
            .ok_or_else(|| format!("{}x{} is too large", comp.width, comp.height))?
            .at_most(MAX_STICKER_PIXELS);
        let count = comp.frame_count();
        let rate = f64::from(comp.frame_rate);
        if !(1.0..=240.0).contains(&rate) {
            return Err(format!("{rate} frames per second, not 1 to 240"));
        }
        let timestamp = |i: u32| (f64::from(i) * SECOND as f64 / rate).round() as u64;
        let duration = timestamp(count);
        if duration > MAX_DURATION {
            return Err("longer than 300 seconds".into());
        }
        Ok(Self {
            size,
            starts: (0..count).map(timestamp).collect(),
            duration,
            source: Source::Sticker(Arc::new(comp)),
        })
    }

    fn duration_seconds(&self) -> f64 {
        match &self.source {
            Source::Pixels(_)
            | Source::Packed(_)
            | Source::Frames(_)
            | Source::Gif(_)
            | Source::Webp(_)
            | Source::Clip(_) => self.duration as f64 / SECOND as f64,
            Source::Sticker(comp) => self.starts.len() as f64 / f64::from(comp.frame_rate),
        }
    }

    fn index(&self, seconds: f64) -> Option<usize> {
        if !seconds.is_finite() {
            return None;
        }
        let time = (seconds * SECOND as f64).round() as u64;
        self.starts
            .partition_point(|&start| start <= time)
            .checked_sub(1)
    }

    fn scaled(&self, edge: u32) -> Option<Size> {
        let Size { width, height, .. } = self.size;
        let longest = width.max(height);
        if edge >= longest || !matches!(self.source, Source::Sticker(_)) {
            return Some(self.size);
        }
        let side = |side: u32| (side * edge.max(1)).div_ceil(longest);
        Size::new(side(width), side(height))
    }

    fn take(&self, seconds: f64, edge: u32) -> Option<(u32, u32, Vec<u8>)> {
        let index = self.index(seconds)?;
        let size = self.scaled(edge)?;
        let pixels = match &self.source {
            Source::Clip(clip) => clip.take(index, &self.starts, size.bytes)?,
            Source::Frames(frames) => frames.take(index),
            Source::Gif(gif) => gif.take(index)?,
            Source::Webp(webp) => webp.take(index)?,
            Source::Pixels(_) | Source::Packed(_) | Source::Sticker(_) => {
                let mut pixels = vec![0; size.bytes];
                self.draw(index, size, &mut pixels)?;
                pixels
            }
        };
        Some((size.width, size.height, pixels))
    }

    fn render(&self, seconds: f64, out: &mut [u8]) -> Option<()> {
        self.draw(
            self.index(seconds)?,
            self.size,
            out.get_mut(..self.size.bytes)?,
        )
    }

    fn draw(&self, index: usize, size: Size, out: &mut [u8]) -> Option<()> {
        match &self.source {
            Source::Pixels(pixels) => out.copy_from_slice(pixels),
            Source::Packed(packed) => packed.copy_to(out),
            Source::Frames(frames) => frames.render(index, out),
            Source::Gif(gif) => gif.render(index, out)?,
            Source::Webp(webp) => webp.render(index, out)?,
            Source::Clip(clip) => clip.render(index, &self.starts, out)?,
            Source::Sticker(comp) => stickers::render(comp, index, size, out)?,
        }
        Some(())
    }
}

#[derive(Default)]
struct Registry {
    next: u64,
    items: HashMap<u64, Arc<Media>>,
}

static REGISTRY: LazyLock<Mutex<Registry>> = LazyLock::new(Default::default);

thread_local! {
    static REFUSAL: RefCell<Option<String>> = const { RefCell::new(None) };
}

fn refusing(opened: Result<Media, String>) -> Option<Media> {
    opened.map_err(|reason| REFUSAL.set(Some(reason))).ok()
}

pub fn loom_media_refusal() -> Option<String> {
    REFUSAL.take()
}

fn register(open: impl FnOnce() -> Option<Media>) -> u64 {
    REFUSAL.set(None);
    catch_unwind(AssertUnwindSafe(|| {
        let media = Arc::new(open()?);
        let mut registry = REGISTRY.lock().ok()?;
        let id = registry.next.checked_add(1)?;
        registry.next = id;
        registry.items.insert(id, media);
        Some(id)
    }))
    .ok()
    .flatten()
    .unwrap_or(0)
}

fn get(id: u64) -> Option<Arc<Media>> {
    REGISTRY.lock().ok()?.items.get(&id).cloned()
}

pub fn loom_media_open_path(utf8: slice::Ref<'_, u8>) -> u64 {
    register(|| {
        if utf8.len() > 32_768 {
            return None;
        }
        let path = std::str::from_utf8(&utf8).ok()?;
        let file = File::open(path).ok()?;
        let meta = file.metadata().ok()?;
        if !meta.is_file() {
            return None;
        }
        if meta.len() > MAX_INPUT as u64 {
            REFUSAL.set(Some("larger than 32 MiB".into()));
            return None;
        }
        let data = read_bounded_with_hint(file, MAX_INPUT, meta.len() as usize)?;
        Media::open(&data)
    })
}

pub fn loom_media_open_bytes(data: slice::Ref<'_, u8>) -> u64 {
    register(|| Media::open(&data))
}

pub fn loom_media_open_lottie_json(json: &[u8]) -> u64 {
    register(|| refusing(Media::lottie(json)))
}

#[ffi_export]
pub fn loom_media_close(id: u64) {
    if let Ok(mut registry) = REGISTRY.lock() {
        registry.items.remove(&id);
    }
}

#[ffi_export]
pub fn loom_media_width(id: u64) -> u32 {
    get(id).map_or(0, |m| m.size.width)
}

#[ffi_export]
pub fn loom_media_height(id: u64) -> u32 {
    get(id).map_or(0, |m| m.size.height)
}

#[ffi_export]
pub fn loom_media_frame_count(id: u64) -> u32 {
    get(id).map_or(0, |m| m.starts.len() as u32)
}

#[ffi_export]
pub fn loom_media_frame_start(id: u64, index: u32) -> f64 {
    get(id)
        .and_then(|m| m.starts.get(index as usize).map(|start| *start as f64 / SECOND as f64))
        .unwrap_or(0.0)
}

pub fn loom_media_frame_starts(id: u64, seconds: &mut [f64]) -> bool {
    let Some(media) = get(id).filter(|m| m.starts.len() == seconds.len()) else {
        return false;
    };
    for (seconds, start) in seconds.iter_mut().zip(&media.starts) {
        *seconds = *start as f64 / SECOND as f64;
    }
    true
}

#[ffi_export]
pub fn loom_media_duration(id: u64) -> f64 {
    get(id).map_or(0.0, |m| m.duration_seconds())
}

#[ffi_export]
pub fn loom_media_clock(id: u64, elapsed_seconds: f64, repeat: bool) -> f64 {
    let Some(media) = get(id) else {
        return 0.0;
    };
    if media.duration == 0 || !elapsed_seconds.is_finite() || elapsed_seconds <= 0.0 {
        return 0.0;
    }
    let duration = media.duration_seconds();
    if !repeat {
        return elapsed_seconds.min(duration);
    }
    let position = ((elapsed_seconds % duration) * SECOND as f64).round() as u64;
    (position % media.duration) as f64 / SECOND as f64
}

pub fn loom_media_frame_at(id: u64, seconds: f64, mut rgba: slice::Mut<'_, u8>) -> bool {
    catch_unwind(AssertUnwindSafe(|| get(id)?.render(seconds, &mut rgba)))
        .is_ok_and(|result| result.is_some())
}

pub fn loom_media_take_frame(id: u64, seconds: f64, edge: u32) -> Option<(u32, u32, Vec<u8>)> {
    catch_unwind(AssertUnwindSafe(|| get(id)?.take(seconds, edge))).ok()?
}

pub fn loom_media_scales(id: u64) -> bool {
    get(id).is_some_and(|m| matches!(m.source, Source::Sticker(_)))
}

pub fn loom_media_frame_index(id: u64, seconds: f64) -> Option<usize> {
    get(id)?.index(seconds)
}

pub fn loom_media_take_png_path(path: &str, expected: Option<(u32, u32)>, side: u32) -> Option<(u32, u32, Vec<u8>)> {
    if side == u32::MAX { return None; }
    let mut file = File::open(path).ok()?;
    let meta = file.metadata().ok()?;
    if !meta.is_file() || meta.len() < 8 || meta.len() > MAX_INPUT as u64 { return None; }
    let mut signature = [0; 8];
    file.read_exact(&mut signature).ok()?;
    if signature != *b"\x89PNG\r\n\x1a\n" { return None; }
    let data = read_bounded_with_hint(Cursor::new(signature).chain(file), MAX_INPUT, meta.len() as usize)?;
    png_thumb::take(&data, expected, side)
}

pub fn loom_media_take_still(id: u64, side: u32) -> Option<(u32, u32, Vec<u8>)> {
    let mut registry = REGISTRY.lock().ok()?;
    let still = registry
        .items
        .get(&id)
        .is_some_and(|m| matches!(m.source, Source::Pixels(_) | Source::Packed(_)));
    if !still {
        return None;
    }
    let media = registry.items.remove(&id)?;
    drop(registry);
    let Size { width, height, .. } = media.size;
    let step = still::step((width, height), side);
    let pixels = match &media.source {
        Source::Pixels(pixels) if step > 1 => still::shrunk::<4>(pixels, width, step),
        Source::Packed(packed) if step > 1 => packed.shrunk(width, step),
        _ => match Arc::try_unwrap(media) {
            Ok(Media { source: Source::Pixels(pixels), .. }) => pixels,
            Ok(Media { source: Source::Packed(packed), .. }) => packed.widened(),
            Ok(_) => return None,
            Err(shared) => shared.take(0., u32::MAX)?.2,
        },
    };
    Some((width.div_ceil(step), height.div_ceil(step), pixels))
}

#[ffi_export(rename = "loom_media_open_path")]
fn open_path(utf8: Option<slice::Ref<'_, u8>>) -> u64 {
    utf8.map_or(0, loom_media_open_path)
}

#[ffi_export(rename = "loom_media_open_bytes")]
fn open_bytes(data: Option<slice::Ref<'_, u8>>) -> u64 {
    data.map_or(0, loom_media_open_bytes)
}

#[ffi_export(rename = "loom_media_frame_at")]
fn frame_at(id: u64, seconds: f64, rgba: Option<slice::Mut<'_, u8>>) -> bool {
    rgba.is_some_and(|buffer| loom_media_frame_at(id, seconds, buffer))
}

#[cfg(test)]
mod malformed;
