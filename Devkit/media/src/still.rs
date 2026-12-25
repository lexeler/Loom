use super::{Size, Source, colors::Colors};
use image::{ImageDecoder, metadata::Orientation};
use std::{
    array::from_fn,
    sync::{PoisonError, RwLock},
};

type Word = [u8; 4];

const SIDE: usize = 16;
const OPAQUE: u32 = u32::from_ne_bytes([0, 0, 0, 255]);
const MOST_ROWS: u32 = 256;
const SHARE_BITS: u32 = 40;

#[derive(Clone, Copy)]
struct Transform {
    across: usize,
    turned: bool,
    flips: [bool; 2],
}

pub(super) struct Packed {
    is_gray: bool,
    pixels: Pixels,
}

enum Pixels {
    Upright(Vec<Word>),
    Oriented(RwLock<Photo>),
}

enum Photo {
    Samples(Vec<u8>, Transform),
    Rgba(Vec<u8>),
}

impl Transform {
    fn write<const N: usize>(self, bytes: &[u8], out: &mut [Word]) {
        let samples = bytes.as_chunks::<N>().0;
        if self.turned {
            transpose(samples, self.across, self.flips, out);
        } else {
            mirror(samples, self.across, self.flips, out);
        }
    }

    fn apply(self, bytes: &[u8], is_gray: bool, out: &mut [u8]) {
        let out = out.as_chunks_mut().0;
        if is_gray {
            self.write::<1>(bytes, out);
        } else {
            self.write::<3>(bytes, out);
        }
    }
}

impl Packed {
    pub(super) fn widened(self) -> Vec<u8> {
        match self.pixels {
            Pixels::Upright(mut pixels) => {
                if self.is_gray {
                    widen_in_place::<1>(&mut pixels);
                } else {
                    widen_in_place::<3>(&mut pixels);
                }
                pixels.into_flattened()
            }
            Pixels::Oriented(photo) => {
                match photo.into_inner().unwrap_or_else(PoisonError::into_inner) {
                    Photo::Rgba(pixels) => pixels,
                    Photo::Samples(bytes, transform) => {
                        let count = bytes.len() / if self.is_gray { 1 } else { 3 };
                        let mut out = vec![0; count * 4];
                        transform.apply(&bytes, self.is_gray, &mut out);
                        out
                    }
                }
            }
        }
    }

    pub(super) fn copy_to(&self, out: &mut [u8]) {
        match &self.pixels {
            Pixels::Upright(pixels) => {
                let count = pixels.len();
                let bytes = pixels.as_flattened();
                let dst = out.as_chunks_mut::<4>().0;
                if self.is_gray {
                    widen_row::<1>(bytes[..count].as_chunks::<1>().0, dst);
                } else {
                    widen_row::<3>(bytes[..count * 3].as_chunks::<3>().0, dst);
                }
            }
            Pixels::Oriented(photo) => {
                if let Photo::Rgba(bytes) = &*photo.read().unwrap_or_else(PoisonError::into_inner) {
                    return out.copy_from_slice(bytes);
                }
                let mut photo = photo.write().unwrap_or_else(PoisonError::into_inner);
                match &mut *photo {
                    Photo::Rgba(bytes) => out.copy_from_slice(bytes),
                    Photo::Samples(bytes, transform) => {
                        transform.apply(bytes, self.is_gray, out);
                        drop(std::mem::take(bytes));
                        *photo = Photo::Rgba(out.to_vec());
                    }
                }
            }
        }
    }

    pub(super) fn shrunk(&self, width: u32, step: u32) -> Vec<u8> {
        match &self.pixels {
            Pixels::Upright(pixels) => {
                let (count, bytes) = (pixels.len(), pixels.as_flattened());
                if self.is_gray {
                    shrunk::<1>(&bytes[..count], width, step)
                } else {
                    shrunk::<3>(&bytes[..count * 3], width, step)
                }
            }
            Pixels::Oriented(photo) => {
                let photo = photo.read().unwrap_or_else(PoisonError::into_inner);
                match &*photo {
                    Photo::Rgba(bytes) => shrunk::<4>(bytes, width, step),
                    Photo::Samples(bytes, transform) if self.is_gray => {
                        reduce::<1>(bytes, *transform, step as usize)
                    }
                    Photo::Samples(bytes, transform) => {
                        reduce::<3>(bytes, *transform, step as usize)
                    }
                }
            }
        }
    }
}

