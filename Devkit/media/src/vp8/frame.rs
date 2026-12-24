use super::{
    bits::Bits,
    blocks::{self, Row, add_block, add_level, predict, predict_block, spread},
    colors::Upsampled,
    edges::{Limits, smooth, turn_in, turn_out},
    tables::{AC_STEPS, BANDS, BLOCK_MODES, DC_STEPS, TOKEN_UPDATES, TOKENS, ZIGZAG},
};
use std::array::from_fn;

const BLOCKS: u8 = u8::MAX;
const MOST: u32 = 19_000;

type Odds = [[u8; 11]; 3];
type Steps = [i32; 2];

#[derive(Clone, Copy, Default)]
struct Segment {
    step: i32,
    level: i32,
    whole: Steps,
    luma: Steps,
    chroma: Steps,
    limits: [Limits; 2],
}

#[derive(Clone, Copy, Default)]
struct Neighbor {
    whole: bool,
    luma: [bool; 4],
    chroma: [[bool; 2]; 2],
}

impl Neighbor {
    fn clear(&mut self, has_whole: bool) {
        *self = Self {
            whole: self.whole && !has_whole,
            ..Self::default()
        };
    }
}

struct Macroblock {
    segment: usize,
    is_empty: bool,
    luma: u8,
    blocks: [[u8; 4]; 4],
    chroma: u8,
}

struct Header {
    segments: [Segment; 4],
    segment_odds: Option<[u8; 3]>,
    empty_odds: Option<u8>,
    odds: Box<[[Odds; 16]; 4]>,
    is_simple: bool,
}

struct Coded {
    end: usize,
    weight: u32,
    block: [i16; 16],
}

fn limits(level: i32, sharpness: i32) -> Limits {
    let level = level.clamp(0, 63) as u8;
    if level == 0 {
        return Limits::default();
    }
    let flat = match sharpness as u8 {
        0 => level,
        sharpness => (level >> (1 + u8::from(sharpness > 4))).min(9 - sharpness),
    };
    let flat = flat.max(1);
    Limits {
        outer: (level + 2) * 2 + flat,
        inner: level * 2 + flat,
        flat,
        steep: u8::from(level >= 15) + u8::from(level >= 40),
    }
}

