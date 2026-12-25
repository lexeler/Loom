use super::{MAX_FRAMES, MAX_OUTPUT, Size, premultiply};

type Word = [u8; 4];

const KEEP: u32 = 0;
const FILL: u32 = 1;
const COPY: u32 = 2;
const CLEAR: [Word; 64] = [[0; 4]; 64];

fn head(kind: u32, count: usize) -> Word {
    ((count as u32) << 2 | kind).to_le_bytes()
}

fn mark(left: &[Word; 16], right: &[Word; 16]) -> u64 {
    let mut marks = 0u32;
    for i in 0..16 {
        marks |= u32::from(u32::from_ne_bytes(left[i]) == u32::from_ne_bytes(right[i])) << i;
    }
    marks.into()
}

fn mark_zero(left: &[Word; 16]) -> u64 {
    let mut marks = 0u32;
    for (i, &word) in left.iter().enumerate() {
        marks |= u32::from(u32::from_ne_bytes(word) == 0) << i;
    }
    marks.into()
}

fn block_marks(left: &[Word; 64], right: &[Word; 64]) -> u64 {
    if left == right {
        return u64::MAX;
    }
    let left = left.as_chunks::<16>().0;
    let right = right.as_chunks::<16>().0;
    (mark(&left[3], &right[3]) << 48)
        | (mark(&left[2], &right[2]) << 32)
        | (mark(&left[1], &right[1]) << 16)
        | mark(&left[0], &right[0])
}

fn block_zero_marks(left: &[Word; 64]) -> u64 {
    if left == &CLEAR {
        return u64::MAX;
    }
    let left = left.as_chunks::<16>().0;
    (mark_zero(&left[3]) << 48)
        | (mark_zero(&left[2]) << 32)
        | (mark_zero(&left[1]) << 16)
        | mark_zero(&left[0])
}

fn equal_into(left: &[Word], right: Option<&[Word]>, marks: &mut Vec<u64>) {
    marks.clear();
    let len = left.len() / 64 + 2;
    marks.resize(len, 0);
    if let Some(right) = right {
        let ends = right.len().min(left.len());
        let (blocks, rest) = left[..ends].as_chunks::<64>();
        let (other_blocks, _) = right[..ends].as_chunks::<64>();
        for ((slot, block), other) in marks.iter_mut().zip(blocks).zip(other_blocks) {
            *slot = block_marks(block, other);
        }
        let base = ends - rest.len();
        for at in base..ends {
            let same = u32::from_ne_bytes(left[at]) == u32::from_ne_bytes(right[at]);
            marks[at / 64] |= u64::from(same) << (at % 64);
        }
    } else {
        let ends = left.len();
        let (blocks, rest) = left.as_chunks::<64>();
        for (slot, block) in marks.iter_mut().zip(blocks) {
            *slot = block_zero_marks(block);
        }
        let base = ends - rest.len();
        for at in base..ends {
            let same = u32::from_ne_bytes(left[at]) == 0;
            marks[at / 64] |= u64::from(same) << (at % 64);
        }
    }
}

fn repeats_into(frame: &[Word], marks: &mut Vec<u64>) {
    equal_into(frame, Some(frame.get(1..).unwrap_or_default()), marks);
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
    kept: &'a [u64],
    filled: &'a [u64],
}

impl Runs<'_> {
    fn next(&self, at: usize, end: usize) -> Option<(u32, usize, usize)> {
        let pairs =
            |marks: &[u64], word: usize| marks[word] & (marks[word] >> 1 | marks[word + 1] << 63);
        let mut skipped = u64::MAX << (at % 64);
        for word in at / 64..end.div_ceil(64) {
            let kept = pairs(self.kept, word) & skipped;
            let found = kept | pairs(self.filled, word) & skipped;
            skipped = u64::MAX;
            if found == 0 {
                continue;
            }
            let bit = found.trailing_zeros();
            let at = word * 64 + bit as usize;
            return (at < end).then(|| {
                if kept >> bit & 1 == 1 {
                    (KEEP, at, length(self.kept, at))
                } else {
                    (FILL, at, length(self.filled, at) + 1)
                }
            });
        }
        None
    }
}

