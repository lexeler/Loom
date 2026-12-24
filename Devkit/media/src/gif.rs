use super::{MAX_DURATION, MAX_PIXELS, Media, Size, frames::Frames, shown_for};
use gif::{ColorOutput, DecodeOptions, Decoder, DecodingError, DisposalMethod, Frame};
use std::io::{Cursor, ErrorKind};

type Word = [u8; 4];

const MAX_CANVAS_AND_FRAME: usize = 2 * MAX_PIXELS;

struct Patch {
    left: usize,
    top: usize,
    width: usize,
    height: usize,
    dispose: DisposalMethod,
    delay: u64,
    colors: [u32; 256],
    transparent: bool,
}

impl Patch {
    fn new(frame: &Frame, shared: Option<&[u8]>) -> Self {
        let mut colors = [0; 256];
        let palette = frame.palette.as_deref().or(shared).unwrap_or_default();
        for (color, &[red, green, blue]) in colors.iter_mut().zip(palette.as_chunks().0) {
            *color = u32::from_ne_bytes([red, green, blue, 255]);
        }
        if let Some(index) = frame.transparent {
            colors[usize::from(index)] = 0;
        }
        Self {
            left: frame.left.into(),
            top: frame.top.into(),
            width: frame.width.into(),
            height: frame.height.into(),
            dispose: frame.dispose,
            delay: shown_for(u64::from(frame.delay) * 10_000),
            colors,
            transparent: colors.contains(&0),
        }
    }

    fn rows<'a>(
        &self,
        canvas: &'a mut [u8],
        across: usize,
    ) -> impl Iterator<Item = &'a mut [Word]> {
        let left = self.left.min(across);
        let right = (self.left + self.width).min(across);
        let rows = canvas.as_chunks_mut().0.chunks_exact_mut(across);
        rows.skip(self.top)
            .take(self.height)
            .map(move |row| &mut row[left..right])
    }

    fn draw(&self, indexes: &[u8], canvas: &mut [u8], across: usize) {
        for (row, indexes) in self
            .rows(canvas, across)
            .zip(indexes.chunks_exact(self.width))
        {
            if self.transparent {
                for (pixel, &index) in row.iter_mut().zip(indexes) {
                    let color = self.colors[usize::from(index)];
                    *pixel = if color == 0 {
                        *pixel
                    } else {
                        color.to_ne_bytes()
                    };
                }
            } else {
                for (pixel, &index) in row.iter_mut().zip(indexes) {
                    *pixel = self.colors[usize::from(index)].to_ne_bytes();
                }
            }
        }
    }
}

fn next(
    gif: &mut Decoder<Cursor<&[u8]>>,
    area: usize,
    indexes: &mut Vec<u8>,
) -> Result<Option<Patch>, DecodingError> {
    gif.next_frame_info()?;
    let Some(frame) = gif.current_frame_info() else {
        return Ok(None);
    };
    let patch = Patch::new(frame, gif.global_palette());
    let pixels = patch.width * patch.height;
    if pixels == 0 || area + pixels > MAX_CANVAS_AND_FRAME {
        return Err(DecodingError::OutOfMemory);
    }
    indexes.resize(pixels, 0);
    gif.read_into_buffer(indexes)?;
    Ok(Some(patch))
}

fn ended(error: &DecodingError) -> bool {
    match error {
        DecodingError::UnexpectedEof => true,
        DecodingError::Io(error) => error.kind() == ErrorKind::UnexpectedEof,
        _ => false,
    }
}

pub(super) fn decode(data: &[u8]) -> Option<Media> {
    let mut options = DecodeOptions::new();
    options.set_color_output(ColorOutput::Indexed);
    options.allow_unknown_blocks(true);
    let mut gif = options.read_info(Cursor::new(data)).ok()?;
    let size = Size::new(gif.width().into(), gif.height().into())?;
    let across = size.width as usize;
    let mut frames = Frames::new(size);
    let mut canvas = vec![0; size.bytes];
    let (mut shown, mut indexes) = (Vec::new(), Vec::new());
    let (mut starts, mut duration) = (Vec::new(), 0);
    loop {
        let patch = match next(&mut gif, size.bytes / 4, &mut indexes) {
            Ok(Some(patch)) => patch,
            Ok(None) => break,
            Err(error) if ended(&error) && !starts.is_empty() => break,
            Err(_) => return None,
        };
        let keeps = matches!(patch.dispose, DisposalMethod::Any | DisposalMethod::Keep);
        if keeps {
            patch.draw(&indexes, &mut canvas, across);
        }
        shown.clear();
        shown.extend_from_slice(&canvas);
        if !keeps {
            patch.draw(&indexes, &mut shown, across);
        }
        if patch.dispose == DisposalMethod::Background {
            for row in patch.rows(&mut canvas, across) {
                row.fill([0; 4]);
            }
        }
        starts.push(duration);
        duration += patch.delay;
        if duration > MAX_DURATION {
            return None;
        }
        shown = frames.push_premultiplied(shown)?;
    }
    Media::animation(starts, duration, frames)
}

