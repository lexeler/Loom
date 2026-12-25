use super::sound::{SOUND_RATE, finite};
use std::{
    f64::consts::PI,
    sync::{Arc, LazyLock, Mutex},
    thread,
};

const REACH: f64 = 76.;
const CUTOFF: f64 = 0.9535;
const SHAPE: f64 = 11.2;
const LANES: usize = 8;
const MAX_PHASES: u64 = 1024;
const BLOCK: usize = 1024;
const MAX_THREADS: usize = 4;
const SHORTEST_SHARE: usize = SOUND_RATE as usize * 5;
const MAX_CACHED_FILTERS: usize = 8;
const MAX_CACHED_TAPS: usize = 256 << 10;

static FILTERS: LazyLock<Mutex<Vec<(u32, Arc<Filter>)>>> = LazyLock::new(|| Mutex::new(Vec::new()));

fn bessel(x: f64) -> f64 {
    let (mut sum, mut term, mut step) = (1., 1., 1.);
    while term > sum * 1e-17 {
        term *= (x / 2. / step).powi(2);
        sum += term;
        step += 1.;
    }
    sum
}

fn kernel(distance: f64) -> f64 {
    let edge = 1. - (distance / REACH).powi(2);
    if edge <= 0. {
        return 0.;
    }
    let angle = PI * distance;
    let sinc = if angle.abs() < 1e-9 { 1. } else { angle.sin() / angle };
    sinc * bessel(SHAPE * edge.sqrt())
}

struct Filter {
    rate: u64,
    phases: u64,
    half: usize,
    row_len: usize,
    rows: Vec<[f32; LANES]>,
}

impl Filter {
    fn new(rate: u32) -> Self {
        let (rate, target) = (u64::from(rate), u64::from(SOUND_RATE));
        let (mut common, mut rest) = (rate, target);
        while rest != 0 {
            (common, rest) = (rest, common % rest);
        }
        let phases = (target / common).min(MAX_PHASES);
        let scale = (target as f64 / rate as f64).min(1.) * CUTOFF;
        let half = ((REACH / scale).ceil() as usize).next_multiple_of(LANES / 2);
        let span = half * 2;
        let row_len = span / LANES;
        let mut weights = Vec::with_capacity(span);
        let mut rows = Vec::with_capacity((phases as usize + 1) * row_len);
        for phase in 0..=phases {
            let first = 1. - half as f64 - phase as f64 / phases as f64;
            weights.clear();
            let mut sum = 0.;
            for tap in 0..span {
                let weight = kernel((first + tap as f64) * scale);
                sum += weight;
                weights.push(weight);
            }
            rows.extend(weights.as_chunks::<LANES>().0.iter().map(|lanes| lanes.map(|weight| (weight / sum) as f32)));
        }
        Self { rate, phases, half, row_len, rows }
    }

    fn row(&self, phase: usize) -> &[[f32; LANES]] {
        let start = phase * self.row_len;
        &self.rows[start..start + self.row_len]
    }

    fn cached(rate: u32) -> Arc<Self> {
        if let Ok(mut cache) = FILTERS.lock()
            && let Some(pos) = cache.iter().position(|(cached_rate, _)| *cached_rate == rate)
        {
            let entry = cache.remove(pos);
            let filter = Arc::clone(&entry.1);
            cache.push(entry);
            return filter;
        }
        let built = Arc::new(Self::new(rate));
        if (built.phases as usize + 1) * built.half * 2 > MAX_CACHED_TAPS {
            return built;
        }
        if let Ok(mut cache) = FILTERS.lock() {
            if let Some(pos) = cache.iter().position(|(cached_rate, _)| *cached_rate == rate) {
                let entry = cache.remove(pos);
                let filter = Arc::clone(&entry.1);
                cache.push(entry);
                return filter;
            }
            if cache.len() >= MAX_CACHED_FILTERS {
                cache.remove(0);
            }
            cache.push((rate, Arc::clone(&built)));
        }
        built
    }

    fn place(&self, index: usize) -> (usize, usize, f32) {
        let target = u64::from(SOUND_RATE);
        let place = index as u64 * self.rate;
        let phase = place % target * self.phases;
        ((place / target) as usize, (phase / target) as usize, (phase % target) as f32 / target as f32)
    }

    fn sum(&self, phase: usize, window: &[f32]) -> f32 {
        let mut sums = [0f32; LANES];
        for (weights, samples) in self.row(phase).iter().zip(window.as_chunks::<LANES>().0) {
            for lane in 0..LANES {
                sums[lane] += weights[lane] * samples[lane];
            }
        }
        sums.iter().sum()
    }

    fn value(&self, phase: usize, part: f32, window: &[f32]) -> f32 {
        let value = self.sum(phase, window);
        finite(if part == 0. { value } else { value + (self.sum(phase + 1, window) - value) * part })
    }
}