impl Header {
    fn read<'a>(bits: &mut Bits<'a>, rest: &'a [u8]) -> Option<(Self, Vec<Bits<'a>>)> {
        if bits.flag() {
            return None;
        }
        bits.flag();
        let mut segments = [Segment::default(); 4];
        let mut segment_odds = None;
        let mut is_added = true;
        if bits.flag() {
            is_added = false;
            let has_map = bits.flag();
            if bits.flag() {
                is_added = !bits.flag();
                for segment in &mut segments {
                    segment.step = bits.signed(7);
                }
                for segment in &mut segments {
                    segment.level = bits.signed(6);
                }
            }
            if has_map {
                segment_odds = Some(from_fn(|_| {
                    if bits.flag() {
                        bits.number(8) as u8
                    } else {
                        255
                    }
                }));
            }
        }
        let is_simple = bits.flag();
        let level = bits.number(6);
        let sharpness = bits.number(3);
        let mut changes = [0; 2];
        if bits.flag() && bits.flag() {
            let all: [i32; 8] = from_fn(|_| bits.signed(6));
            changes = [all[0], all[0] + all[4]];
        }
        let count = 1 << bits.number(2);
        let (sizes, mut rest) = rest.split_at_checked(3 * (count - 1))?;
        let mut parts = Vec::with_capacity(count);
        for size in sizes.as_chunks::<3>().0 {
            let size = u32::from_le_bytes([size[0], size[1], size[2], 0]) as usize;
            let part = rest.split_at_checked(size)?;
            parts.push(Bits::new(part.0)?);
            rest = part.1;
        }
        parts.push(Bits::new(rest)?);
        let step = bits.number(7);
        let [luma_dc, whole_dc, whole_ac, chroma_dc, chroma_ac] = from_fn(|_| bits.signed(4));
        let pick = |steps: &[i32; 128], step: i32| steps[step.clamp(0, 127) as usize];
        for segment in &mut segments {
            let base = if is_added { [step, level] } else { [0; 2] };
            let (step, own) = (segment.step + base[0], segment.level + base[1]);
            segment.luma = [pick(&DC_STEPS, step + luma_dc), pick(&AC_STEPS, step)];
            segment.whole = [
                pick(&DC_STEPS, step + whole_dc) * 2,
                (pick(&AC_STEPS, step + whole_ac) * 155 / 100).max(8),
            ];
            segment.chroma = [
                pick(&DC_STEPS, step + chroma_dc).min(132),
                pick(&AC_STEPS, step + chroma_ac),
            ];
            if level > 0 {
                let own = own.clamp(0, 63);
                segment.limits = changes.map(|change| limits(own + change, sharpness));
            }
        }
        bits.flag();
        let mut tokens = TOKENS;
        for (token, odds) in tokens.iter_mut().zip(&TOKEN_UPDATES) {
            if bits.bit(*odds) {
                *token = bits.number(8) as u8;
            }
        }
        let (tokens, _) = tokens.as_chunks::<11>();
        let empty_odds = bits.flag().then(|| bits.number(8) as u8);
        let header = Self {
            segments,
            segment_odds,
            empty_odds,
            odds: Box::new(from_fn(|kind| {
                BANDS.map(|band| from_fn(|near| tokens[(kind * 8 + band) * 3 + near]))
            })),
            is_simple,
        };
        Some((header, parts))
    }

    fn macroblock(&self, bits: &mut Bits, above: &mut [u8; 4], left: &mut [u8; 4]) -> Macroblock {
        let segment = self.segment_odds.map_or(0, |odds| {
            if bits.bit(odds[0]) {
                2 + usize::from(bits.bit(odds[2]))
            } else {
                usize::from(bits.bit(odds[1]))
            }
        });
        let is_empty = self.empty_odds.is_some_and(|odds| bits.bit(odds));
        let luma = match () {
            () if !bits.bit(145) => BLOCKS,
            () if bits.bit(156) => {
                if bits.bit(128) {
                    blocks::TRUE_MOTION
                } else {
                    blocks::HORIZONTAL
                }
            }
            () if bits.bit(163) => blocks::VERTICAL,
            () => blocks::DC,
        };
        let mut blocks = [[luma; 4]; 4];
        if luma == BLOCKS {
            for (row, left) in blocks.iter_mut().zip(left) {
                for (mode, above) in row.iter_mut().zip(&mut *above) {
                    *mode = block_mode(bits, *above, *left);
                    (*above, *left) = (*mode, *mode);
                }
            }
        } else {
            (*above, *left) = ([luma; 4], [luma; 4]);
        }
        let chroma = match () {
            () if !bits.bit(142) => blocks::DC,
            () if !bits.bit(114) => blocks::VERTICAL,
            () if !bits.bit(183) => blocks::HORIZONTAL,
            () => blocks::TRUE_MOTION,
        };
        Macroblock {
            segment,
            is_empty,
            luma,
            blocks,
            chroma,
        }
    }
}

fn block_mode(bits: &mut Bits, above: u8, left: u8) -> u8 {
    let odds = &BLOCK_MODES[(usize::from(above) * 10 + usize::from(left)) * 9..][..9];
    let mut is = |at: usize| bits.bit(odds[at]);
    match () {
        () if !is(0) => blocks::DC,
        () if !is(1) => blocks::TRUE_MOTION,
        () if !is(2) => blocks::VERTICAL,
        () if !is(3) => match () {
            () if !is(4) => blocks::HORIZONTAL,
            () if !is(5) => blocks::DOWN_RIGHT,
            () => blocks::VERTICAL_RIGHT,
        },
        () if !is(6) => blocks::DOWN_LEFT,
        () if !is(7) => blocks::VERTICAL_LEFT,
        () if !is(8) => blocks::HORIZONTAL_DOWN,
        () => blocks::HORIZONTAL_UP,
    }
}

fn large(bits: &mut Bits, odds: &[u8; 11]) -> i32 {
    let more = |bits: &mut Bits, odds: &[u8]| {
        odds.iter()
            .fold(0, |value, odds| value * 2 - bits.mask(*odds))
    };
    if !bits.bit(odds[3]) {
        if !bits.bit(odds[4]) {
            return 2;
        }
        return 3 + more(bits, &odds[5..6]);
    }
    if !bits.bit(odds[6]) {
        if !bits.bit(odds[7]) {
            return 5 + more(bits, &[159]);
        }
        return 7 + more(bits, &[165, 145]);
    }
    if !bits.bit(odds[8]) {
        if !bits.bit(odds[9]) {
            return 11 + more(bits, &[173, 148, 140]);
        }
        return 19 + more(bits, &[176, 155, 140, 135]);
    }
    if !bits.bit(odds[10]) {
        return 35 + more(bits, &[180, 157, 141, 134, 130]);
    }
    67 + more(
        bits,
        &[254, 254, 243, 230, 196, 177, 153, 140, 133, 130, 129],
    )
}