pub(super) fn step((width, height): (u32, u32), side: u32) -> u32 {
    width.max(height).div_ceil(side.max(1)).min(MOST_ROWS)
}

pub(super) fn shrunk<const N: usize>(bytes: &[u8], width: u32, step: u32) -> Vec<u8> {
    let (across, step) = (width as usize * N, step as usize);
    let mut sums = vec![0_u16; across];
    let mut means = if (2..=4).contains(&step) {
        vec![0_u8; across]
    } else {
        Vec::new()
    };
    let out_width = (width as usize).div_ceil(step);
    let out_height = bytes.len().div_ceil(across * step);
    let mut pixels = Vec::with_capacity(out_width * out_height);
    for rows in bytes.chunks(across * step) {
        add_rows(rows, across, &mut sums);
        let down = rows.len() / across;
        append_row::<N>(&sums, &mut means, step, down, &mut pixels);
    }
    pixels.into_flattened()
}

fn append_row<const N: usize>(
    sums: &[u16],
    means: &mut [u8],
    step: usize,
    down: usize,
    pixels: &mut Vec<Word>,
) {
    let is_averaged = down == step && (2..=4).contains(&step);
    if is_averaged {
        match step {
            2 => average_all::<N, 2>(sums, means),
            3 => average_all::<N, 3>(sums, means),
            4 => average_all::<N, 4>(sums, means),
            _ => {}
        }
        let whole = sums.len() / (step * N);
        pixels.extend(means.chunks_exact(step * N).take(whole).map(
            |mean| match mean.first_chunk() {
                Some(next) if N == 3 => (u32::from_ne_bytes(*next) | OPAQUE).to_ne_bytes(),
                _ => word(mean.as_chunks::<N>().0.first().unwrap_or(&[0; N])),
            },
        ));
        pixels.extend(
            sums[whole * step * N..]
                .chunks(step * N)
                .map(|column| average::<N>(column, down)),
        );
    } else {
        let full_count = (step * down) as u32;
        let share = share_of(full_count);
        let mut columns = sums.chunks_exact(step * N);
        for column in columns.by_ref() {
            pixels.push(average_full::<N>(column, full_count, share));
        }
        let tail = columns.remainder();
        if !tail.is_empty() {
            pixels.push(average::<N>(tail, down));
        }
    }
}

fn reduce<const N: usize>(bytes: &[u8], transform: Transform, step: usize) -> Vec<u8> {
    let Transform {
        across: width,
        turned,
        mut flips,
    } = transform;
    if turned {
        flips.swap(0, 1);
    }
    let across = width * N;
    let height = bytes.len() / across;
    let columns = width.div_ceil(step);
    let rows = height.div_ceil(step);
    let mut sums = vec![0_u16; across];
    let mut means = if (2..=4).contains(&step) {
        vec![0_u8; across]
    } else {
        Vec::new()
    };
    let mut output = Vec::with_capacity(columns * rows);
    let mut column = Vec::new();
    if turned {
        output.resize(columns * rows, [0; 4]);
        column.reserve(columns);
    }
    let leading = if flips[0] { width % step * N } else { 0 };
    for top in (0..height).step_by(step) {
        let down = step.min(height - top);
        let first = if flips[1] { height - top - down } else { top };
        let band = &bytes[first * across..][..down * across];
        add_rows(band, across, &mut sums);
        let pixels = if turned { &mut column } else { &mut output };
        let row_start = pixels.len();
        if leading != 0 {
            pixels.push(average::<N>(&sums[..leading], down));
        }
        append_row::<N>(&sums[leading..], &mut means, step, down, pixels);
        if flips[0] {
            pixels[row_start..].reverse();
        }
        if turned {
            for (row, pixel) in output.chunks_exact_mut(rows).zip(column.drain(..)) {
                row[top / step] = pixel;
            }
        }
    }
    output.into_flattened()
}

