use super::{MAX_FRAMES, MAX_OUTPUT, Size, premultiply};

type Word = [u8; 4];
type Palette = [Word; COLORS];

const KEEP: u32 = 0;
const FILL: u32 = 1;
const COPY: u32 = 2;
const CLEAR: [Word; 16] = [[0; 4]; 16];
const COLORS: usize = 256;
const SLOTS: usize = 4 * COLORS;
const TAKEN: u64 = 1 << 32;
const SHORT_RUN: usize = 12;
const PLACES: [u32; 16] = {
    let mut places = [1; 16];
    let mut at = 1;
    while at < 16 {
        places[at] = places[at - 1] * 2;
        at += 1;
    }
    places
};

fn head(kind: u32, count: usize) -> Word {
    ((count as u32) << 2 | kind).to_le_bytes()
}

fn mark(left: &[Word; 16], right: &[Word; 16]) -> u64 {
    let mut marks = 0;
    for ((&left, &right), place) in left.iter().zip(right).zip(PLACES) {
        let same = u32::from_ne_bytes(left) == u32::from_ne_bytes(right);
        marks |= if same { place } else { 0 };
    }
    marks.into()
}

fn equal(left: &[Word], right: Option<&[Word]>) -> Vec<u64> {
    let mut marks = vec![0; left.len() / 64 + 2];
    let ends = right.map_or(left.len(), |right| right.len().min(left.len()));
    for (at, block) in left[..ends].as_chunks().0.iter().enumerate() {
        let other = match right {
            Some(right) => right[at * 16..].first_chunk().unwrap_or(&CLEAR),
            None => &CLEAR,
        };
        marks[at / 4] |= mark(block, other) << (at % 4 * 16);
    }
    for at in ends / 16 * 16..ends {
        let same = left[at] == right.map_or([0; 4], |right| right[at]);
        marks[at / 64] |= u64::from(same) << (at % 64);
    }
    marks
}

fn repeats(frame: &[Word]) -> Vec<u64> {
    equal(frame, Some(frame.get(1..).unwrap_or_default()))
}

fn length(marks: &[u64], at: usize) -> usize {
    let (mut word, shift) = (at / 64, at % 64);
    let mut count = (!(marks[word] >> shift)).trailing_zeros() as usize;
    if count < 64 - shift {
        return count;
    }
    count = 64 - shift;
    loop {
        word += 1;
        let more = marks[word].trailing_ones() as usize;
        count += more;
        if more < 64 {
            return count;
        }
    }
}

struct Runs<'a> {
    kept: Vec<u64>,
    filled: &'a [u64],
}

impl Runs<'_> {
    fn next(&self, at: usize, end: usize) -> Option<(u32, usize, usize)> {
        let pairs =
            |marks: &[u64], word: usize| marks[word] & (marks[word] >> 1 | marks[word + 1] << 63);
        let mut skipped = u64::MAX << (at % 64);
        for word in at / 64..end.div_ceil(64) {
            let kept = pairs(&self.kept, word) & skipped;
            let found = kept | pairs(self.filled, word) & skipped;
            skipped = u64::MAX;
            if found == 0 {
                continue;
            }
            let bit = found.trailing_zeros();
            let at = word * 64 + bit as usize;
            return (at < end).then(|| {
                if kept >> bit & 1 == 1 {
                    (KEEP, at, length(&self.kept, at))
                } else {
                    (FILL, at, length(self.filled, at) + 1)
                }
            });
        }
        None
    }
}

fn pack(
    frame: &[Word],
    filled: &[u64],
    before: Option<&[Word]>,
    limit: usize,
) -> Option<(Box<[Word]>, bool)> {
    let runs = Runs {
        kept: equal(frame, before),
        filled,
    };
    let mut packed = Vec::new();
    let mut has_keep = false;
    let mut copied = 0;
    loop {
        let end = frame.len().min(copied + limit.saturating_sub(packed.len()));
        let Some((kind, at, count)) = runs.next(copied, end) else {
            break;
        };
        has_keep |= kind == KEEP;
        if copied < at {
            packed.push(head(COPY, at - copied));
            packed.extend_from_slice(&frame[copied..at]);
        }
        packed.push(head(kind, count));
        if kind == FILL {
            packed.push(frame[at]);
        }
        copied = at + count;
    }
    let tail = frame.len() - copied;
    if packed.len() + tail + tail.min(1) > limit {
        if before.is_some() {
            return None;
        }
        packed.clear();
        has_keep = false;
        copied = 0;
    }
    let tail = &frame[copied..];
    if !tail.is_empty() {
        packed.push(head(COPY, tail.len()));
        packed.extend_from_slice(tail);
    }
    Some((packed.into_boxed_slice(), has_keep))
}

