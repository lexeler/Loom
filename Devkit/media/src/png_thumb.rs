use super::{MAX_INPUT, Size, premultiply, still};
use png::{BitDepth, ColorType, Decoder, Limits, Transformations};
use std::io::Cursor;

pub(super) fn take(data: &[u8], expected: Option<(u32, u32)>, side: u32) -> Option<(u32, u32, Vec<u8>)> {
    if data.is_empty() || data.len() > MAX_INPUT { return None; }
    let mut decoder = Decoder::new_with_limits(Cursor::new(data), Limits { bytes: 8 << 20 });
    decoder.set_ignore_text_chunk(true);
    decoder.set_transformations(Transformations::normalize_to_color8());
    let header = decoder.read_header_info().ok()?;
    let (width, height) = (header.width, header.height);
    if expected.is_some_and(|size| size != (width, height)) { return None; }
    let size = Size::new(width, height)?;
    let step = still::step((width, height), side);
    if header.interlaced || step < 2 || size.bytes < 4 << 20 { return None; }
    if header.bit_depth != BitDepth::Eight && header.color_type != ColorType::Indexed { return None; }
    let mut reader = decoder.read_info().ok()?;
    let info = reader.info();
    if info.animation_control.is_some() || info.frame_control.is_some() || info.icc_profile.is_some() || info.exif_metadata.is_some() { return None; }
    let (color, depth) = reader.output_color_type();
    if depth != BitDepth::Eight || (info.trns.is_some() && color != ColorType::Rgba) { return None; }
    let (w,h) = (width.div_ceil(step), height.div_ceil(step));
    let pixels = match color {
        ColorType::Grayscale => stripes::<1>(&mut reader, width, height, step, false)?,
        ColorType::Rgb => stripes::<3>(&mut reader, width, height, step, false)?,
        ColorType::Rgba => stripes::<4>(&mut reader, width, height, step, true)?,
        _ => return None,
    };
    reader.finish().ok()?;
    if pixels.len() != w as usize * h as usize * 4 { return None; }
    Some((w,h,pixels))
}

fn stripes<const N: usize>(reader: &mut png::Reader<Cursor<&[u8]>>, width: u32, height: u32, step: u32, alpha: bool) -> Option<Vec<u8>> {
    let stride = width as usize * N;
    let step = step as usize;
    let rows = ((1 << 20) / stride / step).max(1) * step;
    let mut stripe = vec![0; rows.min(height as usize) * stride];
    let mut pixels = Vec::with_capacity(width.div_ceil(step as u32) as usize * height.div_ceil(step as u32) as usize * 4);
    for top in (0..height as usize).step_by(rows) {
        let block = &mut stripe[..rows.min(height as usize - top) * stride];
        for line in block.chunks_exact_mut(stride) {
            reader.read_row(line).ok()??;
        }
        if alpha { premultiply(block); }
        pixels.extend(still::shrunk::<N>(block, width, step as u32));
    }
    Some(pixels)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{loom_media_open_bytes, loom_media_take_still};

    fn encoded(width: u32, height: u32, color: ColorType) -> Vec<u8> {
        let count = color.samples();
        let pixels: Vec<_> = (0..width as usize * height as usize * count)
            .map(|at| (at.wrapping_mul(2_654_435_761) >> 17) as u8)
            .collect();
        let mut data = Vec::new();
        let mut encoder = png::Encoder::new(&mut data, width, height);
        encoder.set_color(color);
        encoder.set_depth(BitDepth::Eight);
        encoder.write_header().unwrap().write_image_data(&pixels).unwrap();
        data
    }

    #[test]
    fn strips_match_the_existing_decoder_and_every_edge_cell() {
        for (width, height) in [(1025, 1031), (1600, 900)] {
            for color in [ColorType::Grayscale, ColorType::Rgb, ColorType::Rgba] {
                let data = encoded(width, height, color);
                for side in [width.max(height).div_ceil(2), width.max(height).div_ceil(3), 334, 13, 1] {
                    let old = loom_media_take_still(loom_media_open_bytes(data.as_slice().into()), side).unwrap();
                    let new = take(&data, Some((width, height)), side).unwrap();
                    assert_eq!((new.0, new.1), (old.0, old.1));
                    assert_eq!(new.2, old.2, "{width}x{height} {color:?} {side}");
                }
            }
        }
    }

    #[test]
    fn packed_palettes_and_color_keys_match_the_full_decode() {
        let (width, height) = (1025_u32, 1031);
        for depth in [BitDepth::One, BitDepth::Two, BitDepth::Four, BitDepth::Eight] {
            for transparent in [false, true] {
                let mut data = Vec::new();
                let mut encoder = png::Encoder::new(&mut data, width, height);
                encoder.set_color(ColorType::Indexed);
                encoder.set_depth(depth);
                let colors = 1 << depth as usize;
                encoder.set_palette((0..colors * 3).map(|i| (i * 73) as u8).collect::<Vec<_>>());
                if transparent { encoder.set_trns(vec![0, 117]); }
                let stride = (width as usize * depth as usize).div_ceil(8);
                let pixels: Vec<_> = (0..stride * height as usize).map(|i| (i * 37) as u8).collect();
                encoder.write_header().unwrap().write_image_data(&pixels).unwrap();
                check_thumbnail(&data);
            }
        }
        let mut data = Vec::new();
        let mut encoder = png::Encoder::new(&mut data, width, height);
        encoder.set_color(ColorType::Rgb);
        encoder.set_trns(vec![0, 19, 0, 23, 0, 29]);
        let mut pixels = vec![177; width as usize * height as usize * 3];
        for pixel in pixels.chunks_exact_mut(3).step_by(3) {
            pixel.copy_from_slice(&[19, 23, 29]);
        }
        encoder.write_header().unwrap().write_image_data(&pixels).unwrap();
        check_thumbnail(&data);
    }

    fn check_thumbnail(data: &[u8]) {
        for side in [513, 334, 13] {
            let full = loom_media_take_still(loom_media_open_bytes(data.into()), side).unwrap();
            assert_eq!(take(data, None, side).unwrap(), full);
        }
        assert!(take(&data[..data.len() / 2], None, 334).is_none());
        assert!(take(&data[..data.len() - 12], None, 334).is_none());
    }

    #[test]
    fn unsupported_and_incomplete_pictures_keep_the_old_path() {
        let data = encoded(1031, 1025, ColorType::Rgba);
        assert!(take(&data, Some((1031, 1024)), 334).is_none());
        assert!(take(&data, None, u32::MAX).is_none());
        for end in [0, 8, 33, data.len() / 2, data.len() - 13] {
            assert!(take(&data[..end], None, 334).is_none());
        }
        assert!(take(&encoded(20, 20, ColorType::Rgb), None, 10).is_none());
        assert!(take(&encoded(1031, 1025, ColorType::GrayscaleAlpha), None, 334).is_none());
    }
}
