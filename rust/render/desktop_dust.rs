use super::{Batch, BoxShape, Error, Frame, LoomSpeck, Quad, flush_specks, placement, rect, solids, stage};
use loom_render::{
    geometry::{Affine, Edges},
    runtime::{Display, Rgba, Speck, packed},
};
use std::{
    cell::RefCell,
    collections::{HashMap, VecDeque},
    hash::{BuildHasherDefault, Hasher},
};

const SIDE: f64 = 10. / 9.;
const MAX_SPECKS: usize = 6001;
const MAX_STREAMS: usize = 32;
const MAX_TOTAL_SEEDS: usize = 16_384;
const MAX_CLOUD_ENTRIES: usize = 128;
const MAX_CLOUD_SPECKS: usize = 32_768;

#[derive(Default)]
struct DustHash(u64);

impl Hasher for DustHash {
    fn finish(&self) -> u64 {
        let mut h = self.0;
        h ^= h >> 33;
        h = h.wrapping_mul(0xff51_afd7_ed55_8ccd);
        h ^ (h >> 33)
    }

    fn write(&mut self, bytes: &[u8]) {
        let mut h = self.0;
        for chunk in bytes.chunks_exact(8) {
            let w = u64::from_le_bytes([
                chunk[0], chunk[1], chunk[2], chunk[3], chunk[4], chunk[5], chunk[6], chunk[7],
            ]);
            h = (h ^ w).wrapping_mul(0x517c_c1b7_2722_0a95);
        }
        let rem = bytes.chunks_exact(8).remainder();
        if !rem.is_empty() {
            let mut w = 0u64;
            for (i, &b) in rem.iter().enumerate() {
                w |= u64::from(b) << (i * 8);
            }
            h = (h ^ w).wrapping_mul(0x517c_c1b7_2722_0a95);
        }
        self.0 = h;
    }

    fn write_u64(&mut self, value: u64) {
        self.0 = (self.0 ^ value).wrapping_mul(0x517c_c1b7_2722_0a95);
    }

    fn write_u32(&mut self, value: u32) {
        self.write_u64(u64::from(value));
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Hash)]
struct CloudKey {
    stream: u64,
    width: u64,
    height: u64,
    rate: u64,
    time: u64,
    color_a: u64,
    opacity: u64,
    rgb: u32,
}

#[derive(Clone, Copy)]
struct LocalSpeck {
    lx: f64,
    ly: f64,
    color: u32,
}

#[derive(Default)]
struct CloudCache {
    index: HashMap<CloudKey, (u32, u32), BuildHasherDefault<DustHash>>,
    specks: Vec<LocalSpeck>,
}

impl CloudCache {
    fn emit(&self, key: &CloudKey, word: Frame, dots: &mut Vec<LoomSpeck>) -> Option<usize> {
        let &(start, count) = self.index.get(key)?;
        let start = start as usize;
        let cached = &self.specks[start..start + count as usize];
        dots.reserve(cached.len());
        let wx = word.x;
        let wy = word.y;
        for &speck in cached {
            let x = wx + speck.lx;
            let y = wy + speck.ly;
            dots.push(LoomSpeck {
                x: x as f32,
                y: y as f32,
                w: ((x + SIDE) - x) as f32,
                h: ((y + SIDE) - y) as f32,
                color: speck.color,
            });
        }
        Some(cached.len())
    }

    fn begin_insert(&mut self, needed: usize) -> usize {
        if self.index.len() >= MAX_CLOUD_ENTRIES
            || self.specks.len() + needed > MAX_CLOUD_SPECKS
        {
            self.index.clear();
            self.specks.clear();
        }
        self.specks.reserve(needed.min(MAX_CLOUD_SPECKS));
        self.specks.len()
    }

    fn finish_insert(&mut self, key: CloudKey, start: usize) {
        let count = self.specks.len() - start;
        if count <= MAX_CLOUD_SPECKS {
            self.index.insert(key, (start as u32, count as u32));
        } else {
            self.specks.truncate(start);
        }
    }
}