fn coded(all: &mut Bits, odds: &[Odds; 16], near: usize, first: usize, steps: Steps) -> Coded {
    let mut bits = *all;
    let mut coded = Coded {
        end: 0,
        weight: 0,
        block: [0; 16],
    };
    let mut near = near;
    let mut may_end = true;
    for at in first..16 {
        let odds = &odds[at][near];
        if may_end && !bits.bit(odds[0]) {
            break;
        }
        coded.end = at + 1;
        may_end = bits.bit(odds[1]);
        if !may_end {
            near = 0;
            continue;
        }
        let value = if bits.bit(odds[2]) {
            near = 2;
            large(&mut bits, odds)
        } else {
            near = 1;
            1
        };
        let value = value * steps[usize::from(at > 0)];
        coded.weight += value as u32;
        let sign = bits.mask(128);
        let value = (value ^ sign) - sign;
        coded.block[ZIGZAG[at] & 15] = value as i16;
    }
    *all = bits;
    coded
}

struct Canvas {
    luma: [Row; 17],
    chroma: [Row; 9],
}

impl Canvas {
    fn new(is_top: bool) -> Self {
        let mut canvas = Self {
            luma: [[129; blocks::SIDE]; 17],
            chroma: [[129; blocks::SIDE]; 9],
        };
        if is_top {
            canvas.luma[0].fill(127);
            canvas.chroma[0].fill(127);
        }
        canvas
    }

    fn enter(&mut self, above: &[u8; 32], next: [u8; 4]) {
        let [luma @ .., blue, red] = above.as_chunks::<8>().0 else {
            return;
        };
        self.luma[0][1..17].copy_from_slice(luma.as_flattened());
        for row in self.luma.iter_mut().step_by(4) {
            row[17..21].copy_from_slice(&next);
        }
        self.chroma[0][1..9].copy_from_slice(blue);
        self.chroma[0][17..25].copy_from_slice(red);
    }

    fn leave(&mut self, picture: &mut Picture, x: usize, y: usize) -> [u8; 32] {
        let at = x * 16 + 16;
        for (row, line) in self.luma[1..].iter().zip(picture.luma(y * 16)) {
            line[at..][..16].copy_from_slice(&row[1..17]);
        }
        let at = x * 8 + 8;
        let middle = picture.stride / 2;
        for (row, line) in self.chroma[1..].iter().zip(picture.chroma(y * 8)) {
            line[at..][..8].copy_from_slice(&row[1..9]);
            line[middle + at..][..8].copy_from_slice(&row[17..25]);
        }
        let mut last = [0; 32];
        last[..16].copy_from_slice(&self.luma[16][1..17]);
        last[16..24].copy_from_slice(&self.chroma[8][1..9]);
        last[24..].copy_from_slice(&self.chroma[8][17..25]);
        for row in &mut self.luma {
            row[0] = row[16];
        }
        for row in &mut self.chroma {
            (row[0], row[16]) = (row[8], row[24]);
        }
        last
    }
}

struct Tokens<'a> {
    header: &'a Header,
    bits: Bits<'a>,
    left: Neighbor,
}

