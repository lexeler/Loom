use codes::{Bits, Code};
use std::{
    mem::discriminant,
    ops::{BitOr, Range},
};
use transforms::{Tiles, Transform};

mod codes;
mod transforms;

const COLORS: usize = 256 + 24;
const PLACES: usize = 40;
const MOST_GROUPS: usize = 2600;
const NEAR: [u8; 120] = [
    0x18, 0x07, 0x17, 0x19, 0x28, 0x06, 0x27, 0x29, 0x16, 0x1a, 0x26, 0x2a, 0x38, 0x05, 0x37, 0x39,
    0x15, 0x1b, 0x36, 0x3a, 0x25, 0x2b, 0x48, 0x04, 0x47, 0x49, 0x14, 0x1c, 0x35, 0x3b, 0x46, 0x4a,
    0x24, 0x2c, 0x58, 0x45, 0x4b, 0x34, 0x3c, 0x03, 0x57, 0x59, 0x13, 0x1d, 0x56, 0x5a, 0x23, 0x2d,
    0x44, 0x4c, 0x55, 0x5b, 0x33, 0x3d, 0x68, 0x02, 0x67, 0x69, 0x12, 0x1e, 0x66, 0x6a, 0x22, 0x2e,
    0x54, 0x5c, 0x43, 0x4d, 0x65, 0x6b, 0x32, 0x3e, 0x78, 0x01, 0x77, 0x79, 0x53, 0x5d, 0x11, 0x1f,
    0x64, 0x6c, 0x42, 0x4e, 0x76, 0x7a, 0x21, 0x2f, 0x75, 0x7b, 0x31, 0x3f, 0x63, 0x6d, 0x52, 0x5e,
    0x00, 0x74, 0x7c, 0x41, 0x4f, 0x10, 0x20, 0x62, 0x6e, 0x30, 0x73, 0x7d, 0x51, 0x5f, 0x40, 0x72,
    0x7e, 0x61, 0x6f, 0x50, 0x71, 0x7f, 0x60, 0x70,
];

pub(super) trait Pixel: Copy + Default {
    fn new(color: u32) -> Self;
    fn color(self) -> u32;
}

impl Pixel for [u8; 4] {
    fn new(color: u32) -> Self {
        color.to_le_bytes()
    }

    fn color(self) -> u32 {
        u32::from_le_bytes(self)
    }
}

impl Pixel for u8 {
    fn new(color: u32) -> Self {
        (color >> 8) as u8
    }

    fn color(self) -> u32 {
        u32::from(self) << 8
    }
}

struct Group {
    greens: Code,
    others: [Code; 3],
    places: Code,
    rest: Option<u32>,
}

impl Group {
    fn read(bits: &mut Bits, cached: usize) -> Option<Self> {
        let greens = Code::read(bits, COLORS + cached)?;
        let red = Code::read(bits, 256)?;
        let blue = Code::read(bits, 256)?;
        let alpha = Code::read(bits, 256)?;
        let rest = match [red.only(), blue.only(), alpha.only()] {
            [Some(red), Some(blue), Some(alpha)] => Some(red | blue << 16 | alpha << 24),
            _ => None,
        };
        Some(Self {
            greens,
            others: [red, blue, alpha],
            places: Code::read(bits, PLACES)?,
            rest,
        })
    }

    #[inline(always)]
    fn rest(&self, bits: &mut Bits) -> u32 {
        self.rest.unwrap_or_else(|| {
            let red = self.others[0].symbol(bits);
            let blue = self.others[1].symbol(bits);
            bits.fill_below(15);
            red | blue << 16 | self.others[2].symbol(bits) << 24
        })
    }
}

struct Cache {
    colors: Vec<u32>,
    shift: u32,
}

impl Cache {
    #[inline(always)]
    fn put(&mut self, color: u32) {
        let [red, green, blue, alpha] = color.to_le_bytes();
        let mixed = u32::from_le_bytes([blue, green, red, alpha]).wrapping_mul(0x1e35_a7bd);
        self.colors[(mixed >> self.shift) as usize] = color;
    }