struct Random(u64);

impl Random {
    fn new(stream: u64, number: i64) -> Self {
        Self(
            stream.wrapping_mul(0x9e37_79b9_7f4a_7c15)
                ^ (number as u64).wrapping_mul(0xd1b5_4a32_d192_ed03),
        )
    }

    fn unit(&mut self) -> f64 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        ((z ^ (z >> 31)) >> 11) as f64 / 9007199254740992.
    }
}

#[derive(Clone, Copy)]
struct Seed {
    u0: f64,
    u1: f64,
    vel: f64,
    base_alpha: f64,
    sin: f64,
    cos: f64,
}

impl Seed {
    #[inline]
    fn new(stream: u64, number: i64) -> Self {
        let mut random = Random::new(stream, number);
        let u0 = random.unit();
        let u1 = random.unit();
        let angle = random.unit() * std::f64::consts::TAU;
        let vel = (random.unit() * 2. - 1.) * 10.;
        let base_alpha = random.unit() + 0.5;
        let (sin, cos) = angle.sin_cos();
        Self {
            u0,
            u1,
            vel,
            base_alpha,
            sin,
            cos,
        }
    }

    #[inline(always)]
    fn unit_vector(&self) -> (f64, f64) {
        (self.sin, self.cos)
    }
}

#[derive(Default)]
struct StreamRing {
    start: i64,
    seeds: VecDeque<Seed>,
}

#[derive(Default)]
struct SeedCache {
    streams: Vec<StreamRing>,
    total: usize,
}

impl SeedCache {
    fn clear_others(&mut self, keep: usize) {
        for (index, ring) in self.streams.iter_mut().enumerate() {
            if index != keep && !ring.seeds.is_empty() {
                self.total -= ring.seeds.len();
                ring.seeds.clear();
            }
        }
    }

    fn prepare(&mut self, stream: u64, from: i64, last: i64) -> (&mut VecDeque<Seed>, usize, usize) {
        let index = (stream - 1) as usize;
        if self.streams.len() <= index {
            self.streams.resize_with(index + 1, StreamRing::default);
        }
        let needed = (last - from + 1) as usize;
        let ring = &self.streams[index];
        let extra = if ring.seeds.is_empty() {
            needed
        } else {
            let ring_end = ring.start.saturating_add(ring.seeds.len() as i64);
            if last < ring.start.saturating_sub(1) || from > ring_end {
                needed.saturating_sub(ring.seeds.len())
            } else {
                let front = ring.start.saturating_sub(from).max(0) as usize;
                let back = (last + 1).saturating_sub(ring_end).max(0) as usize;
                (ring.seeds.len() + front + back)
                    .min(MAX_SPECKS)
                    .saturating_sub(ring.seeds.len())
            }
        };
        if self.total + extra > MAX_TOTAL_SEEDS {
            self.clear_others(index);
        }
        let ring = &mut self.streams[index];
        if ring.seeds.is_empty() {
            ring.start = from;
            ring.seeds.reserve(needed);
            for number in from..=last {
                ring.seeds.push_back(Seed::new(stream, number));
            }
            self.total += needed;
            return (&mut ring.seeds, 0, needed);
        }
        let ring_end = ring.start.saturating_add(ring.seeds.len() as i64);
        if last < ring.start.saturating_sub(1) || from > ring_end {
            self.total -= ring.seeds.len();
            ring.seeds.clear();
            ring.start = from;
            ring.seeds.reserve(needed);
            for number in from..=last {
                ring.seeds.push_back(Seed::new(stream, number));
            }
            self.total += needed;
            return (&mut ring.seeds, 0, needed);
        }
        if from < ring.start {
            let prepend = (ring.start - from) as usize;
            if ring.seeds.len() + prepend > MAX_SPECKS {
                let drop = ring.seeds.len() + prepend - MAX_SPECKS;
                let keep = ring.seeds.len().saturating_sub(drop);
                self.total -= ring.seeds.len() - keep;
                ring.seeds.truncate(keep);
            }
            for number in (from..ring.start).rev() {
                ring.seeds.push_front(Seed::new(stream, number));
            }
            self.total += prepend;
            ring.start = from;
        }
        let ring_end = ring.start + ring.seeds.len() as i64;
        if last >= ring_end {
            let append = (last - ring_end + 1) as usize;
            if ring.seeds.len() + append > MAX_SPECKS {
                let drop = ring.seeds.len() + append - MAX_SPECKS;
                ring.seeds.drain(..drop);
                self.total -= drop;
                ring.start += drop as i64;
            }
            for number in ring_end..=last {
                ring.seeds.push_back(Seed::new(stream, number));
            }
            self.total += append;
        }
        let offset = (from - ring.start) as usize;
        (&mut ring.seeds, offset, needed)
    }
}

