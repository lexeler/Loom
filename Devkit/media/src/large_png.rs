use super::{Colors, MAX_EDGE, Media, Size, large::fits_file, premultiply, still};
use image::{DynamicImage, RgbaImage, metadata::Orientation};
use png::{BitDepth, ColorType, Decoder, Limits, Transformations};
use std::io::Cursor;

pub(super) fn decode(data: &[u8]) -> Option<Media> {
    let mut decoder = Decoder::new_with_limits(Cursor::new(data), Limits { bytes: 8 << 20 });
    decoder.set_ignore_text_chunk(true);
    decoder.set_transformations(Transformations::normalize_to_color8() | Transformations::ALPHA);
    let header = decoder.read_header_info().ok()?;
    let (width, height) = (header.width, header.height);
    if header.interlaced
        || Size::new(width, height).is_some()
        || width.max(height) > 4 * MAX_EDGE
        || !fits_file(width as usize * height as usize, data.len())
    {
        return None;
    }
    let step = width.max(height).div_ceil(MAX_EDGE).max(2);
    let size = Size::new(width.div_ceil(step), height.div_ceil(step))?;
    let mut reader = decoder.read_info().ok()?;
    let info = reader.info();
    if info.animation_control.is_some() || info.frame_control.is_some() {
        return None;
    }
    let gray = match reader.output_color_type() {
        (ColorType::Rgba, BitDepth::Eight) => false,
        (ColorType::GrayscaleAlpha, BitDepth::Eight) => true,
        _ => return None,
    };
    let colors = info
        .icc_profile
        .as_deref()
        .and_then(|profile| Colors::profile::<4>(profile, gray));
    let orientation = info
        .exif_metadata
        .as_deref()
        .and_then(Orientation::from_exif_chunk);
    let stride = width as usize * 4;
    let rows = (1 << 20) / stride / step as usize * step as usize;
    let mut stripe = vec![0; rows.min(height as usize) * stride];
    let mut pixels = Vec::with_capacity(size.bytes);
    for top in (0..height as usize).step_by(rows) {
        let block = &mut stripe[..rows.min(height as usize - top) * stride];
        for line in block.chunks_exact_mut(stride) {
            let row = reader.next_row().ok()??;
            if gray {
                for (to, &[l, a]) in line
                    .as_chunks_mut::<4>()
                    .0
                    .iter_mut()
                    .zip(row.data().as_chunks::<2>().0)
                {
                    *to = [l, l, l, a];
                }
            } else {
                line.copy_from_slice(row.data());
            }
        }
        if let Some(colors) = &colors {
            colors.apply::<4>(block);
        }
        premultiply(block);
        pixels.extend(still::shrunk::<4>(block, width, step));
    }
    reader.finish().ok()?;
    if let Some(orientation) = orientation {
        let mut image =
            DynamicImage::ImageRgba8(RgbaImage::from_raw(size.width, size.height, pixels)?);
        image.apply_orientation(orientation);
        return Media::still(
            Size::new(image.width(), image.height())?,
            image.into_rgba8().into_raw(),
        );
    }
    Media::still(size, pixels)
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::{
        GrayImage, ImageEncoder, Luma, Rgb, RgbImage, Rgba,
        codecs::png::{CompressionType, FilterType, PngEncoder},
    };
    use moxcms::ColorProfile;

    fn shown(data: &[u8], expected: (u32, u32)) -> Vec<u8> {
        let media = Media::open(data).unwrap();
        assert_eq!((media.size.width, media.size.height), expected);
        let mut pixels = vec![0; media.size.bytes];
        media.render(0., &mut pixels).unwrap();
        pixels
    }

    #[test]
    fn long_screenshots_average_premultiplied_pixels_including_partial_edges() {
        for (width, height, step) in [(8193, 65, 2), (77, 16401, 3), (32768, 9, 4)] {
            let mut image = RgbaImage::from_fn(width, height, |x, y| {
                Rgba([x as u8, (x + y) as u8, y as u8, (x ^ y) as u8])
            });
            let mut data = Vec::new();
            image
                .write_with_encoder(PngEncoder::new(&mut data))
                .unwrap();
            let pixels = shown(&data, (width.div_ceil(step), height.div_ceil(step)));
            premultiply(image.as_mut());
            assert_eq!(pixels, still::shrunk::<4>(image.as_raw(), width, step));
        }
    }

    #[test]
    fn a_large_gray_picture_fits_the_canvas_even_when_both_sides_fit_already() {
        let image = GrayImage::from_pixel(4097, 4096, Luma([170]));
        let mut data = Vec::new();
        let encoder = PngEncoder::new_with_quality(
            &mut data,
            CompressionType::Uncompressed,
            FilterType::NoFilter,
        );
        image.write_with_encoder(encoder).unwrap();
        let pixels = shown(&data, (2049, 2048));
        assert!(
            pixels
                .as_chunks::<4>()
                .0
                .iter()
                .all(|&pixel| pixel == [170, 170, 170, 255])
        );
    }

    #[test]
    fn a_turned_screenshot_uses_the_same_color_profile_as_a_small_picture() {
        let mut data = Vec::new();
        let mut encoder = PngEncoder::new(&mut data);
        encoder
            .set_icc_profile(ColorProfile::new_display_p3().encode().unwrap())
            .unwrap();
        encoder
            .set_exif_metadata(vec![
                b'I', b'I', 42, 0, 8, 0, 0, 0, 1, 0, 0x12, 1, 3, 0, 1, 0, 0, 0, 6, 0, 0, 0, 0, 0,
                0, 0,
            ])
            .unwrap();
        let color = [192, 90, 40];
        RgbImage::from_fn(8194, 2, |x, _| Rgb(if x < 2 { color } else { [0; 3] }))
            .write_with_encoder(encoder)
            .unwrap();
        let pixels = shown(&data, (1, 4097));
        let mut small = Vec::new();
        let mut encoder = PngEncoder::new(&mut small);
        encoder
            .set_icc_profile(ColorProfile::new_display_p3().encode().unwrap())
            .unwrap();
        RgbImage::from_pixel(1, 1, Rgb(color))
            .write_with_encoder(encoder)
            .unwrap();
        let reference = shown(&small, (1, 1));
        assert_ne!(&reference[..3], &color);
        assert_eq!(&pixels[..4], reference);
        assert_eq!(&pixels[4..8], [0, 0, 0, 255]);
    }

    #[test]
    fn normal_pictures_stay_on_the_existing_path_and_large_animations_are_refused() {
        let png = |width, animated| {
            let mut data = Vec::new();
            let mut encoder = png::Encoder::new(&mut data, width, 2);
            if animated {
                encoder.set_animated(1, 0).unwrap();
            }
            encoder
                .write_header()
                .unwrap()
                .write_image_data(&vec![11; width as usize * 2])
                .unwrap();
            data
        };
        let normal = png(8192, false);
        assert!(decode(&normal).is_none());
        assert!(Media::open(&normal).is_some());
        assert!(Media::open(&png(8193, true)).is_none());
        assert!(Media::open(&png(32769, false)).is_none());
        let mut tiny = Vec::new();
        let encoder =
            PngEncoder::new_with_quality(&mut tiny, CompressionType::Best, FilterType::NoFilter);
        GrayImage::new(128, 8193)
            .write_with_encoder(encoder)
            .unwrap();
        assert!(tiny.len() < 128 * 8193 / 256);
        assert!(Media::open(&tiny).is_none());
        let picture = png(8193, false);
        for end in [33, picture.len() / 2, picture.len() - 12] {
            assert!(Media::open(&picture[..end]).is_none());
        }
    }
}
