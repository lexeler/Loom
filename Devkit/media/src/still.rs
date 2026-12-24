use super::Size;
use image::{ImageDecoder, metadata::Orientation};
use std::array::from_fn;

type Word = [u8; 4];

const SIDE: usize = 16;
const OPAQUE: u32 = u32::from_ne_bytes([0, 0, 0, 255]);

fn word<const N: usize>(packed: &[u8; N]) -> Word {
    [packed[0], packed[N / 2], packed[N - 1], 255]
}

fn widen<const N: usize>(packed: &[[u8; N]; SIDE], wide: &mut [Word; SIDE]) {
    for (index, wide) in wide.iter_mut().enumerate() {
        *wide = match packed.as_flattened()[index * N..].first_chunk() {
            Some(next) if N == 3 => (u32::from_ne_bytes(*next) | OPAQUE).to_ne_bytes(),
            _ => word(&packed[index]),
        };
    }
}

fn widen_in_place<const N: usize>(pixels: &mut [Word]) {
    let whole = pixels.len() / SIDE * SIDE;
    for index in (whole..pixels.len()).rev() {
        pixels[index] = word(&pixels.as_flattened().as_chunks::<N>().0[index]);
    }
    for block in (0..whole / SIDE).rev() {
        let packed = pixels.as_flattened().as_chunks::<N>().0;
        let packed = packed.as_chunks().0[block];
        widen(&packed, &mut pixels.as_chunks_mut().0[block]);
    }
}

fn widen_row<const N: usize>(packed: &[[u8; N]], row: &mut [Word]) {
    let (blocks, rest) = packed.as_chunks::<SIDE>();
    let (wide, tail) = row.as_chunks_mut::<SIDE>();
    for (wide, block) in wide.iter_mut().zip(blocks) {
        widen(block, wide);
    }
    for (wide, packed) in tail.iter_mut().zip(rest) {
        *wide = word(packed);
    }
}

fn mirror<const N: usize>(packed: &[[u8; N]], across: usize, flips: [bool; 2]) -> Vec<Word> {
    let mut pixels = vec![[0; 4]; packed.len()];
    let down = packed.len() / across;
    for (y, row) in pixels.chunks_exact_mut(across).enumerate() {
        let from = if flips[1] { down - 1 - y } else { y };
        widen_row(&packed[from * across..][..across], row);
        if flips[0] {
            row.reverse();
        }
    }
    pixels
}

fn transpose<const N: usize>(packed: &[[u8; N]], across: usize, flips: [bool; 2]) -> Vec<Word> {
    let mut pixels = vec![[0; 4]; packed.len()];
    let down = packed.len() / across;
    for top in (0..down).step_by(SIDE) {
        let rows = SIDE.min(down - top);
        let x = if flips[0] { down - top - rows } else { top };
        for left in (0..across).step_by(SIDE) {
            let columns = SIDE.min(across - left);
            let mut tile = [[[0; 4]; SIDE]; SIDE];
            for (row, wide) in tile[..rows].iter_mut().enumerate() {
                let packed = &packed[(top + row) * across + left..][..columns];
                widen_row(packed, &mut wide[..columns]);
            }
            if flips[0] {
                tile[..rows].reverse();
            }
            let turned: [[Word; SIDE]; SIDE] = from_fn(|column| tile.map(|row| row[column]));
            for (y, line) in (left..).zip(&turned[..columns]) {
                let y = if flips[1] { across - 1 - y } else { y };
                pixels[y * down + x..][..rows].copy_from_slice(&line[..rows]);
            }
        }
    }
    pixels
}