thread_local! {
    static SEEDS: RefCell<SeedCache> = RefCell::new(SeedCache::default());
    static CLOUDS: RefCell<CloudCache> = RefCell::new(CloudCache::default());
}

#[inline]
fn twinkle(age: f64) -> f64 {
    if age < 0.25 {
        0.
    } else if age < 0.5 {
        (age - 0.25) * 4.
    } else {
        1. - (age - 0.5) * 4.
    }
}

#[inline]
fn area(word: Frame) -> f64 {
    (word.width - 4.) * (word.height - 4.)
}

#[inline]
fn eval_seed(
    seed: &mut Seed,
    word: Frame,
    span_w: f64,
    span_h: f64,
    word_right: f64,
    word_bottom: f64,
    age: f64,
) -> Option<(f64, f64, f64)> {
    let alpha = (seed.base_alpha + twinkle(age)).min(1.);
    if alpha <= 0. {
        return None;
    }
    let left = word.x + 2. + seed.u0 * span_w;
    let top = word.y + 2. + seed.u1 * span_h;
    let travel = seed.vel * age;
    let (sin, cos) = seed.unit_vector();
    let x = left + cos * travel - SIDE / 2.;
    let y = top + sin * travel - SIDE / 2.;
    if x >= word.x && y >= word.y && x + SIDE <= word_right && y + SIDE <= word_bottom {
        Some((x, y, alpha))
    } else {
        None
    }
}

fn for_each_seed_slice<E>(
    seeds: &mut VecDeque<Seed>,
    offset: usize,
    count: usize,
    from: i64,
    mut visit: impl FnMut(&mut [Seed], i64) -> Result<(), E>,
) -> Result<(), E> {
    let (a, b) = seeds.as_mut_slices();
    let end = offset + count;
    if end <= a.len() {
        visit(&mut a[offset..end], from)
    } else if offset >= a.len() {
        visit(&mut b[offset - a.len()..end - a.len()], from)
    } else {
        let first_len = a.len() - offset;
        visit(&mut a[offset..], from)?;
        visit(&mut b[..count - first_len], from + first_len as i64)
    }
}