    fn put_all<P: Pixel>(&mut self, pixels: &[P], mut last: u32) {
        for run in pixels.chunks(16) {
            let changes = run.iter().map(|pixel| pixel.color() ^ last);
            if changes.fold(0, BitOr::bitor) != 0 {
                for pixel in run {
                    self.put(pixel.color());
                }
                last = run[run.len() - 1].color();
            }
        }
    }
}

struct Stream {
    groups: Vec<Group>,
    cache: Option<Cache>,
    tiles: Option<Tiles>,
}

impl Stream {
    fn read(bits: &mut Bits, size: [usize; 2], is_picture: bool) -> Option<Self> {
        let cache = if bits.flag() {
            let shift = bits.number(4);
            if !(1..=11).contains(&shift) {
                return None;
            }
            Some(Cache {
                colors: vec![0; 1 << shift],
                shift: 32 - shift,
            })
        } else {
            None
        };
        let tiles = if is_picture && bits.flag() {
            Some(Tiles::read(bits, size)?)
        } else {
            None
        };
        let numbers = tiles
            .iter()
            .flat_map(|tiles| tiles.colors.iter().map(number));
        let count = numbers.max().unwrap_or(0) + 1;
        if count > MOST_GROUPS {
            return None;
        }
        let cached = cache.as_ref().map_or(0, |cache| cache.colors.len());
        let groups = (0..count)
            .map(|_| Group::read(bits, cached))
            .collect::<Option<_>>()?;
        Some(Self {
            groups,
            cache,
            tiles,
        })
    }

    fn is_green(&self) -> bool {
        self.groups.iter().all(|group| group.rest == Some(0))
    }

    fn fill<P: Pixel>(mut self, bits: &mut Bits, width: usize, pixels: &mut [P]) -> Option<()> {
        let mut at = 0;
        while at < pixels.len() {
            let (group, end) = match &self.tiles {
                None => (0, pixels.len()),
                Some(tiles) => {
                    let (x, y) = (at % width, at / width);
                    let tile = x >> tiles.shift;
                    let end = ((tile + 1) << tiles.shift).min(width);
                    (number(&tiles.row(y)[tile]), y * width + end)
                }
            };
            at = part(
                bits,
                &self.groups[group],
                &mut self.cache,
                width,
                pixels,
                at..end,
            )?;
        }
        Some(())
    }
}

fn number([high, low, ..]: &[u8; 4]) -> usize {
    usize::from(*high) << 8 | usize::from(*low)
}

fn part<P: Pixel>(
    outer: &mut Bits,
    group: &Group,
    cache: &mut Option<Cache>,
    width: usize,
    pixels: &mut [P],
    range: Range<usize>,
) -> Option<usize> {
    let mut bits = *outer;
    let mut at = range.start;
    while at < range.end {
        bits.fill()?;
        let symbol = group.greens.symbol(&mut bits) as usize;
        if symbol < 256 {
            let color = group.rest(&mut bits) | (symbol as u32) << 8;
            pixels[at] = P::new(color);
            if let Some(cache) = cache {
                cache.put(color);
            }
            at += 1;
        } else if symbol < COLORS {
            let length = bits.amount(symbol as u32 - 256);
            let place = group.places.symbol(&mut bits);
            let distance = distance(bits.amount(place), width);
            if distance > at || length > pixels.len() - at {
                return None;
            }
            copy(pixels, at, distance, length);
            if let Some(cache) = cache
                && distance > 1
            {
                cache.put_all(&pixels[at..at + length], pixels[at - 1].color());
            }
            at += length;
        } else {
            let cache = cache.as_mut()?;
            let color = cache.colors[symbol - COLORS];
            cache.put(color);
            pixels[at] = P::new(color);
            at += 1;
        }
    }
    *outer = bits;
    Some(at)
}

fn distance(code: usize, width: usize) -> usize {
    let Some(near) = NEAR.get(code - 1) else {
        return code - NEAR.len();
    };
    let (down, across) = (usize::from(near >> 4), usize::from(near & 15));
    (down * width + 8).saturating_sub(across).max(1)
}