fn add_rows(rows: &[u8], across: usize, sums: &mut [u16]) {
    for (index, pair) in rows.chunks(across * 2).enumerate() {
        let (first, second) = pair.split_at(across);
        match (index, second.is_empty()) {
            (0, true) => {
                for (sum, value) in sums.iter_mut().zip(first) {
                    *sum = u16::from(*value);
                }
            }
            (_, true) => {
                for (sum, value) in sums.iter_mut().zip(first) {
                    *sum += u16::from(*value);
                }
            }
            (0, false) => {
                for ((sum, one), other) in sums.iter_mut().zip(first).zip(second) {
                    *sum = u16::from(*one) + u16::from(*other);
                }
            }
            (_, false) => {
                for ((sum, one), other) in sums.iter_mut().zip(first).zip(second) {
                    *sum += u16::from(*one) + u16::from(*other);
                }
            }
        }
    }
}

fn average_all<const N: usize, const STEP: usize>(sums: &[u16], means: &mut [u8]) {
    let Some(last) = (sums.len() + N).checked_sub(STEP * N) else {
        return;
    };
    let parts: [&[u16]; STEP] = from_fn(|part| &sums[part * N..][..last]);
    let count = (STEP * STEP) as u16;
    let share = u32::from(u16::MAX / count + 1);
    for (at, mean) in means[..last].iter_mut().enumerate() {
        let total = parts.iter().fold(count / 2, |total, part| total + part[at]);
        *mean = ((u32::from(total) * share) >> 16) as u8;
    }
}

fn average_full<const N: usize>(column: &[u16], count: u32, share: u64) -> Word {
    let mut total = [count / 2; N];
    for pixel in column.as_chunks::<N>().0 {
        for (total, sum) in total.iter_mut().zip(pixel) {
            *total += u32::from(*sum);
        }
    }
    word(&total.map(|total| part_of(total, share)))
}

fn share_of(count: u32) -> u64 {
    (1_u64 << SHARE_BITS).div_ceil(u64::from(count))
}

fn part_of(total: u32, share: u64) -> u8 {
    ((u64::from(total) * share) >> SHARE_BITS) as u8
}

fn average<const N: usize>(column: &[u16], down: usize) -> Word {
    let pixels = column.as_chunks::<N>().0;
    let count = (pixels.len() * down) as u32;
    let mut total = [count / 2; N];
    for pixel in pixels {
        for (total, sum) in total.iter_mut().zip(pixel) {
            *total += u32::from(*sum);
        }
    }
    word(&total.map(|total| (total / count) as u8))
}

fn word<const N: usize>(packed: &[u8; N]) -> Word {
    match packed[..] {
        [red, green, blue, alpha] => [red, green, blue, alpha],
        _ => [packed[0], packed[N / 2], packed[N - 1], 255],
    }
}

fn widen<const N: usize>(packed: &[[u8; N]; SIDE], wide: &mut [Word; SIDE]) {
    for (index, wide) in wide.iter_mut().enumerate() {
        *wide = match packed.as_flattened()[index * N..].first_chunk() {
            Some(next) if N == 3 => (u32::from_ne_bytes(*next) | OPAQUE).to_ne_bytes(),
            _ => word(&packed[index]),
        };
    }
}