#[allow(clippy::too_many_arguments)]
fn emit_identity_inside(
    word: Frame,
    stream: u64,
    rate: f64,
    time: f64,
    rgb: u32,
    color_a: f64,
    opacity: f64,
    dots: &mut Vec<LoomSpeck>,
) -> Result<usize, Error> {
    let births = area(word) * rate;
    let last = (time * births).floor() as i64;
    let first = ((time - 1.) * births).floor() as i64;
    if first >= last {
        return Ok(0);
    }
    if last.saturating_sub(first) > MAX_SPECKS as i64 {
        return Err(Error::Limit);
    }
    let key = CloudKey {
        stream,
        width: word.width.to_bits(),
        height: word.height.to_bits(),
        rate: rate.to_bits(),
        time: time.to_bits(),
        color_a: color_a.to_bits(),
        opacity: opacity.to_bits(),
        rgb,
    };
    if let Some(emitted) = CLOUDS.with_borrow(|cache| cache.emit(&key, word, dots)) {
        return Ok(emitted);
    }
    let from = first + 1;
    let count = (last - first) as usize;
    dots.reserve(count);
    let span_w = word.width - 4.;
    let span_h = word.height - 4.;
    let word_right = word.x + word.width;
    let word_bottom = word.y + word.height;
    let before = dots.len();
    let base_x = word.x + 2.;
    let base_y = word.y + 2.;
    let half_side = SIDE / 2.;
    CLOUDS.with_borrow_mut(|clouds| {
        let start = clouds.begin_insert(count);
        let mut run_slice = |slice: &mut [Seed], start_num: i64| {
            let mut number = start_num;
            for seed in slice.iter() {
                let age = time - number as f64 / births;
                number += 1;
                let alpha = (seed.base_alpha + twinkle(age)).min(1.);
                if alpha <= 0. {
                    continue;
                }
                let left = base_x + seed.u0 * span_w;
                let top = base_y + seed.u1 * span_h;
                let travel = seed.vel * age;
                let (sin, cos) = seed.unit_vector();
                let x = left + cos * travel - half_side;
                let y = top + sin * travel - half_side;
                if x >= word.x && y >= word.y && x + SIDE <= word_right && y + SIDE <= word_bottom {
                    let ink = rgb | u32::from((color_a * (alpha * opacity) * 255.).round() as u8);
                    dots.push(LoomSpeck {
                        x: x as f32,
                        y: y as f32,
                        w: ((x + SIDE) - x) as f32,
                        h: ((y + SIDE) - y) as f32,
                        color: ink,
                    });
                    clouds.specks.push(LocalSpeck {
                        lx: x - word.x,
                        ly: y - word.y,
                        color: ink,
                    });
                }
            }
            Ok::<(), Error>(())
        };
        let res = if stream >= 1 && stream <= MAX_STREAMS as u64 {
            SEEDS.with_borrow_mut(|cache| {
                let (seeds, offset, count) = cache.prepare(stream, from, last);
                for_each_seed_slice(seeds, offset, count, from, |slice, start_num| {
                    run_slice(slice, start_num)
                })
            })
        } else {
            let mut err = Ok(());
            for number in from..=last {
                let mut seed = Seed::new(stream, number);
                if let Err(e) = run_slice(std::slice::from_mut(&mut seed), number) {
                    err = Err(e);
                    break;
                }
            }
            err
        };
        if res.is_ok() {
            clouds.finish_insert(key, start);
        } else {
            clouds.specks.truncate(start);
        }
        res
    })?;
    Ok(dots.len() - before)
}

fn specks(
    word: Frame,
    stream: u64,
    rate: f64,
    time: f64,
    mut draw: impl FnMut(f64, f64, f64) -> Result<(), Error>,
) -> Result<(), Error> {
    let births = area(word) * rate;
    let last = (time * births).floor() as i64;
    let first = ((time - 1.) * births).floor() as i64;
    if first >= last {
        return Ok(());
    }
    if last.saturating_sub(first) > MAX_SPECKS as i64 {
        return Err(Error::Limit);
    }
    let from = first + 1;
    let span_w = word.width - 4.;
    let span_h = word.height - 4.;
    let word_right = word.x + word.width;
    let word_bottom = word.y + word.height;
    if stream >= 1 && stream <= MAX_STREAMS as u64 {
        return SEEDS.with_borrow_mut(|cache| {
            let (seeds, offset, count) = cache.prepare(stream, from, last);
            for_each_seed_slice(seeds, offset, count, from, |slice, start_num| {
                let mut number = start_num;
                for seed in slice.iter_mut() {
                    let age = time - number as f64 / births;
                    number += 1;
                    if let Some((x, y, alpha)) =
                        eval_seed(seed, word, span_w, span_h, word_right, word_bottom, age)
                    {
                        draw(x, y, alpha)?;
                    }
                }
                Ok(())
            })
        });
    }
    for number in from..=last {
        let mut seed = Seed::new(stream, number);
        let age = time - number as f64 / births;
        if let Some((x, y, alpha)) =
            eval_seed(&mut seed, word, span_w, span_h, word_right, word_bottom, age)
        {
            draw(x, y, alpha)?;
        }
    }
    Ok(())
}