fn pack<const BAND: bool>(
    frame: &[Word],
    filled: &[u64],
    kept: &mut Vec<u64>,
    packed: &mut Vec<Word>,
    before: Option<&[Word]>,
    limit: usize,
    [prefix, mut suffix]: [usize; 2],
) -> Option<(Box<[Word]>, bool)> {
    equal_into(frame, before, kept);
    let runs = Runs { kept, filled };
    packed.clear();
    let mut has_keep = false;
    let mut copied = 0;
    if BAND && prefix != 0 && runs.kept[0].trailing_ones() < 2 {
        return None;
    }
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
        copied = at + count;
        let mut emit = count;
        if BAND && kind == KEEP {
            if at == 0 {
                emit += prefix;
            }
            if copied == frame.len() {
                emit += suffix;
                suffix = 0;
            }
        }
        packed.push(head(kind, emit));
        if kind == FILL {
            packed.push(frame[at]);
        }
    }
    if BAND && suffix != 0 {
        return None;
    }
    let tail = frame.len() - copied;
    if packed.len() + tail + tail.min(1) > limit {
        if before.is_some() {
            return None;
        }
        let mut out = Vec::with_capacity(frame.len() + usize::from(!frame.is_empty()));
        if !frame.is_empty() {
            out.push(head(COPY, frame.len()));
            out.extend_from_slice(frame);
        }
        return Some((out.into_boxed_slice(), false));
    }
    let tail = &frame[copied..];
    if !tail.is_empty() {
        packed.push(head(COPY, tail.len()));
        packed.extend_from_slice(tail);
    }
    Some((packed.as_slice().into(), has_keep))
}

fn unpack(mut packed: &[Word], mut out: &mut [Word]) {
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
                run.copy_from_slice(&rest[..run.len()]);
                run.len()
            }
        };
        (packed, out) = (&rest[used..], tail);
    }
}

pub(super) struct Alone {
    needs_clear: bool,
    words: Box<[Word]>,
}

impl Alone {
    pub(super) fn new(frame: &[u8]) -> Option<Self> {
        let frame = frame.as_chunks().0;
        let (mut filled, mut kept, mut scratch) = (Vec::new(), Vec::new(), Vec::new());
        repeats_into(frame, &mut filled);
        let (words, needs_clear) = pack::<false>(
            frame,
            &filled,
            &mut kept,
            &mut scratch,
            None,
            frame.len(),
            [0; 2],
        )?;
        Some(Self { needs_clear, words })
    }

    pub(super) fn most_bytes(frame: usize) -> usize {
        frame + size_of::<Word>()
    }

    pub(super) fn bytes(&self) -> usize {
        size_of_val(&*self.words)
    }

    pub(super) fn render(&self, out: &mut [u8]) {
        if self.needs_clear {
            out.fill(0);
        }
        unpack(&self.words, out.as_chunks_mut().0);
    }
}

struct Packed {
    key: u16,
    needs_clear: bool,
    words: Box<[Word]>,
}

pub(super) struct Frames {
    pub(super) size: Size,
    packed: Vec<Packed>,
    last: Vec<u8>,
    filled: Vec<u64>,
    kept: Vec<u64>,
    scratch: Vec<Word>,
    spare: usize,
}