fn copy<P: Pixel>(pixels: &mut [P], at: usize, distance: usize, length: usize) {
    let start = at - distance;
    if distance == 1 {
        let pixel = pixels[start];
        pixels[at..at + length].fill(pixel);
    } else if distance >= length {
        pixels.copy_within(start..start + length, at);
    } else {
        for step in 0..length {
            pixels[at + step] = pixels[start + step];
        }
    }
}

fn image(bits: &mut Bits, size: [usize; 2]) -> Option<Vec<[u8; 4]>> {
    let mut pixels = vec![[0; 4]; size[0] * size[1]];
    Stream::read(bits, size, false)?.fill(bits, size[0], &mut pixels)?;
    Some(pixels)
}

pub(super) fn picture(chunk: &[u8], size: [usize; 2], out: &mut [u8]) -> Option<()> {
    let ([0x2f, head @ ..], body) = chunk.split_first_chunk::<5>()? else {
        return None;
    };
    let head = u32::from_le_bytes(*head);
    let sides = [head & 0x3fff, head >> 14 & 0x3fff].map(|side| side as usize + 1);
    if sides != size || head >> 29 != 0 {
        return None;
    }
    let picture = Picture::read(body, size)?;
    if out.len() == size[0] * size[1] * 4 {
        return picture.decode(out.as_chunks_mut().0);
    }
    let mut pixels = vec![[0; 4]; size[0] * size[1]];
    picture.decode(&mut pixels)?;
    for (out, [color @ .., _]) in out.as_chunks_mut().0.iter_mut().zip(&pixels) {
        *out = *color;
    }
    Some(())
}

pub(super) fn greens(body: &[u8], size: [usize; 2]) -> Option<Vec<u8>> {
    let picture = Picture::read(body, size)?;
    if picture.is_green() {
        let mut greens = vec![0; size[0] * size[1]];
        picture.decode(&mut greens)?;
        return Some(greens);
    }
    let mut pixels = vec![[0; 4]; size[0] * size[1]];
    picture.decode(&mut pixels)?;
    Some(pixels.iter().map(|[_, green, ..]| *green).collect())
}

struct Picture<'a> {
    bits: Bits<'a>,
    size: [usize; 2],
    across: usize,
    transforms: Vec<Transform>,
    stream: Stream,
}

impl<'a> Picture<'a> {
    fn read(body: &'a [u8], size: [usize; 2]) -> Option<Self> {
        let mut bits = Bits::new(body);
        let [mut across, height] = size;
        let mut transforms: Vec<Transform> = Vec::new();
        while bits.flag() {
            let transform = Transform::read(&mut bits, &mut across, height)?;
            let mut kinds = transforms.iter().map(discriminant);
            if kinds.any(|kind| kind == discriminant(&transform)) {
                return None;
            }
            transforms.push(transform);
        }
        let stream = Stream::read(&mut bits, [across, height], true)?;
        Some(Self {
            bits,
            size,
            across,
            transforms,
            stream,
        })
    }

    fn is_green(&self) -> bool {
        matches!(self.transforms[..], [] | [Transform::Palette { .. }]) && self.stream.is_green()
    }

    fn decode<P: Pixel>(mut self, pixels: &mut [P]) -> Option<()> {
        let [width, height] = self.size;
        let packed = &mut pixels[..self.across * height];
        self.stream.fill(&mut self.bits, self.across, packed)?;
        self.bits.all_there()?;
        let mut lines = self
            .transforms
            .rsplitn(2, |transform| transform.palette().is_some());
        transforms::undo(lines.next()?, packed, self.across);
        if let Some((shift, colors)) = self.transforms.iter().find_map(Transform::palette) {
            transforms::unpack(pixels, [self.across, width], shift, colors);
            transforms::undo(lines.next()?, pixels, width);
        }
        Some(())
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn the_number_of_a_group_is_in_red_and_green() {
        assert_eq!(super::number(&[2, 1, 9, 9]), 513);
    }
}