fn avoids_corners(batch: &Batch<'_>, area: Frame, scale: f64) -> bool {
    if batch.depth == 0 {
        return true;
    }
    let edges = Edges::frame(area).device(scale, false);
    let padded = Edges {
        left: edges.left - 1.,
        top: edges.top - 1.,
        right: edges.right + 1.,
        bottom: edges.bottom + 1.,
    };
    batch.clips[..batch.depth].iter().all(|clip| {
        let shared = padded.intersect(clip.rect);
        !shared.positive() || !clip.reaches(shared)
    })
}

pub(super) fn paint(
    batch: &mut Batch<'_>,
    display: &Display,
    words: &[Frame],
    transform: Affine,
    color: Rgba,
    opacity: f64,
) -> Result<(), Error> {
    if words.is_empty() {
        return Ok(());
    }
    let (size, _) = display.surface().ok_or(Error::Surface)?;
    let time = display.drawing().map_or(0., |scene| scene.dust_time());
    let is_identity = transform == Affine::IDENTITY;
    let visible = words.iter().copied().filter(|word| {
        let rect = if is_identity { *word } else { transform.bounds(*word) };
        word.width > 4.
            && word.height > 4.
            && rect.x < size.width
            && rect.y < size.height
            && rect.x + rect.width > 0.
            && rect.y + rect.height > 0.
    });
    let total: f64 = visible.clone().map(area).sum();
    let rate = (6000. / total.max(1.)).min(0.35);
    let straight = is_identity
        || (transform.b == 0.
            && transform.c == 0.
            && transform.a > 0.
            && transform.d > 0.);
    let (scale, visible_clip) = stage(|s| (f64::from(s.scale), s.visible_clip(None)));
    let mut dots = if straight && visible_clip.is_some() {
        let mut pooled = stage(|s| s.take_specks());
        if pooled.capacity() == 0 {
            pooled.reserve(((total * rate * 0.75) as usize).min(MAX_SPECKS));
        }
        pooled
    } else {
        Vec::new()
    };
    let rgb = u32::from_be_bytes([color[0], color[1], color[2], 0.].map(|v| (v * 255.).round() as u8));
    let color_a = color[3];
    let result = (|| {
        for (index, word) in visible.enumerate() {
            let word_bounds = if is_identity { word } else { transform.bounds(word) };
            let fast = straight && avoids_corners(batch, word_bounds, scale);
            if !fast {
                flush_specks(&mut dots);
            }
            if fast {
                let Some(area) = visible_clip else {
                    let mut count = 0usize;
                    specks(word, index as u64 + 1, rate, time, |_, _, _| {
                        count += 1;
                        Ok(())
                    })?;
                    batch.spend(count)?;
                    continue;
                };
                let [wx, wy, ww, wh] = placement(word_bounds);
                let inside_clip = wx > f32::from(area.left()) + 1.
                    && wx + ww < f32::from(area.right()) - 1.
                    && wy > f32::from(area.top()) + 1.
                    && wy + wh < f32::from(area.bottom()) - 1.;
                let births = (word.width - 4.) * (word.height - 4.) * rate;
                let max_count = ((time * births).floor() as i64)
                    .saturating_sub(((time - 1.) * births).floor() as i64)
                    .max(0) as usize;
                let checked = batch.remaining >= max_count;
                if is_identity && inside_clip && checked {
                    let emitted = emit_identity_inside(
                        word,
                        index as u64 + 1,
                        rate,
                        time,
                        rgb,
                        color_a,
                        opacity,
                        &mut dots,
                    )?;
                    batch.remaining -= emitted;
                    continue;
                }
                let mut emitted = 0usize;
                specks(word, index as u64 + 1, rate, time, |x, y, alpha| {
                    if checked {
                        emitted += 1;
                    } else {
                        batch.spend(1)?;
                    }
                    let ink = rgb | u32::from((color_a * (alpha * opacity) * 255.).round() as u8);
                    let (px, py, pw, ph) = if is_identity {
                        (
                            x as f32,
                            y as f32,
                            ((x + SIDE) - x) as f32,
                            ((y + SIDE) - y) as f32,
                        )
                    } else {
                        let lx = transform.a * x + transform.tx;
                        let ty = transform.d * y + transform.ty;
                        let rx = transform.a * (x + SIDE) + transform.tx;
                        let by = transform.d * (y + SIDE) + transform.ty;
                        (lx as f32, ty as f32, (rx - lx) as f32, (by - ty) as f32)
                    };
                    if inside_clip || rect(px, py, pw, ph).intersects(&area) {
                        dots.push(LoomSpeck {
                            x: px,
                            y: py,
                            w: pw,
                            h: ph,
                            color: ink,
                        });
                    }
                    Ok(())
                })?;
                if checked {
                    batch.remaining -= emitted;
                }
            } else {
                specks(word, index as u64 + 1, rate, time, |x, y, alpha| {
                    batch.spend(1)?;
                    let ink = rgb | u32::from((color_a * (alpha * opacity) * 255.).round() as u8);
                    batch.exact_quad(
                        Quad {
                            shape: BoxShape {
                                frame: Frame {
                                    x,
                                    y,
                                    width: SIDE,
                                    height: SIDE,
                                },
                                ..Default::default()
                            },
                            color: ink,
                            ..Default::default()
                        },
                        transform,
                        1.,
                    )
                })?;
            }
        }
        flush_specks(&mut dots);
        Ok(())
    })();
    stage(|s| s.return_specks(dots));
    result
}