impl Frames {
    pub(super) fn new(size: Size) -> Self {
        Self {
            size,
            packed: Vec::new(),
            last: Vec::new(),
            filled: Vec::new(),
            kept: Vec::new(),
            scratch: Vec::new(),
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

    pub(super) fn push_premultiplied_slice(&mut self, frame: &[u8], keep_last: bool) -> Option<()> {
        if self.full() || frame.len() != self.size.bytes {
            return None;
        }
        let index = u16::try_from(self.len()).ok()?;
        let words = frame.as_chunks().0;
        let packed = self.pack_next(words, index)?;
        let whole = packed.words.len() > words.len();
        self.packed.push(packed);
        if keep_last && !whole {
            self.last.clear();
            self.last.extend_from_slice(frame);
        }
        Some(())
    }

    pub(super) fn can_push_band(&self, count: usize) -> bool {
        let pixels = self.size.bytes / 4;
        count < pixels
            && count > 0
            && count <= self.spare
            && !self.full()
            && self.packed.last().is_some_and(|p| p.words.len() <= pixels)
    }

    pub(super) fn push_band(&mut self, frame: &[u8], band: std::ops::Range<usize>) -> bool {
        let Some(last) = self.packed.last() else {
            return false;
        };
        let pixels = self.size.bytes / 4;
        if !self.can_push_band(band.len()) || frame.len() != self.size.bytes || band.end > pixels {
            return false;
        }
        let padding = [band.start, pixels - band.end];
        let words = &frame.as_chunks::<4>().0[band.clone()];
        let before = &mut self.last.as_chunks_mut::<4>().0[band];
        repeats_into(words, &mut self.filled);
        let Some((packed, _)) = pack::<true>(
            words,
            &self.filled,
            &mut self.kept,
            &mut self.scratch,
            Some(before),
            self.spare,
            padding,
        ) else {
            return false;
        };
        self.spare -= packed.len();
        self.packed.push(Packed {
            key: last.key,
            needs_clear: false,
            words: packed,
        });
        before.copy_from_slice(words);
        true
    }

    fn pack_next(&mut self, words: &[Word], index: u16) -> Option<Packed> {
        repeats_into(words, &mut self.filled);
        let change = self.packed.last().and_then(|last| {
            let whole = last.words.len() > words.len();
            let before = if whole {
                &last.words[1..]
            } else {
                self.last.as_chunks().0
            };
            let (words, has_keep) = pack::<false>(
                words,
                &self.filled,
                &mut self.kept,
                &mut self.scratch,
                Some(before),
                self.spare,
                [0; 2],
            )?;
            Some(Packed {
                key: if has_keep { last.key } else { index },
                needs_clear: false,
                words,
            })
        });
        if let Some(change) = change {
            self.spare -= change.words.len();
            Some(change)
        } else {
            let (words, needs_clear) = pack::<false>(
                words,
                &self.filled,
                &mut self.kept,
                &mut self.scratch,
                None,
                words.len(),
                [0; 2],
            )?;
            self.spare = words.len();
            Some(Packed {
                key: index,
                needs_clear,
                words,
            })
        }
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
        let packed = self.pack_next(words, index)?;
        let whole = packed.words.len() > words.len();
        self.packed.push(packed);
        if whole {
            return Some(frame);
        }
        Some(std::mem::replace(&mut self.last, frame))
    }

    pub(super) fn finish(mut self) -> Self {
        self.last = Vec::new();
        self.filled = Vec::new();
        self.kept = Vec::new();
        self.scratch = Vec::new();
        self
    }

    pub(super) fn render(&self, index: usize, out: &mut [u8]) {
        if self.packed[usize::from(self.packed[index].key)].needs_clear {
            out.fill(0);
        }
        self.replay(index, out);
    }

    pub(super) fn take(&self, index: usize) -> Vec<u8> {
        let mut out = vec![0; self.size.bytes];
        self.replay(index, &mut out);
        out
    }

    fn replay(&self, index: usize, out: &mut [u8]) {
        for packed in &self.packed[usize::from(self.packed[index].key)..=index] {
            unpack(&packed.words, out.as_chunks_mut().0);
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

    #[test]
    fn a_band_preserves_the_packed_stream_and_the_replay_budget() {
        let size = Size::new(EDGE as u32, EDGE as u32).unwrap();
        let mut actual = Frames::new(size);
        let mut expected = Frames::new(size);
        let mut pixels: Vec<_> = (0..EDGE * EDGE).map(|at| noise(at / 4)).collect();
        let mut partial = 0;
        for index in 0..80 {
            let row = [0, 12, EDGE - 1, 27][index % 4];
            let start = row * EDGE;
            let end = start + EDGE;
            pixels[start..end].fill(noise(index));
            let band = start.saturating_sub(2)..(end + 2).min(pixels.len());
            let mut scratch = vec![[0xa5; 4]; pixels.len()];
            scratch[band.clone()].copy_from_slice(&pixels[band.clone()]);
            if actual.push_band(scratch.as_flattened(), band) {
                partial += 1;
            } else {
                actual
                    .push_premultiplied(pixels.as_flattened().to_vec())
                    .unwrap();
            }
            expected
                .push_premultiplied(pixels.as_flattened().to_vec())
                .unwrap();
            assert_eq!(actual.spare, expected.spare);
            assert_eq!(actual.packed[index].key, expected.packed[index].key);
            assert_eq!(actual.packed[index].words, expected.packed[index].words);
        }
        assert!(partial > 40);
    }

    #[test]
    fn a_fill_across_the_band_end_falls_back_without_spending_the_budget() {
        let mut frames = Frames::new(Size::new(32, 16).unwrap());
        let mut pixels: Vec<_> = (0..512).map(|at| noise(at / 4)).collect();
        frames
            .push_premultiplied(pixels.as_flattened().to_vec())
            .unwrap();
        let spare = frames.spare;
        let color = pixels[96];
        pixels[64..96].fill(color);
        assert!(spare > 36);
        assert!(!frames.push_band(pixels.as_flattened(), 62..98));
        assert_eq!(frames.len(), 1);
        assert_eq!(frames.spare, spare);
        frames
            .push_premultiplied(pixels.as_flattened().to_vec())
            .unwrap();
        let mut out = vec![0xa5; pixels.len() * 4];
        frames.render(1, &mut out);
        assert_eq!(out, pixels.as_flattened());
    }

    #[test]
    fn a_frame_on_its_own_covers_what_was_in_the_buffer() {
        let (a, b, clear) = (noise(1), noise(2), [0; 4]);
        for (pixels, words) in [
            ([clear; 12], 1),
            ([a; 12], 2),
            ([clear, clear, clear, a, a, a, a, b, a, b, clear, clear], 8),
            ([a, b, a, b, a, b, a, b, a, b, a, b], 13),
        ] {
            let frame = Alone::new(pixels.as_flattened()).unwrap();
            assert_eq!(frame.bytes(), words * 4);
            assert!(frame.bytes() <= Alone::most_bytes(48));
            let mut out = [7; 48];
            frame.render(&mut out);
            assert_eq!(out, pixels.as_flattened());
        }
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
        for pixel in [sticker, moving_part, |frame, at| {
            noise(at + frame * EDGE * EDGE)
        }] {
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
                            assert!(frames.take(index) == raw[index], "frame {index}");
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
                let (mut filled, mut kept) = (Vec::new(), Vec::new());
                repeats_into(&frame, &mut filled);
                equal_into(&frame, before, &mut kept);
                let found = Runs {
                    kept: &kept,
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
    fn opened_clips_are_packed() {
        for file in ["sample.gif", "sample.webm", "sample.mp4"] {
            let data = std::fs::read(format!("fixtures/{file}")).unwrap();
            let media = Media::open(&data).unwrap();
            media.take(f64::MAX, u32::MAX).unwrap();
            let held = match &media.source {
                Source::Frames(frames) => held(frames),
                Source::Gif(gif) => gif.kept(held),
                _ => panic!("{file}"),
            };
            assert!(
                held < media.starts.len() * media.size.bytes * 3 / 4,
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