impl Tokens<'_> {
    fn block(&mut self, kind: usize, near: usize, steps: Steps, level: i32) -> Option<Coded> {
        let first = usize::from(kind == 0);
        let mut coded = coded(&mut self.bits, &self.header.odds[kind], near, first, steps);
        if kind == 0 {
            coded.block[0] = level as i16;
            coded.weight = coded.weight.saturating_add(level.unsigned_abs());
        }
        (coded.weight <= MOST).then_some(coded)
    }

    fn levels(&mut self, above: &mut Neighbor, steps: Steps) -> Option<[i32; 16]> {
        let near = usize::from(above.whole) + usize::from(self.left.whole);
        let whole = coded(&mut self.bits, &self.header.odds[1], near, 0, steps);
        (above.whole, self.left.whole) = (whole.end > 0, whole.end > 0);
        (whole.weight <= i16::MAX as u32).then(|| spread(&whole.block))
    }

    fn add(coded: &Coded, rows: &mut [Row], at: usize) -> bool {
        let is_changed = coded.end > 0 || coded.block[0] != 0;
        if is_changed && let Some(rows) = rows.first_chunk_mut() {
            if coded.end > 1 {
                add_block(rows, at, &coded.block);
            } else {
                add_level(rows, at, coded.block[0]);
            }
        }
        is_changed
    }

    fn macroblock(
        &mut self,
        canvas: &mut Canvas,
        macroblock: &Macroblock,
        above: &mut Neighbor,
        is_inside: [bool; 2],
    ) -> Option<bool> {
        let segment = &self.header.segments[macroblock.segment];
        let is_empty = macroblock.is_empty;
        let has_whole = macroblock.luma != BLOCKS;
        predict::<8>(&mut canvas.chroma, 0, macroblock.chroma, is_inside);
        predict::<8>(&mut canvas.chroma, 16, macroblock.chroma, is_inside);
        if has_whole {
            predict::<16>(&mut canvas.luma, 0, macroblock.luma, is_inside);
        }
        if is_empty {
            self.left.clear(has_whole);
            above.clear(has_whole);
            if has_whole {
                return Some(false);
            }
        }
        let levels = if has_whole {
            self.levels(above, segment.whole)?
        } else {
            [0; 16]
        };
        let kind = if has_whole { 0 } else { 3 };
        let mut is_changed = false;
        for (at, level) in levels.iter().enumerate() {
            let (x, y) = (at % 4, at / 4);
            if !has_whole {
                let rows = canvas.luma[y * 4..].first_chunk_mut()?;
                predict_block(rows, x * 4, macroblock.blocks[y][x]);
            }
            if !is_empty {
                let near = usize::from(above.luma[x]) + usize::from(self.left.luma[y]);
                let coded = self.block(kind, near, segment.luma, *level)?;
                (above.luma[x], self.left.luma[y]) = (coded.end > 0, coded.end > 0);
                is_changed |= Self::add(&coded, &mut canvas.luma[y * 4 + 1..], x * 4 + 1);
            }
        }
        if is_empty {
            return Some(false);
        }
        for at in 0..8 {
            let (plane, x, y) = (at / 4, at % 2, at / 2 % 2);
            let near =
                usize::from(above.chroma[plane][x]) + usize::from(self.left.chroma[plane][y]);
            let coded = self.block(2, near, segment.chroma, 0)?;
            above.chroma[plane][x] = coded.end > 0;
            self.left.chroma[plane][y] = coded.end > 0;
            let rows = &mut canvas.chroma[y * 4 + 1..];
            is_changed |= Self::add(&coded, rows, plane * 16 + x * 4 + 1);
        }
        Some(is_changed)
    }
}

struct Picture {
    stride: usize,
    luma: Vec<u8>,
    chroma: Vec<u8>,
}

impl Picture {
    fn new(across: usize) -> Self {
        let stride = across * 16 + 32;
        Self {
            stride,
            luma: vec![0; stride * 32],
            chroma: vec![0; stride * 16],
        }
    }

    fn luma(&mut self, y: usize) -> impl Iterator<Item = &mut [u8]> {
        self.luma[y % 32 * self.stride..].chunks_exact_mut(self.stride)
    }

    fn chroma(&mut self, y: usize) -> impl Iterator<Item = &mut [u8]> {
        self.chroma[y % 16 * self.stride..].chunks_exact_mut(self.stride)
    }

    fn smooth_luma(&mut self, [x, y]: [usize; 2], limits: Limits, is_simple: bool, inner: bool) {
        let stride = self.stride;
        if x > 0 || inner {
            let from = |row: usize| (y % 2 * 16 + row) * stride + x * 16 + 12;
            let mut lines = [[0; 16]; 24];
            turn_in(&self.luma, from, &mut lines);
            smooth(&mut lines[..20], limits, is_simple, [x > 0, inner]);
            turn_out(&mut lines, &mut self.luma, from);
        }
        if y > 0 || inner {
            let at = |row: usize| (y * 16 + 28 + row) % 32 * stride + x * 16 + 16;
            let mut lines = [[0; 16]; 20];
            for (row, line) in lines.iter_mut().enumerate() {
                line.copy_from_slice(&self.luma[at(row)..][..16]);
            }
            smooth(&mut lines, limits, is_simple, [y > 0, inner]);
            for (row, line) in lines.iter().enumerate() {
                self.luma[at(row)..][..16].copy_from_slice(line);
            }
        }
    }

