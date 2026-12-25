use image::{
    ColorType, ImageDecoder, ImageError, ImageResult, Limits, codecs::webp::WebPDecoder,
    metadata::Orientation,
};
use std::io::Cursor;

mod bits;
mod blocks;
mod colors;
mod edges;
mod frame;
mod tables;

pub(super) struct Webp<'a> {
    decoder: WebPDecoder<Cursor<&'a [u8]>>,
    data: &'a [u8],
}

impl<'a> Webp<'a> {
    pub(super) fn new(data: &'a [u8]) -> ImageResult<Self> {
        let decoder = WebPDecoder::new(Cursor::new(data))?;
        Ok(Self { decoder, data })
    }

    pub(super) fn read(&self, out: &mut [u8]) -> Option<()> {
        if self.decoder.has_animation() {
            return None;
        }
        let (width, height) = self.decoder.dimensions();
        let size = [width as usize, height as usize];
        let mut chunks = chunks(self.data)?;
        let alpha = if self.decoder.color_type() == ColorType::Rgba8 {
            alpha(chunks.clone().find(|(name, _)| *name == b"ALPH")?.1, size)?
        } else {
            Vec::new()
        };
        frame::decode(
            chunks.find(|(name, _)| *name == b"VP8 ")?.1,
            size,
            &alpha,
            out,
        )
    }
}

impl ImageDecoder for Webp<'_> {
    fn dimensions(&self) -> (u32, u32) {
        self.decoder.dimensions()
    }

    fn color_type(&self) -> ColorType {
        self.decoder.color_type()
    }

    fn icc_profile(&mut self) -> ImageResult<Option<Vec<u8>>> {
        self.decoder.icc_profile()
    }

    fn orientation(&mut self) -> ImageResult<Orientation> {
        self.decoder.orientation()
    }

    fn set_limits(&mut self, limits: Limits) -> Result<(), ImageError> {
        self.decoder.set_limits(limits)
    }

    fn read_image(self, out: &mut [u8]) -> ImageResult<()> {
        match self.read(out) {
            Some(()) => Ok(()),
            None => self.decoder.read_image(out),
        }
    }

    fn read_image_boxed(self: Box<Self>, out: &mut [u8]) -> ImageResult<()> {
        (*self).read_image(out)
    }
}

type Chunk<'a> = (&'a [u8; 4], &'a [u8]);

pub(super) fn chunks(data: &[u8]) -> Option<impl Iterator<Item = Chunk<'_>> + Clone> {
    let (head, _) = data.split_first_chunk::<12>()?;
    let size = u32::from_le_bytes(*head[4..].first_chunk()?) as usize;
    let mut rest = data.get(12..size.checked_add(8)?)?;
    Some(std::iter::from_fn(move || {
        let (name, after) = rest.split_first_chunk()?;
        let (size, after) = after.split_first_chunk()?;
        let size = u32::from_le_bytes(*size) as usize;
        let chunk = after.get(..size)?;
        rest = after.get(size.next_multiple_of(2)..).unwrap_or_default();
        Some((name, chunk))
    }))
}

fn alpha(chunk: &[u8], [width, height]: [usize; 2]) -> Option<Vec<u8>> {
    let (head, body) = chunk.split_first()?;
    let mut alpha = match head & 0b10_0011 {
        0 => body.get(..width * height)?.to_vec(),
        1 => lossless(body, [width, height])?,
        _ => return None,
    };
    let filter = (head >> 2) & 3;
    if filter == 0 {
        return Some(alpha);
    }
    let (first, rest) = alpha.split_at_mut(width);
    add_left(first, 0);
    let mut above = &*first;
    for row in rest.chunks_exact_mut(width) {
        match filter {
            1 => add_left(row, above[0]),
            2 => {
                for (alpha, above) in row.iter_mut().zip(above) {
                    *alpha = alpha.wrapping_add(*above);
                }
            }
            _ => {
                let (mut left, mut corner) = (above[0], above[0]);
                for (alpha, above) in row.iter_mut().zip(above) {
                    let guess = i16::from(left) + i16::from(*above) - i16::from(corner);
                    *alpha = alpha.wrapping_add(guess.clamp(0, 255) as u8);
                    (left, corner) = (*alpha, *above);
                }
            }
        }
        above = row;
    }
    Some(alpha)
}

fn add_left(row: &mut [u8], mut left: u8) {
    for alpha in row {
        *alpha = alpha.wrapping_add(left);
        left = *alpha;
    }
}

fn lossless(body: &[u8], [width, height]: [usize; 2]) -> Option<Vec<u8>> {
    if width.max(height) > 1 << 14 {
        return None;
    }
    let size = (width - 1) | (height - 1) << 14 | 1 << 28;
    let chunk = u32::try_from(body.len() + 5).ok()?;
    let mut file = Vec::with_capacity(body.len() + 25);
    file.extend(b"RIFF");
    file.extend(chunk.checked_add(12)?.to_le_bytes());
    file.extend(b"WEBPVP8L");
    file.extend(chunk.to_le_bytes());
    file.push(0x2f);
    file.extend(u32::try_from(size).ok()?.to_le_bytes());
    file.extend(body);
    let mut pixels = vec![[0; 4]; width * height];
    let decoder = WebPDecoder::new(Cursor::new(&file)).ok()?;
    decoder.read_image(pixels.as_flattened_mut()).ok()?;
    Some(pixels.iter().map(|[_, green, ..]| *green).collect())
}

#[cfg(test)]
mod tests {
    use super::*;

    const FILES: [&str; 3] = ["lossy", "lossy-alpha", "lossy-parts"];

    fn file(name: &str) -> Vec<u8> {
        std::fs::read(format!("fixtures/{name}.webp")).unwrap()
    }

    fn expected(data: &[u8]) -> Option<Vec<u8>> {
        let decoder = WebPDecoder::new(Cursor::new(data)).ok()?;
        let mut pixels = vec![0; usize::try_from(decoder.total_bytes()).ok()?];
        decoder.read_image(&mut pixels).ok()?;
        Some(pixels)
    }

    fn decoded(data: &[u8]) -> Option<Vec<u8>> {
        let picture = Webp::new(data).ok()?;
        let mut pixels = vec![0; usize::try_from(picture.total_bytes()).ok()?];
        picture.read(&mut pixels)?;
        Some(pixels)
    }

    #[test]
    fn lossy_pictures_have_the_pixels_of_the_image_crate() {
        for name in FILES {
            let data = file(name);
            assert!(decoded(&data).is_some(), "{name}");
            assert_eq!(decoded(&data), expected(&data), "{name}");
        }
    }

    #[test]
    fn a_changed_picture_is_the_same_or_left_to_the_image_crate() {
        for (name, least) in FILES.into_iter().zip([400, 300, 500]) {
            let mut data = file(name);
            let mut count = 0;
            for turn in 0..700 {
                let at = if turn % 2 == 0 {
                    20 + turn / 2
                } else {
                    turn * data.len() / 700
                };
                data[at] ^= 1 << (turn % 8);
                if let Some(pixels) = decoded(&data) {
                    assert!(Some(pixels) == expected(&data), "{name} {turn}");
                    count += 1;
                }
                data[at] ^= 1 << (turn % 8);
            }
            assert!(count > least, "{name} {count}");
        }
    }
}