struct Source<Sample> {
    frames: usize,
    channels: usize,
    sample: Sample,
}

impl<Sample: Fn(usize, usize) -> f32> Source<Sample> {
    fn fill(&self, filter: &Filter, start: usize, stereo: &mut [[f32; 2]]) {
        let mut windows = vec![Vec::new(); self.channels];
        for (block, out) in stereo.chunks_mut(BLOCK).enumerate() {
            let start = start + block * BLOCK;
            let (first, last) = (filter.place(start).0, filter.place(start + out.len() - 1).0 + filter.half);
            for (channel, window) in windows.iter_mut().enumerate() {
                window.clear();
                window.extend((first + 1..=last + filter.half).map(|at| {
                    let frame = at.checked_sub(filter.half).filter(|frame| *frame < self.frames);
                    frame.map_or(0., |frame| (self.sample)(frame, channel))
                }));
            }
            for (index, pair) in out.iter_mut().enumerate() {
                let (from, phase, part) = filter.place(start + index);
                let side = |channel: usize| filter.value(phase, part, &windows[channel][from - first..][..filter.half * 2]);
                let left = side(0);
                *pair = [left, if self.channels > 1 { side(1) } else { left }];
            }
        }
    }
}

pub(crate) fn resample(rate: u32, frames: usize, channels: usize, count: usize, sample: impl Fn(usize, usize) -> f32 + Sync) -> Vec<f32> {
    let (filter, source) = (Filter::cached(rate), Source { frames, channels, sample });
    let mut stereo = vec![[0.; 2]; count];
    let threads = thread::available_parallelism().map_or(1, usize::from).min(MAX_THREADS);
    let share = count.div_ceil(threads).max(SHORTEST_SHARE);
    let shares = Mutex::new(stereo.chunks_mut(share).enumerate());
    let work = || {
        loop {
            let next = shares.lock().ok().and_then(|mut shares| shares.next());
            let Some((at, part)) = next else { break };
            source.fill(&filter, at * share, part);
        }
    };
    thread::scope(|scope| {
        for _ in 1..count.div_ceil(share) {
            if thread::Builder::new().spawn_scoped(scope, work).is_err() {
                break;
            }
        }
        work();
    });
    stereo.into_flattened()
}

#[cfg(test)]
mod tests {
    use super::*;

    const EDGE: usize = 4800;

    fn tone(rate: u32, pitch: f64, seconds: f64) -> Vec<f32> {
        let frames = (f64::from(rate) * seconds) as usize;
        let count = (frames as u64 * u64::from(SOUND_RATE)).div_ceil(u64::from(rate)) as usize;
        let wave = |at: usize, _| ((at as f64 * pitch * 2. * PI / f64::from(rate)).sin() * 0.5) as f32;
        resample(rate, frames, 1, count, wave).into_iter().step_by(2).collect()
    }

    fn error(samples: &[f32], pitch: f64) -> f64 {
        let wanted = |at: usize| (at as f64 * pitch * 2. * PI / f64::from(SOUND_RATE)).sin() * 0.5;
        let inner = EDGE..samples.len() - EDGE;
        let power: f64 = inner.clone().map(|at| (f64::from(samples[at]) - wanted(at)).powi(2)).sum();
        10. * (power / inner.len() as f64 / 0.125).log10()
    }

    fn level(samples: &[f32]) -> f64 {
        let inner = &samples[EDGE..samples.len() - EDGE];
        let power: f64 = inner.iter().map(|sample| f64::from(*sample).powi(2)).sum();
        10. * (power / inner.len() as f64 / 0.125).log10()
    }

    #[test]
    fn tones_keep_their_level_and_phase_at_every_rate() {
        for rate in [8000, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 44_101, 47_999, 48_001, 64_000, 88_200, 96_000, 176_400, 192_000, 383_999, 384_000] {
            let top = 0.907 * f64::from(rate.min(SOUND_RATE)) / 2.;
            for share in [0.01, 0.25, 0.5, 0.75, 1.] {
                let error = error(&tone(rate, top * share, 0.6), top * share);
                println!("{rate} Hz, tone {:.0} Hz: error {error:.1} dB", top * share);
                assert!(error < -100., "{rate} {share} {error}");
            }
        }
    }

    #[test]
    fn tones_above_the_new_limit_are_removed() {
        for (rate, pitch) in [(96_000, 24_100.), (96_000, 30_000.), (96_000, 47_000.), (88_200, 30_000.), (192_000, 24_100.), (383_999, 144_100.)] {
            let level = level(&tone(rate, pitch, 0.6));
            println!("{rate} Hz, tone {pitch} Hz: level {level:.1} dB");
            assert!(level < -100., "{rate} {pitch} {level}");
        }
    }