struct Numbers {
    slots: Box<[u64; SLOTS]>,
    count: usize,
}

impl Numbers {
    fn new() -> Self {
        Self {
            slots: Box::new([0; SLOTS]),
            count: 0,
        }
    }

    fn number(&mut self, color: Word, palette: &mut Palette) -> Option<u8> {
        let word = u32::from_ne_bytes(color);
        let known = TAKEN | u64::from(word);
        let mut at = word.wrapping_mul(0x9e37_79b1) as usize >> 22;
        loop {
            let slot = &mut self.slots[at % SLOTS];
            if *slot & (2 * TAKEN - 1) == known {
                return Some((*slot >> 40) as u8);
            }
            if *slot == 0 {
                let number = u8::try_from(self.count).ok()?;
                palette[self.count] = color;
                *slot = u64::from(number) << 40 | known;
                self.count += 1;
                return Some(number);
            }
            at += 1;
        }
    }

    fn copy(&mut self, pixels: &[Word], palette: &mut Palette, out: &mut Vec<Word>) -> Option<()> {
        if !pixels.is_empty() {
            out.push(head(COPY, pixels.len()));
        }
        for colors in pixels.chunks(4) {
            let mut numbers = [0; 4];
            for (number, &color) in numbers.iter_mut().zip(colors) {
                *number = self.number(color, palette)?;
            }
            out.push(numbers);
        }
        Some(())
    }

    fn shorten(
        &mut self,
        mut packed: &[Word],
        frame: &[Word],
        palette: &mut Palette,
    ) -> Option<Box<[Word]>> {
        let most = packed.len();
        let mut short = Vec::new();
        let (mut copied, mut at) = (0, 0);
        while let [head, rest @ ..] = packed {
            let head = u32::from_le_bytes(*head);
            let (kind, count) = (head & 3, (head >> 2) as usize);
            let used = match kind {
                KEEP => 0,
                FILL => 1,
                _ => count,
            };
            if kind != COPY && count >= SHORT_RUN {
                self.copy(&frame[copied..at], palette, &mut short)?;
                short.push(head.to_le_bytes());
                short.extend_from_slice(&rest[..used]);
                copied = at + count;
            }
            at += count;
            packed = &rest[used..];
        }
        self.copy(&frame[copied..], palette, &mut short)?;
        (short.len() < most).then(|| short.into_boxed_slice())
    }
}

fn unpack(mut packed: &[Word], palette: Option<&Palette>, mut out: &mut [Word]) {
    while let [head, rest @ ..] = packed {
        let head = u32::from_le_bytes(*head);
        let (run, tail) = out.split_at_mut((head >> 2) as usize);
        let used = match head & 3 {
            KEEP => 0,
            FILL => {
                run.fill(rest[0]);
                1
            }
            _ => {
                if let Some(palette) = palette {
                    let used = run.len().div_ceil(4);
                    for (pixel, &number) in run.iter_mut().zip(rest[..used].as_flattened()) {
                        *pixel = palette[usize::from(number)];
                    }
                    used
                } else {
                    run.copy_from_slice(&rest[..run.len()]);
                    run.len()
                }
            }
        };
        (packed, out) = (&rest[used..], tail);
    }
}

struct Packed {
    key: u16,
    needs_clear: bool,
    palette: Option<u16>,
    words: Box<[Word]>,
}

pub(super) struct Frames {
    pub(super) size: Size,
    packed: Vec<Packed>,
    palettes: Vec<Box<Palette>>,
    numbers: Option<Numbers>,
    last: Vec<u8>,
    spare: usize,
}

impl Frames {
    pub(super) fn new(size: Size) -> Self {
        Self {
            size,
            packed: Vec::new(),
            palettes: Vec::new(),
            numbers: None,
            last: Vec::new(),
            spare: 0,
        }
    }

    pub(super) fn len(&self) -> usize {
        self.packed.len()
    }

    pub(super) fn full(&self) -> bool {
        !self.fits(self.len() + 1)
    }

    pub(super) fn fits(&self, count: usize) -> bool {
        count <= MAX_FRAMES && count * self.size.bytes <= MAX_OUTPUT
    }

    pub(super) fn push(&mut self, frame: Vec<u8>) -> Option<Vec<u8>> {
        self.push_frame(frame, premultiply)
    }

