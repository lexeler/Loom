use std::f64::consts::PI;

const PHASES: usize = 256;
const CROSSINGS: f64 = 16.;

pub(super) struct Filter {
    from: u32,
    to: u32,
    reach: usize,
    rows: Vec<f32>,
}

fn weight(distance: f64, pitch: f64, reach: f64) -> f64 {
    let place = (distance / reach).clamp(-1., 1.);
    let window = 0.42 + 0.5 * (PI * place).cos() + 0.08 * (2. * PI * place).cos();
    let angle = PI * distance * pitch;
    if angle.abs() < 1e-9 { window } else { window * angle.sin() / angle }
}

impl Filter {
    pub(super) fn new(from: u32, to: u32) -> Self {
        let pitch = (f64::from(to) / f64::from(from)).min(1.);
        let reach = (CROSSINGS / pitch).ceil();
        let taps = 2 * reach as usize;
        let mut rows = Vec::with_capacity((PHASES + 1) * taps);
        for phase in 0..=PHASES {
            let start = 1. - reach - phase as f64 / PHASES as f64;
            let row: Vec<_> = (0..taps).map(|tap| weight(start + tap as f64, pitch, reach)).collect();
            let sum: f64 = row.iter().sum();
            rows.extend(row.iter().map(|weight| (weight / sum) as f32));
        }
        Self { from, to, reach: reach as usize, rows }
    }

    pub(super) fn converts(&self, from: u32, to: u32) -> bool {
        (self.from, self.to) == (from, to)
    }

    pub(super) fn read(&self, frames: &[[f32; 2]], count: usize, place: f64) -> [f32; 2] {
        let (at, taps) = (place as usize, 2 * self.reach);
        let phase = place.fract() * PHASES as f64;
        let (row, part) = (phase as usize, phase.fract() as f32);
        let (near, far) = self.rows[row * taps..(row + 2) * taps].split_at(taps);
        let first = (at + 1).saturating_sub(self.reach);
        let skipped = first + self.reach - at - 1;
        let heard = count.min(at + 1 + self.reach).saturating_sub(first);
        let start = first.checked_rem(frames.len()).unwrap_or(0);
        let weights = near[skipped..].iter().zip(&far[skipped..]).map(|(near, far)| near + (far - near) * part);
        match frames.get(start..start + heard) {
            Some(round) => weigh(round.iter(), weights),
            None => weigh(frames.iter().cycle().skip(start).take(heard), weights),
        }
    }
}

fn weigh<'a>(frames: impl Iterator<Item = &'a [f32; 2]>, weights: impl Iterator<Item = f32>) -> [f32; 2] {
    let mut sides = [0.; 2];
    for (frame, weight) in frames.zip(weights) {
        sides[0] += frame[0] * weight;
        sides[1] += frame[1] * weight;
    }
    sides
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tone(pitch: f64, rate: u32, count: usize) -> Vec<[f32; 2]> {
        (0..count).map(|at| [(2. * PI * pitch * at as f64 / f64::from(rate)).sin() as f32; 2]).collect()
    }

    fn converted(frames: &[[f32; 2]], from: u32, to: u32) -> Vec<f32> {
        let (filter, step) = (Filter::new(from, to), f64::from(from) / f64::from(to));
        let count = (frames.len() as f64 / step) as usize;
        (0..count).map(|at| filter.read(frames, frames.len(), at as f64 * step)[0]).collect()
    }

    fn error(pitch: f64, from: u32, to: u32) -> f64 {
        let made = converted(&tone(pitch, from, from as usize / 10), from, to);
        let edge = made.len() / 5;
        let wanted = tone(pitch, to, made.len());
        let wrong = made.iter().zip(&wanted).skip(edge).take(made.len() - 2 * edge).map(|(made, wanted)| f64::from((made - wanted[0]).abs()));
        20. * wrong.fold(0., f64::max).log10()
    }

    #[test]
    fn tones_keep_their_level_and_shape_at_other_rates() {
        for (pitch, from, to) in [
            (1_000., 44_100, 48_000),
            (10_000., 44_100, 48_000),
            (15_000., 44_100, 48_000),
            (15_000., 48_000, 44_100),
            (4_000., 11_025, 48_000),
            (15_000., 96_000, 48_000),
            (15_000., 48_000, 192_000),
        ] {
            let error = error(pitch, from, to);
            println!("{pitch} Hz, {from} to {to}: {error:.1} dB");
            assert!(error < -65., "{pitch} Hz, {from} to {to}: {error:.1} dB");
        }
    }

    #[test]
    fn tones_that_the_device_cannot_play_are_left_out() {
        let made = converted(&tone(20_000., 48_000, 4_800), 48_000, 16_000);
        assert!(made[200..1_400].iter().all(|sample| sample.abs() < 1e-3));
    }

    #[test]
    fn silence_and_a_steady_level_stay_exact_at_every_place() {
        let filter = Filter::new(44_100, 48_000);
        for at in 0..1_000 {
            let place = 40. + f64::from(at) * 0.011;
            let [left, right] = filter.read(&[[0.5, -0.25]; 100], 100, place);
            assert!((left - 0.5).abs() < 1e-6 && (right + 0.25).abs() < 1e-6);
            assert_eq!(filter.read(&[[0.; 2]; 100], 100, place), [0.; 2]);
        }
    }

    #[test]
    fn a_repeated_tone_goes_on_without_a_seam() {
        let (round, whole) = (tone(1_000., 44_100, 441), tone(1_000., 44_100, 1_323));
        for (from, to) in [(44_100, 48_000), (44_100, 22_050)] {
            let (filter, step) = (Filter::new(from, to), f64::from(from) / f64::from(to));
            for at in 0..(1_323. / step) as usize {
                let place = at as f64 * step;
                let (made, wanted) = (filter.read(&round, 1_323, place)[0], filter.read(&whole, 1_323, place)[0]);
                assert!((made - wanted).abs() < 1e-5, "{from} to {to}, {place}: {made} {wanted}");
            }
        }
        let filter = Filter::new(192_000, 8_000);
        assert!((filter.read(&[[0.5; 2]], usize::MAX, 1e9)[0] - 0.5).abs() < 1e-5);
    }

    #[test]
    fn places_at_and_after_the_ends_are_read_safely() {
        for (from, to) in [(44_100, 48_000), (192_000, 8_000), (8_000, 384_000)] {
            let filter = Filter::new(from, to);
            for frames in [&[][..], &[[1.; 2]], &[[1.; 2]; 40]] {
                for place in [0., 0.999_999_999, 1., 15.5, 39.9, 40., 1e6] {
                    assert!(filter.read(frames, frames.len(), place).iter().all(|side| side.abs() < 1.5));
                }
            }
        }
    }
}