pub(super) fn opaque<const N: usize>(
    decoder: impl ImageDecoder,
    size: Size,
    orientation: Orientation,
) -> Option<(Size, Vec<u8>)> {
    let count = size.bytes / 4;
    let (turned, flips) = match orientation {
        Orientation::NoTransforms => {
            let mut pixels = vec![[0; 4]; count];
            let packed = &mut pixels.as_flattened_mut()[..count * N];
            decoder.read_image(packed).ok()?;
            widen_in_place::<N>(&mut pixels);
            return Some((size, pixels.into_flattened()));
        }
        Orientation::FlipHorizontal => (false, [true, false]),
        Orientation::FlipVertical => (false, [false, true]),
        Orientation::Rotate180 => (false, [true, true]),
        Orientation::Rotate90FlipH => (true, [false, false]),
        Orientation::Rotate90 => (true, [true, false]),
        Orientation::Rotate270 => (true, [false, true]),
        Orientation::Rotate270FlipH => (true, [true, true]),
    };
    let mut packed = vec![[0; N]; count];
    decoder.read_image(packed.as_flattened_mut()).ok()?;
    let across = size.width as usize;
    let (size, pixels) = if turned {
        let size = Size::new(size.height, size.width)?;
        (size, transpose(&packed, across, flips))
    } else {
        (size, mirror(&packed, across, flips))
    };
    Some((size, pixels.into_flattened()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::{
        ColorType, DynamicImage, ImageResult,
        metadata::Orientation::{
            FlipHorizontal, FlipVertical, NoTransforms, Rotate90, Rotate90FlipH, Rotate180,
            Rotate270, Rotate270FlipH,
        },
    };

    struct Raw<'a>(u32, u32, ColorType, &'a [u8]);

    impl ImageDecoder for Raw<'_> {
        fn dimensions(&self) -> (u32, u32) {
            (self.0, self.1)
        }

        fn color_type(&self) -> ColorType {
            self.2
        }

        fn read_image(self, out: &mut [u8]) -> ImageResult<()> {
            out.copy_from_slice(self.3);
            Ok(())
        }

        fn read_image_boxed(self: Box<Self>, out: &mut [u8]) -> ImageResult<()> {
            (*self).read_image(out)
        }
    }

    fn check<const N: usize>(width: u32, height: u32, color: ColorType) {
        let count = width as usize * height as usize * N;
        let data: Vec<_> = (0..count as u32)
            .map(|at| (at.wrapping_mul(2_654_435_761) >> 24) as u8)
            .collect();
        let raw = || Raw(width, height, color, &data);
        for orientation in [
            NoTransforms,
            FlipHorizontal,
            FlipVertical,
            Rotate180,
            Rotate90,
            Rotate270,
            Rotate90FlipH,
            Rotate270FlipH,
        ] {
            let mut expected = DynamicImage::from_decoder(raw()).unwrap();
            expected.apply_orientation(orientation);
            let expected = expected.into_rgba8();
            let size = Size::new(width, height).unwrap();
            let (size, pixels) = opaque::<N>(raw(), size, orientation).unwrap();
            assert_eq!((size.width, size.height), expected.dimensions());
            assert!(
                pixels == expected.into_raw(),
                "{width}x{height} {color:?} {orientation:?}"
            );
        }
    }

    #[test]
    fn every_orientation_equals_the_image_crate() {
        for width in [1, 2, 5, 15, 16, 17, 31, 32, 33, 50] {
            for height in [1, 3, 15, 16, 17, 32, 35] {
                check::<3>(width, height, ColorType::Rgb8);
                check::<1>(width, height, ColorType::L8);
            }
        }
        check::<3>(8192, 1, ColorType::Rgb8);
        check::<1>(1, 8192, ColorType::L8);
    }

    #[test]
    fn every_gray_level_stays_the_same() {
        let data: Vec<_> = (0..=255).collect();
        let size = Size::new(256, 1).unwrap();
        let (_, pixels) =
            opaque::<1>(Raw(256, 1, ColorType::L8, &data), size, NoTransforms).unwrap();
        assert!(
            pixels
                .as_chunks()
                .0
                .iter()
                .zip(data)
                .all(|(pixel, gray)| *pixel == [gray, gray, gray, 255])
        );
    }
}