pub(super) fn widen_in_place<const N: usize>(pixels: &mut [Word]) {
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

fn mirror<const N: usize>(
    packed: &[[u8; N]],
    across: usize,
    flips: [bool; 2],
    pixels: &mut [Word],
) {
    let down = packed.len() / across;
    for (y, row) in pixels.chunks_exact_mut(across).enumerate() {
        let from = if flips[1] { down - 1 - y } else { y };
        widen_row(&packed[from * across..][..across], row);
        if flips[0] {
            row.reverse();
        }
    }
}

fn transpose<const N: usize>(
    packed: &[[u8; N]],
    across: usize,
    flips: [bool; 2],
    pixels: &mut [Word],
) {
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
}

pub(super) fn opaque<const N: usize>(
    mut decoder: impl ImageDecoder,
    size: Size,
    orientation: Orientation,
) -> Option<(Size, Source)> {
    let count = size.bytes / 4;
    let colors = Colors::of::<N>(&mut decoder);
    let (turned, flips) = match orientation {
        Orientation::NoTransforms => {
            let mut pixels = vec![[0; 4]; count];
            let packed = &mut pixels.as_flattened_mut()[..count * N];
            decoder.read_image(packed).ok()?;
            if let Some(colors) = colors {
                colors.apply::<N>(packed);
            }
            return Some((
                size,
                Source::Packed(Packed {
                    pixels: Pixels::Upright(pixels),
                    is_gray: N == 1,
                }),
            ));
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
    if let Some(colors) = colors {
        colors.apply::<N>(packed.as_flattened_mut());
    }
    let across = size.width as usize;
    let size = if turned {
        Size::new(size.height, size.width)?
    } else {
        size
    };

    let transform = Transform {
        across,
        turned,
        flips,
    };
    let photo = Photo::Samples(packed.into_flattened(), transform);
    let packed = Packed {
        is_gray: N == 1,
        pixels: Pixels::Oriented(RwLock::new(photo)),
    };
    Some((size, Source::Packed(packed)))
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

    fn packed(source: Source) -> Packed {
        let Source::Packed(packed) = source else {
            panic!("expanded the whole picture before a size was requested");
        };
        packed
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
            let original = Size::new(width, height).unwrap();
            let (size, source) = opaque::<N>(raw(), original, orientation).unwrap();
            assert_eq!((size.width, size.height), expected.dimensions());
            let picture = packed(source);
            for step in [2, 3, 4, 5, 16, 256] {
                let thumbnail = picture.shrunk(size.width, step);
                assert!(
                    thumbnail == shrunk::<4>(&expected, size.width, step),
                    "{width}x{height} {color:?} {orientation:?} step {step}"
                );
            }
            let mut copy = vec![0; size.bytes];
            picture.copy_to(&mut copy);
            assert!(picture.shrunk(size.width, 3) == shrunk::<4>(&expected, size.width, 3));
            assert!(picture.widened() == copy);
            let (_, source) = opaque::<N>(raw(), original, orientation).unwrap();
            let pixels = packed(source).widened();
            assert!(copy == pixels);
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
        check::<3>(257, 258, ColorType::Rgb8);
        check::<1>(258, 257, ColorType::L8);
        check::<3>(8192, 1, ColorType::Rgb8);
        check::<1>(1, 8192, ColorType::L8);
    }

    #[test]
    fn rotated_samples_stay_packed_until_the_first_full_read() {
        let size = Size::new(35, 19).unwrap();
        let data: Vec<_> = (0..35 * 19 * 3).map(|i| (i * 17) as u8).collect();
        let raw = || Raw(35, 19, ColorType::Rgb8, &data);
        let (size, source) = opaque::<3>(raw(), size, Rotate90).unwrap();
        let picture = packed(source);
        let Pixels::Oriented(photo) = &picture.pixels else {
            unreachable!()
        };
        let small = picture.shrunk(size.width, 4);
        assert!(matches!(&*photo.read().unwrap(), Photo::Samples(bytes, _) if *bytes == data));
        let mut expected = DynamicImage::from_decoder(raw()).unwrap();
        expected.apply_orientation(Rotate90);
        let expected = expected.into_rgba8().into_raw();
        std::thread::scope(|scope| {
            for _ in 0..3 {
                scope.spawn(|| {
                    let mut copy = vec![0; size.bytes];
                    picture.copy_to(&mut copy);
                    assert_eq!(copy, expected);
                });
            }
            assert_eq!(picture.shrunk(size.width, 4), small);
        });
        assert!(matches!(&*photo.read().unwrap(), Photo::Rgba(bytes) if *bytes == expected));
        assert_eq!(picture.widened(), expected);
    }

    #[test]
    fn every_gray_level_stays_the_same() {
        let data: Vec<_> = (0..=255).collect();
        let size = Size::new(256, 1).unwrap();
        let (_, source) =
            opaque::<1>(Raw(256, 1, ColorType::L8, &data), size, NoTransforms).unwrap();
        let pixels = packed(source).widened();
        assert!(
            pixels
                .as_chunks()
                .0
                .iter()
                .zip(data)
                .all(|(pixel, gray)| *pixel == [gray, gray, gray, 255])
        );
    }

    #[test]
    fn a_shrunk_picture_is_the_average_of_what_it_covers() {
        fn check<const N: usize>(width: u32, height: u32, step: u32) {
            let bytes: Vec<_> = (0..width * height * N as u32)
                .map(|at| (at.wrapping_mul(2_654_435_761) >> 24) as u8)
                .collect();
            let made = shrunk::<N>(&bytes, width, step);
            let columns = width.div_ceil(step);
            assert_eq!(made.len(), (columns * height.div_ceil(step) * 4) as usize);
            for (index, pixel) in made.as_chunks::<4>().0.iter().enumerate() {
                let (left, top) = (index as u32 % columns * step, index as u32 / columns * step);
                let (right, bottom) = ((left + step).min(width), (top + step).min(height));
                let count = (right - left) * (bottom - top);
                let average = |channel: usize| {
                    let sum: u32 = (top..bottom)
                        .flat_map(|y| (left..right).map(move |x| (y * width + x) as usize))
                        .map(|at| u32::from(bytes[at * N + channel]))
                        .sum();
                    ((sum + count / 2) / count) as u8
                };
                let expected = match N {
                    1 => [average(0), average(0), average(0), 255],
                    3 => [average(0), average(1), average(2), 255],
                    _ => [average(0), average(1), average(2), average(3)],
                };
                assert_eq!(*pixel, expected, "{width}x{height} by {step} at {index}");
            }
        }
        for (width, height) in [
            (1, 1),
            (1, 9),
            (9, 1),
            (7, 5),
            (16, 16),
            (50, 33),
            (131, 40),
        ] {
            for step in [1, 2, 3, 4, 5, 7, 16, 60] {
                check::<1>(width, height, step);
                check::<3>(width, height, step);
                check::<4>(width, height, step);
            }
        }
        for value in [0, 1, 127, 254, 255] {
            for step in [2, 3, 4, 6, 256] {
                let made = shrunk::<3>(&vec![value; 256 * 256 * 3], 256, step);
                assert!(
                    made.as_chunks::<4>()
                        .0
                        .iter()
                        .all(|p| *p == [value, value, value, 255])
                );
            }
        }
    }

    #[test]
    fn every_total_of_a_small_step_is_divided_exactly() {
        fn check<const STEP: usize>() {
            let count = STEP * STEP;
            for total in 0..=255 * count {
                let mut sums = vec![0; STEP];
                (0..total)
                    .step_by(255)
                    .for_each(|at| sums[at / 255 % STEP] += (total - at).min(255) as u16);
                let mut mean = vec![0; STEP];
                average_all::<1, STEP>(&sums, &mut mean);
                assert_eq!(
                    usize::from(mean[0]),
                    (total + count / 2) / count,
                    "{total} of {count}"
                );
            }
        }
        check::<2>();
        check::<3>();
        check::<4>();
    }

    #[test]
    fn a_step_never_makes_a_picture_smaller_than_asked() {
        for longest in 1..700 {
            for step_asked in 1..30 {
                let side = u32::div_ceil(longest, step_asked);
                assert_eq!(longest.div_ceil(step((longest, 1), side)), side);
            }
        }
        assert_eq!(step((800, 600), u32::MAX), 1);
        assert_eq!(step((8192, 1), 0), 256);
    }
    #[test]
    fn a_share_divides_like_a_division_for_every_size_of_a_block() {
        for step in 1..=MOST_ROWS {
            for down in 1..=step {
                let (count, share) = (step * down, share_of(step * down));
                let largest = u32::from(u8::MAX) * count + count / 2;
                for level in 0..=u32::from(u8::MAX) {
                    for total in [level * count, (level * count + count - 1).min(largest)] {
                        assert_eq!(
                            u32::from(part_of(total, share)),
                            total / count,
                            "{total} / {count}"
                        );
                    }
                }
            }
        }
    }

    #[test]
    fn shrunk_reserves_only_the_output_pixels() {
        let input = vec![42u8; 256 * 256 * 3];
        for step in [1, 2, 3, 4, 16, 256] {
            let out = shrunk::<3>(&input, 256, step);
            let expected = 256usize.div_ceil(step as usize).pow(2) * 4;
            assert_eq!(out.len(), expected, "{step}");
            assert_eq!(out.capacity(), expected, "{step}");
        }
    }
}