    pub(super) fn push_premultiplied(&mut self, frame: Vec<u8>) -> Option<Vec<u8>> {
        self.push_frame(frame, |_| {})
    }

    fn push_frame(
        &mut self,
        mut frame: Vec<u8>,
        prepare: impl FnOnce(&mut [u8]),
    ) -> Option<Vec<u8>> {
        if self.full() || frame.len() != self.size.bytes {
            return None;
        }
        let index = u16::try_from(self.len()).ok()?;
        prepare(&mut frame);
        let words = frame.as_chunks().0;
        let filled = repeats(words);
        let change = self.packed.last().and_then(|last| {
            let whole = last.palette.is_none() && last.words.len() > words.len();
            let before = if whole {
                &last.words[1..]
            } else {
                self.last.as_chunks().0
            };
            let (words, has_keep) = pack(words, &filled, Some(before), self.spare)?;
            Some(Packed {
                key: if has_keep { last.key } else { index },
                needs_clear: false,
                palette: None,
                words,
            })
        });
        let mut packed = if let Some(change) = change {
            self.spare -= change.words.len();
            change
        } else {
            let (words, needs_clear) = pack(words, &filled, None, words.len())?;
            self.spare = words.len();
            Packed {
                key: index,
                needs_clear,
                palette: None,
                words,
            }
        };
        if let Some((palette, words)) = self.shorten(&packed.words, frame.as_chunks().0) {
            (packed.palette, packed.words) = (Some(palette), words);
        }
        let whole = packed.palette.is_none() && packed.words.len() > words.len();
        self.packed.push(packed);
        if whole {
            return Some(frame);
        }
        Some(std::mem::replace(&mut self.last, frame))
    }

    fn shorten(&mut self, packed: &[Word], frame: &[Word]) -> Option<(u16, Box<[Word]>)> {
        let place = u16::try_from(self.palettes.len()).ok()?;
        if let Some((numbers, palette)) = self.numbers.as_mut().zip(self.palettes.last_mut())
            && let Some(words) = numbers.shorten(packed, frame, palette)
        {
            return Some((place - 1, words));
        }
        let (mut numbers, mut palette) = (Numbers::new(), Box::new([[0; 4]; COLORS]));
        let words = numbers.shorten(packed, frame, &mut palette)?;
        if words.len() + COLORS >= packed.len() {
            return None;
        }
        self.numbers = Some(numbers);
        self.palettes.push(palette);
        Some((place, words))
    }

    pub(super) fn finish(mut self) -> Self {
        self.last = Vec::new();
        self.numbers = None;
        self
    }

