use super::{MAX_DURATION, Media, Size, colors::Colors, frames::Frames, shown_for};
use image::{AnimationDecoder, ImageDecoder, Rgba, codecs::webp::WebPDecoder};
use std::io::Cursor;

pub(super) fn animation(data: &[u8]) -> Option<Media> {
    let mut decoder = WebPDecoder::new(Cursor::new(data)).ok()?;
    if !decoder.has_animation() {
        return None;
    }
    let (width, height) = decoder.dimensions();
    let size = Size::new(width, height)?;
    decoder.set_background_color(Rgba([0; 4])).ok()?;
    let colors = Colors::of::<4>(&mut decoder);
    let mut frames = Frames::new(size);
    let (mut starts, mut duration) = (Vec::new(), 0);
    for frame in decoder.into_frames() {
        let Ok(frame) = frame else { break };
        let (milliseconds, parts) = frame.delay().numer_denom_ms();
        starts.push(duration);
        duration += shown_for(u64::from(milliseconds) * 1000 / u64::from(parts.max(1)));
        if duration > MAX_DURATION {
            return None;
        }
        let mut pixels = frame.into_buffer().into_raw();
        if let Some(colors) = &colors {
            colors.apply::<4>(&mut pixels);
        }
        frames.push(pixels)?;
    }
    if starts.len() < 2 {
        return None;
    }
    Media::animation(starts, duration, frames)
}