pub(super) fn media(
    batch: &mut Batch<'_>,
    specks: &[Speck],
    transform: Affine,
    opacity: f64,
) -> Result<(), Error> {
    if opacity <= 0. || specks.is_empty() {
        return Ok(());
    }
    let straight = transform.b == 0.
        && transform.c == 0.
        && transform.a > 0.
        && transform.d > 0.;
    batch.spend(specks.len())?;
    let parts = specks.iter().map(|speck| {
        let frame = Frame { x: speck.x, y: speck.y, width: speck.side, height: speck.side };
        (frame, packed([1.; 4], (speck.alpha * opacity).clamp(0., 1.)))
    });
    if straight && batch.depth == 0 {
        let mut dots = parts.map(|(frame, ink)| (transform.bounds(frame), ink)).peekable();
        if dots.peek().is_some() {
            solids(None, dots);
        }
        return Ok(());
    }
    if straight {
        let (scale, visible_clip) = stage(|s| (f64::from(s.scale), s.visible_clip(None)));
        let mut dots = if visible_clip.is_some() {
            stage(|s| s.take_specks())
        } else {
            Vec::new()
        };
        let result = (|| {
            for (frame, color) in parts {
                let area = transform.bounds(frame);
                let edges = Edges::frame(area).device(scale, false);
                if !edges.positive() {
                    continue;
                }
                let is_cut = batch.clips[..batch.depth].iter().any(|clip| {
                    let shared = edges.intersect(clip.rect);
                    shared.positive() && clip.reaches(shared)
                });
                if !is_cut {
                    if let Some(clip) = visible_clip {
                        let [x, y, w, h] = placement(edges.points(scale));
                        if rect(x, y, w, h).intersects(&clip) {
                            dots.push(LoomSpeck { x, y, w, h, color });
                        }
                    }
                } else {
                    flush_specks(&mut dots);
                    let quad = Quad { shape: BoxShape { frame, ..Default::default() }, color, ..Default::default() };
                    batch.exact_quad(quad, transform, 1.)?;
                }
            }
            flush_specks(&mut dots);
            Ok(())
        })();
        stage(|s| s.return_specks(dots));
        return result;
    }
    parts.into_iter().try_for_each(|(frame, color)| {
        let quad = Quad { shape: BoxShape { frame, ..Default::default() }, color, ..Default::default() };
        batch.exact_quad(quad, transform, 1.)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn reference(word: Frame, stream: u64, rate: f64, time: f64) -> Vec<(u64, u64, u64)> {
        let births = area(word) * rate;
        let last = (time * births).floor() as i64;
        let first = ((time - 1.) * births).floor() as i64;
        let mut out = Vec::new();
        for number in first + 1..=last {
            let mut random = Random::new(stream, number);
            let age = time - number as f64 / births;
            let left = word.x + 2. + random.unit() * (word.width - 4.);
            let top = word.y + 2. + random.unit() * (word.height - 4.);
            let angle = random.unit() * std::f64::consts::TAU;
            let travel = (random.unit() * 2. - 1.) * 10. * age;
            let alpha = (random.unit() + 0.5 + twinkle(age)).min(1.);
            if alpha <= 0. {
                continue;
            }
            let (sin, cos) = angle.sin_cos();
            let x = left + cos * travel - SIDE / 2.;
            let y = top + sin * travel - SIDE / 2.;
            if x >= word.x
                && y >= word.y
                && x + SIDE <= word.x + word.width
                && y + SIDE <= word.y + word.height
            {
                out.push((x.to_bits(), y.to_bits(), alpha.to_bits()));
            }
        }
        out
    }

    #[test]
    fn rolling_seed_cache_matches_reference_across_sliding_and_jumps() {
        let narrow = Frame { x: 12., y: 20., width: 44., height: 18. };
        let wide = Frame { x: 12., y: 20., width: 220., height: 22. };
        for (stream, word, time) in [
            (1, narrow, 0.0),
            (1, wide, 0.0),
            (1, wide, 1.0 / 60.0),
            (1, wide, 2.0 / 60.0),
            (1, narrow, 2.0 / 60.0),
            (1, wide, 15.7),
            (1, wide, 15.7 + 1.0 / 60.0),
            (2, wide, 0.0),
            (MAX_STREAMS as u64 + 5, wide, 0.5),
        ] {
            let mut got = Vec::new();
            specks(word, stream, 0.35, time, |x, y, a| {
                got.push((x.to_bits(), y.to_bits(), a.to_bits()));
                Ok(())
            })
            .unwrap();
            assert_eq!(got, reference(word, stream, 0.35, time));
        }
    }

    #[test]
    fn cached_dust_cloud_matches_reference_across_shifts_and_times() {
        let base = Frame { x: 18., y: 40., width: 96., height: 18. };
        let shifted = Frame { x: 18., y: 212., width: 96., height: 18. };
        let rgb = 0x11223300u32;
        for (word, time) in [(base, 0.0), (base, 0.0), (shifted, 0.0), (shifted, 0.25)] {
            let mut dots = Vec::new();
            emit_identity_inside(word, 1, 0.35, time, rgb, 1.0, 0.85, &mut dots).unwrap();
            let expected: Vec<_> = reference(word, 1, 0.35, time)
                .into_iter()
                .map(|(xb, yb, ab)| {
                    let x = f64::from_bits(xb);
                    let y = f64::from_bits(yb);
                    let alpha = f64::from_bits(ab);
                    let ink = rgb | u32::from((1.0 * (alpha * 0.85) * 255.).round() as u8);
                    (
                        (x as f32).to_bits(),
                        (y as f32).to_bits(),
                        (((x + SIDE) - x) as f32).to_bits(),
                        (((y + SIDE) - y) as f32).to_bits(),
                        ink,
                    )
                })
                .collect();
            let actual: Vec<_> = dots
                .into_iter()
                .map(|d| (d.x.to_bits(), d.y.to_bits(), d.w.to_bits(), d.h.to_bits(), d.color))
                .collect();
            assert_eq!(actual, expected);
        }
    }
}