    pub(super) fn render(&self, index: usize, out: &mut [u8]) {
        let frames = &self.packed[usize::from(self.packed[index].key)..=index];
        if frames[0].needs_clear {
            out.fill(0);
        }
        for packed in frames {
            let palette = packed.palette.map(|at| &*self.palettes[usize::from(at)]);
            unpack(&packed.words, palette, out.as_chunks_mut().0);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{Media, Source};

    const EDGE: usize = 64;

    fn clip(count: usize, pixel: impl Fn(usize, usize) -> Word) -> (Frames, Vec<Vec<u8>>) {
        let mut frames = Frames::new(Size::new(EDGE as u32, EDGE as u32).unwrap());
        let raw: Vec<Vec<u8>> = (0..count)
            .map(|frame| (0..EDGE * EDGE).flat_map(|at| pixel(frame, at)).collect())
            .collect();
        for frame in &raw {
            frames.push(frame.clone()).unwrap();
        }
        (frames.finish(), raw)
    }

    fn noise(seed: usize) -> Word {
        let mixed = (seed as u32 ^ 0x9e37).wrapping_mul(0x9e37_79b1);
        let [a, b, c, _] = (mixed ^ mixed >> 15)
            .wrapping_mul(0x85eb_ca77)
            .to_be_bytes();
        [a, b, c, 255]
    }

    fn held(frames: &Frames) -> usize {
        frames.last.capacity()
            + frames.palettes.len() * size_of::<Palette>()
            + frames
                .packed
                .iter()
                .map(|packed| packed.words.len() * 4)
                .sum::<usize>()
    }

    fn sticker(frame: usize, at: usize) -> Word {
        let (x, y) = (at % EDGE, at / EDGE);
        match x.abs_diff(20 + frame) + y.abs_diff(32) {
            0..16 => [200, 40, 40, 255],
            16 => [100, 20, 20, 128],
            _ => [0; 4],
        }
    }

    fn moving_part(frame: usize, at: usize) -> Word {
        let inside = (frame..frame + 6).contains(&(at % EDGE)) && at / EDGE < 6;
        noise(if inside { at + frame * EDGE * EDGE } else { at })
    }

    fn colors(count: usize, palette: usize) -> impl Fn(usize, usize) -> Word {
        move |frame, at| {
            let [low, high, ..] = noise(at + frame * EDGE * EDGE);
            let color = usize::from(u16::from_le_bytes([low, high])) % count;
            noise(1 << 24 | palette << 16 | if at < count { at } else { color })
        }
    }

    fn few_colors(frame: usize, at: usize) -> Word {
        colors(COLORS, 0)(frame, at)
    }

    fn new_colors_every_third_frame(frame: usize, at: usize) -> Word {
        colors(COLORS, frame / 3)(frame, at)
    }

    fn one_color_too_many_in_every_other_frame(frame: usize, at: usize) -> Word {
        colors(COLORS + frame % 2, 0)(frame, at)
    }

    #[test]
    fn replay_starts_at_the_last_frame_that_replaces_every_pixel() {
        let (a, b, c, clear) = (noise(1), noise(2), noise(3), [0; 4]);
        let raw = [
            [a, b, a, b, clear, clear, a, a, a, a, a, a],
            [a, b, a, b, clear, clear, a, a, a, a, a, b],
            [c; 12],
            [b, c, c, c, c, c, c, c, c, c, c, c],
        ];
        let mut frames = Frames::new(Size::new(12, 1).unwrap());
        for pixels in &raw {
            frames
                .push_premultiplied(pixels.as_flattened().to_vec())
                .unwrap();
        }
        let frames = frames.finish();
        assert!(frames.packed[0].needs_clear);
        assert_eq!(frames.packed[1].key, 0);
        assert!(!frames.packed[2].needs_clear);
        assert_eq!(frames.packed[3].key, 2);
        for index in [3, 1, 0, 2] {
            let mut out = [0xa5; 48];
            frames.render(index, &mut out);
            assert_eq!(out, raw[index].as_flattened());
        }
    }

    #[test]
    fn falling_back_to_a_whole_frame_discards_the_clear_requirement() {
        let pixels = [noise(1), [0; 4], [0; 4], noise(2)];
        let mut frames = Frames::new(Size::new(4, 1).unwrap());
        frames
            .push_premultiplied(pixels.as_flattened().to_vec())
            .unwrap();
        assert!(!frames.packed[0].needs_clear);
        let mut out = [0xa5; 16];
        frames.render(0, &mut out);
        assert_eq!(out, pixels.as_flattened());
    }

    #[test]
    fn every_frame_is_the_same_in_any_order_and_on_any_thread() {
        for pixel in [
            sticker,
            moving_part,
            few_colors,
            new_colors_every_third_frame,
            one_color_too_many_in_every_other_frame,
            |frame, at| noise(at + frame * EDGE * EDGE),
        ] {
            let (frames, mut raw) = clip(24, pixel);
            raw.iter_mut().for_each(|frame| premultiply(frame));
            let (frames, raw) = (&frames, &raw);
            std::thread::scope(|scope| {
                for step in [1, 5, 7, 23] {
                    scope.spawn(move || {
                        let mut out = vec![77; EDGE * EDGE * 4];
                        for index in (0..48).map(|turn| turn * step % 24) {
                            frames.render(index, &mut out);
                            assert!(out == raw[index], "frame {index}");
                        }
                    });
                }
            });
        }
    }

    fn runs_one_by_one(
        frame: &[Word],
        before: Option<&[Word]>,
        end: usize,
    ) -> Vec<(u32, usize, usize)> {
        let (mut runs, mut at) = (Vec::new(), 0);
        while at < end {
            let count =
                |same: &dyn Fn(usize) -> bool| (at..frame.len()).take_while(|&at| same(at)).count();
            let kept = count(&|at| frame[at] == before.map_or([0; 4], |before| before[at]));
            let filled = count(&|next| frame[next] == frame[at]);
            if kept > 1 {
                runs.push((KEEP, at, kept));
            } else if filled > 2 {
                runs.push((FILL, at, filled));
            } else {
                at += 1;
                continue;
            }
            at += kept.max(filled * usize::from(kept < 2));
        }
        runs
    }

    #[test]
    fn marks_give_the_same_runs_as_single_pixels() {
        let mut seed = 1;
        let mut random = |below: usize| {
            seed = noise_step(seed);
            (seed >> 16) % below
        };
        for round in 0..4_000 {
            let length = 1 + random(400);
            let (colors, change) = (1 + random(6), 1 + random(20));
            let mut picture = || -> Vec<Word> {
                let mut words = Vec::new();
                while words.len() < length {
                    let word = [random(colors) as u8; 4];
                    let run = if random(change) == 0 {
                        1 + random(40)
                    } else {
                        1
                    };
                    words.extend(std::iter::repeat_n(word, run.min(length - words.len())));
                }
                words
            };
            let (frame, mut before) = (picture(), picture());
            let shared = random(length + 1);
            before[..shared].copy_from_slice(&frame[..shared]);
            let end = if round % 2 == 0 {
                length
            } else {
                random(length + 1)
            };
            for before in [None, Some(&before[..])] {
                let filled = repeats(&frame);
                let found = Runs {
                    kept: equal(&frame, before),
                    filled: &filled,
                };
                let (mut runs, mut at) = (Vec::new(), 0);
                while let Some(run) = found.next(at, end) {
                    runs.push(run);
                    at = run.1 + run.2;
                }
                assert_eq!(
                    runs,
                    runs_one_by_one(&frame, before, end),
                    "{frame:?} {before:?} {end}"
                );
            }
        }
    }

    fn noise_step(seed: usize) -> usize {
        (seed * 1_103_515_245 + 12_345) & 0x7fff_ffff
    }

    #[test]
    fn flat_shapes_and_small_changes_take_a_fraction_and_noise_no_more_than_before() {
        let raw = 24 * EDGE * EDGE * 4;
        assert!(held(&clip(24, sticker).0) < raw / 8);
        assert!(held(&clip(24, moving_part).0) < raw / 8);
        assert!(held(&clip(24, |frame, at| noise(at + frame * EDGE * EDGE)).0) <= raw + 24 * 4);
    }

    #[test]
    fn frames_of_few_colors_take_a_byte_for_every_pixel() {
        let pixels = 24 * EDGE * EDGE;
        let palettes = |count| pixels + 24 * 4 + count * size_of::<Palette>();
        assert!(held(&clip(24, few_colors).0) <= palettes(1));
        assert!(held(&clip(24, new_colors_every_third_frame).0) <= palettes(8));
        let mixed = clip(24, one_color_too_many_in_every_other_frame).0;
        assert!(held(&mixed) <= pixels / 2 * 5 + 24 * 4 + size_of::<Palette>());
    }

    #[test]
    fn a_small_change_with_colors_of_its_own_gets_no_palette() {
        let frames = clip(90, |frame, at| noise(if at < 40 { at + frame * 4096 } else { at })).0;
        assert!(frames.palettes.is_empty());
        let words = frames.packed[1..].iter().map(|packed| packed.words.len());
        assert!(words.sum::<usize>() <= 89 * 42);
    }

    #[test]
    fn opened_clips_are_packed() {
        for file in ["sample.gif", "sample.webm", "sample.mp4"] {
            let data = std::fs::read(format!("fixtures/{file}")).unwrap();
            let media = Media::open(&data).unwrap();
            let Source::Frames(frames) = &media.source else {
                panic!("{file}")
            };
            assert!(
                held(frames) < media.starts.len() * media.size.bytes * 3 / 4,
                "{file}"
            );
        }
    }

    #[test]
    fn a_frame_replays_no_more_than_two_whole_frames() {
        let (frames, _) = clip(200, |frame, at| {
            noise(if at % 64 < 3 { at + frame * 4096 } else { at })
        });
        for (index, packed) in frames.packed.iter().enumerate() {
            let words: usize = frames.packed[usize::from(packed.key)..=index]
                .iter()
                .map(|packed| packed.words.len())
                .sum();
            assert!(words <= 2 * (EDGE * EDGE + 1), "frame {index}");
        }
    }

    #[test]
    fn the_size_and_count_limits_hold_for_packed_frames() {
        let size = Size::new(4096, 4096).unwrap();
        let mut frames = Frames::new(size);
        for _ in 0..MAX_OUTPUT / size.bytes {
            frames.push(vec![0; size.bytes]).unwrap();
        }
        assert!(frames.push(vec![0; size.bytes]).is_none());
        let mut frames = Frames::new(Size::new(1, 1).unwrap());
        assert!(frames.push(vec![0; 3]).is_none());
        for _ in 0..MAX_FRAMES {
            frames.push(vec![0; 4]).unwrap();
        }
        assert!(frames.push(vec![0; 4]).is_none());
    }
}