    fn smooth_chroma(&mut self, [x, y]: [usize; 2], limits: Limits, inner: bool) {
        let (stride, middle) = (self.stride, self.stride / 2);
        if x > 0 || inner {
            let from = |row: usize| (y % 2 * 8 + row % 8) * stride + row / 8 * middle + x * 8 + 4;
            let mut lines = [[0; 16]; 16];
            turn_in(&self.chroma, from, &mut lines);
            smooth(&mut lines[..12], limits, false, [x > 0, inner]);
            turn_out(&mut lines, &mut self.chroma, from);
        }
        if y > 0 || inner {
            let at = |row: usize| (y * 8 + 12 + row) % 16 * stride + x * 8 + 8;
            let mut lines = [[0; 16]; 12];
            for (row, line) in lines.iter_mut().enumerate() {
                line[..8].copy_from_slice(&self.chroma[at(row)..][..8]);
                line[8..].copy_from_slice(&self.chroma[at(row) + middle..][..8]);
            }
            smooth(&mut lines, limits, false, [y > 0, inner]);
            for (row, line) in lines.iter().enumerate() {
                self.chroma[at(row)..][..8].copy_from_slice(&line[..8]);
                self.chroma[at(row) + middle..][..8].copy_from_slice(&line[8..]);
            }
        }
    }
}

pub(super) fn decode(
    data: &[u8],
    [width, height]: [usize; 2],
    alpha: &[u8],
    out: &mut [u8],
) -> Option<()> {
    let (head, rest) = data.split_first_chunk::<10>()?;
    let tag = u32::from_le_bytes([head[0], head[1], head[2], 0]);
    let own = [6, 8].map(|at| usize::from(u16::from_le_bytes([head[at], head[at + 1]]) & 0x3fff));
    if tag & 1 != 0 || head[3..6] != [0x9d, 1, 0x2a] || own != [width, height] {
        return None;
    }
    let (first, rest) = rest.split_at_checked((tag >> 5) as usize)?;
    let mut bits = Bits::new(first)?;
    let (header, mut parts) = Header::read(&mut bits, rest)?;
    let (across, down) = (width.div_ceil(16), height.div_ceil(16));
    let mut picture = Picture::new(across);
    let mut upsampled = Upsampled::new(width);
    let mut neighbors = vec![Neighbor::default(); across];
    let mut modes = vec![[blocks::DC; 4]; across];
    let mut above = vec![[127; 32]; across];
    let mut smoothing = Vec::with_capacity(across);
    let channels = if alpha.is_empty() { 3 } else { 4 };
    let mut out = out.chunks_exact_mut(width * channels);
    let mut done = 0;
    for y in 0..down {
        let part = y % parts.len();
        let mut tokens = Tokens {
            header: &header,
            bits: parts[part],
            left: Neighbor::default(),
        };
        let mut left = [blocks::DC; 4];
        let mut canvas = Canvas::new(y == 0);
        for x in 0..across {
            let macroblock = header.macroblock(&mut bits, &mut modes[x], &mut left);
            let next = match above.get(x + 1) {
                _ if y == 0 => [127; 4],
                Some(next) => *next.first_chunk()?,
                None => [above[x][15]; 4],
            };
            canvas.enter(&above[x], next);
            let is_inside = [y > 0, x > 0];
            let is_changed =
                tokens.macroblock(&mut canvas, &macroblock, &mut neighbors[x], is_inside)?;
            above[x] = canvas.leave(&mut picture, x, y);
            let is_blocks = macroblock.luma == BLOCKS;
            let limits = header.segments[macroblock.segment].limits[usize::from(is_blocks)];
            smoothing.push((limits, is_blocks || is_changed));
        }
        parts[part] = tokens.bits;
        if !bits.is_complete() || !tokens.bits.is_complete() {
            return None;
        }
        for (x, (limits, inner)) in smoothing.drain(..).enumerate() {
            if limits.outer > 0 {
                picture.smooth_luma([x, y], limits, header.is_simple, inner);
                if !header.is_simple {
                    picture.smooth_chroma([x, y], limits, inner);
                }
            }
        }
        let ready = if y + 1 == down { height } else { y * 16 + 8 };
        let chroma = |row: usize| &picture.chroma[row % 16 * picture.stride..][..picture.stride];
        for (row, out) in (done..ready).zip(&mut out) {
            let last = height.div_ceil(2) - 1;
            let far = if row % 2 == 0 {
                (row / 2).saturating_sub(1)
            } else {
                (row / 2 + 1).min(last)
            };
            let luma = &picture.luma[row % 32 * picture.stride + 16..][..width];
            let alpha = if alpha.is_empty() {
                alpha
            } else {
                &alpha[row * width..][..width]
            };
            upsampled.write(luma, [chroma(row / 2), chroma(far)], alpha, out);
        }
        done = ready;
    }
    Some(())
}