#[cfg(test)]
mod tests {
    use super::*;
    use ::gif::Encoder;
    use image::{AnimationDecoder, codecs::gif::GifDecoder};

    struct Rng(u64);

    impl Rng {
        fn below(&mut self, count: usize) -> usize {
            self.0 = self
                .0
                .wrapping_mul(6_364_136_223_846_793_005)
                .wrapping_add(1_442_695_040_888_963_407);
            (self.0 >> 33) as usize % count
        }
    }

    fn sample(rng: &mut Rng) -> Vec<u8> {
        let (across, down) = (1 + rng.below(40), 1 + rng.below(30));
        let palette = |rng: &mut Rng| {
            (0..3 * (1 + rng.below(16)))
                .map(|_| rng.below(256) as u8)
                .collect::<Vec<_>>()
        };
        let mut data = Vec::new();
        let shared = palette(rng);
        let mut encoder = Encoder::new(&mut data, across as u16, down as u16, &shared).unwrap();
        for _ in 0..1 + rng.below(6) {
            let whole = rng.below(3) == 0;
            let (width, height) = if whole {
                (across, down)
            } else {
                (1 + rng.below(across + 4), 1 + rng.below(down + 4))
            };
            let own = (rng.below(2) == 0).then(|| palette(rng));
            let colors = own.as_ref().unwrap_or(&shared).len() / 3;
            let frame = Frame {
                delay: rng.below(9) as u16,
                dispose: [
                    DisposalMethod::Any,
                    DisposalMethod::Keep,
                    DisposalMethod::Background,
                    DisposalMethod::Previous,
                ][rng.below(4)],
                transparent: (rng.below(2) == 0).then(|| rng.below(colors) as u8),
                left: if whole {
                    0
                } else {
                    rng.below(across + 2) as u16
                },
                top: if whole { 0 } else { rng.below(down + 2) as u16 },
                width: width as u16,
                height: height as u16,
                interlaced: rng.below(3) == 0,
                palette: own,
                buffer: (0..width * height)
                    .map(|_| rng.below(colors) as u8)
                    .collect(),
                ..Frame::default()
            };
            encoder.write_frame(&frame).unwrap();
        }
        drop(encoder);
        data
    }

    fn reference(data: &[u8]) -> Option<Vec<(u64, Vec<u8>)>> {
        let mut shown = Vec::new();
        for frame in GifDecoder::new(Cursor::new(data)).ok()?.into_frames() {
            match frame {
                Ok(frame) => {
                    let delay = shown_for(u64::from(frame.delay().numer_denom_ms().0 * 1000));
                    shown.push((delay, frame.into_buffer().into_raw()));
                }
                Err(error) if format!("{error:?}").contains("UnexpectedEof") => break,
                Err(_) => return None,
            }
        }
        let duration = shown.iter().map(|(delay, _)| delay).sum::<u64>();
        (!shown.is_empty() && duration <= MAX_DURATION).then_some(shown)
    }

    fn check(data: &[u8]) -> bool {
        let (media, expected) = (decode(data), reference(data));
        assert!(media.is_some() || expected.is_none());
        let Some((media, expected)) = media.zip(expected) else {
            return false;
        };
        assert_eq!(media.starts.len(), expected.len());
        let mut start = 0;
        for (&at, (delay, pixels)) in media.starts.iter().zip(&expected) {
            assert_eq!(at, start);
            assert!(media.take(at as f64 / 1e6, u32::MAX).is_some_and(|(_, _, taken)| taken == *pixels));
            start += delay;
        }
        assert_eq!(media.duration, start);
        true
    }

    #[test]
    fn frames_equal_the_reference_composer() {
        let mut rng = Rng(7);
        let shown = (0..600).filter(|_| check(&sample(&mut rng))).count();
        assert!(shown > 500, "{shown}");
    }

    #[test]
    fn damaged_files_end_where_the_reference_ends() {
        let (mut rng, mut shown) = (Rng(11), 0);
        for _ in 0..600 {
            let mut data = sample(&mut rng);
            let at = 13 + rng.below(data.len() - 13);
            if rng.below(2) == 0 {
                data.truncate(at);
            } else {
                data[at] ^= 1 << rng.below(8);
            }
            shown += usize::from(check(&data));
        }
        assert!((100..600).contains(&shown), "{shown}");
    }

    #[test]
    fn a_frame_far_larger_than_the_picture_is_refused() {
        let mut data = include_bytes!("../fixtures/sample.gif").to_vec();
        assert!(decode(&data).is_some());
        let at = data.windows(2).position(|pair| pair == [0, 0x2c]).unwrap() + 2;
        data[at + 4..at + 8].fill(255);
        assert!(decode(&data).is_none());
    }
}