    #[test]
    fn tones_close_to_the_limit_get_no_mirror_tone() {
        for (rate, pitch) in [(8000, 3990.), (22_050, 10_900.), (44_100, 21_900.), (44_101, 21_900.), (96_000, 23_900.)] {
            let samples = tone(rate, pitch, 0.6);
            let inner = &samples[EDGE..samples.len() - EDGE];
            let (mut wave, mut total) = ([0.; 2], 0.);
            for (at, sample) in inner.iter().enumerate() {
                let (sine, cosine) = (at as f64 * pitch * 2. * PI / f64::from(SOUND_RATE)).sin_cos();
                wave[0] += f64::from(*sample) * sine;
                wave[1] += f64::from(*sample) * cosine;
                total += f64::from(*sample).powi(2);
            }
            let rest = total - (wave[0].powi(2) + wave[1].powi(2)) * 2. / inner.len() as f64;
            let rest = 10. * (rest.max(1e-20) / inner.len() as f64 / 0.125).log10();
            println!("{rate} Hz, tone {pitch} Hz: rest {rest:.1} dB");
            assert!(rest < -100., "{rate} {pitch} {rest}");
        }
    }

    #[test]
    fn long_sounds_do_not_drift() {
        let error = error(&tone(44_100, 10_000., 170.), 10_000.);
        assert!(error < -100., "{error}");
    }

    #[test]
    fn a_constant_stays_constant() {
        for rate in [22_050, 44_100, 44_101, 96_000] {
            let count = SOUND_RATE as usize;
            let samples = resample(rate, rate as usize, 2, count, |_, side| [0.5, -0.25][side]);
            assert_eq!(samples.len(), count * 2);
            for pair in samples[400..samples.len() - 400].as_chunks::<2>().0 {
                assert!((pair[0] - 0.5).abs() < 1e-6 && (pair[1] + 0.25).abs() < 1e-6, "{rate} {pair:?}");
            }
        }
    }

    #[test]
    fn blocks_join_without_a_seam() {
        let noise = |at: usize, _| ((at as u32).wrapping_mul(0x9e37_79b1) >> 16) as f32 / 65_536. - 0.5;
        for rate in [8000, 11_025, 44_100, 44_101, 96_000] {
            let frames = rate as usize / 10;
            let count = (frames as u64 * u64::from(SOUND_RATE)).div_ceil(u64::from(rate)) as usize;
            let filter = Filter::new(rate);
            let samples = resample(rate, frames, 1, count, noise);
            for index in (0..count).step_by(7).chain([BLOCK - 1, BLOCK, count - 1]) {
                let (from, phase, part) = filter.place(index);
                let window: Vec<f32> = (0..filter.half * 2)
                    .map(|tap| (from + tap + 1).checked_sub(filter.half).filter(|at| *at < frames).map_or(0., |at| noise(at, 0)))
                    .collect();
                assert_eq!(samples[index * 2], filter.value(phase, part, &window), "{rate} {index}");
            }
        }
    }

    #[test]
    fn a_long_sound_is_the_same_in_shares_and_in_one_piece() {
        let noise = |at: usize, side: usize| ((at as u32 + side as u32 * 7).wrapping_mul(0x9e37_79b1) >> 16) as f32 / 65_536. - 0.5;
        for rate in [44_100, 44_101] {
            let count = SHORTEST_SHARE * 3 + 77;
            let frames = (count as u64 * u64::from(rate) / u64::from(SOUND_RATE)) as usize;
            let (filter, source) = (Filter::new(rate), Source { frames, channels: 2, sample: noise });
            let (mut whole, mut shares) = (vec![[0.; 2]; count], vec![[0.; 2]; count]);
            source.fill(&filter, 0, &mut whole);
            for (at, part) in shares.chunks_mut(SHORTEST_SHARE - 5).enumerate() {
                source.fill(&filter, at * (SHORTEST_SHARE - 5), part);
            }
            assert!(shares == whole, "{rate}");
            assert!(resample(rate, frames, 2, count, noise) == whole.into_flattened(), "{rate}");
        }
    }

    #[test]
    fn the_loudest_floats_stay_finite() {
        let samples = resample(44_100, 1000, 1, 1089, |at, _| if at % 3 == 0 { f32::MIN } else { f32::MAX });
        assert!(samples.iter().all(|sample| sample.is_finite()));
    }

    #[test]
    fn filter_cache_reuses_rates_and_stays_bounded() {
        for rate in [44_100, 44_101] {
            let filter = Filter::cached(rate);
            assert!(Arc::ptr_eq(&filter, &Filter::cached(rate)));
        }
        for offset in 0..(MAX_CACHED_FILTERS as u32 + 4) {
            let _ = Filter::cached(16_000 + offset * 100);
        }
        assert!(FILTERS.lock().unwrap().len() <= MAX_CACHED_FILTERS);
        assert!(!Arc::ptr_eq(&Filter::cached(383_999), &Filter::cached(383_999)));
    }
}
