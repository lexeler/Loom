use super::{
    MAX_DURATION, Media, Size, Source, colors::Colors, frames::Frames, shown_for,
    still::widen_in_place, vp8::chunks,
};
use image::{ImageDecoder, codecs::webp};
use image_webp::WebPDecoder;
use std::{
    io::Cursor,
    panic::{AssertUnwindSafe, catch_unwind},
    sync::Mutex,
};

struct Film {
    size: Size,
    decoder: WebPDecoder<Cursor<Vec<u8>>>,
    colors: Option<Colors>,
    spare: Vec<u8>,
}

impl Film {
    fn new(data: &[u8]) -> Option<Self> {
        let mut header = webp::WebPDecoder::new(Cursor::new(data)).ok()?;
        if !header.has_animation() {
            return None;
        }
        let (width, height) = header.dimensions();
        let size = Size::new(width, height)?;
        let mut decoder = WebPDecoder::new(Cursor::new(data.to_vec())).ok()?;
        decoder.set_background_color([0; 4]).ok()?;
        Some(Self {
            size,
            decoder,
            colors: Colors::of::<4>(&mut header),
            spare: Vec::new(),
        })
    }

    fn read(&mut self) -> Option<(u64, Vec<u8>)> {
        let mut pixels = std::mem::take(&mut self.spare);
        pixels.resize(self.size.bytes, 0);
        let stored = &mut pixels[..self.decoder.output_buffer_size()?];
        let decode = AssertUnwindSafe(|| self.decoder.read_frame(stored));
        let milliseconds = catch_unwind(decode).ok()?.ok()?;
        if !self.decoder.has_alpha() {
            widen_in_place::<3>(pixels.as_chunks_mut().0);
        }
        if let Some(colors) = &self.colors {
            colors.apply::<4>(&mut pixels);
        }
        Some((shown_for(u64::from(milliseconds) * 1000), pixels))
    }

    fn read_all(&mut self) -> Option<Media> {
        let mut frames = Frames::new(self.size);
        let (mut starts, mut duration) = (Vec::new(), 0);
        while let Some((delay, pixels)) = self.read() {
            starts.push(duration);
            duration += delay;
            if duration > MAX_DURATION {
                return None;
            }
            self.spare = frames.push(pixels)?;
        }
        if starts.len() < 2 {
            return None;
        }
        Media::animation(starts, duration, frames)
    }
}

struct Player {
    film: Option<Film>,
    frames: Frames,
}

impl Player {
    fn reach(&mut self, index: usize) -> Option<usize> {
        while let Some(film) = &mut self.film
            && self.frames.len() <= index
        {
            let is_last = match film.read() {
                Some((_, pixels)) => {
                    film.spare = self.frames.push(pixels)?;
                    self.frames.len() == film.decoder.num_frames() as usize
                }
                None => true,
            };
            if is_last {
                let empty = Frames::new(film.size);
                self.film = None;
                self.frames = std::mem::replace(&mut self.frames, empty).finish();
            }
        }
        Some(index.min(self.frames.len().checked_sub(1)?))
    }
}

pub(super) struct Webp(Mutex<Player>);

impl Webp {
    pub(super) fn take(&self, index: usize) -> Option<Vec<u8>> {
        let mut player = self.0.lock().ok()?;
        let index = player.reach(index)?;
        Some(player.frames.take(index))
    }

    pub(super) fn render(&self, index: usize, out: &mut [u8]) -> Option<()> {
        let mut player = self.0.lock().ok()?;
        let index = player.reach(index)?;
        player.frames.render(index, out);
        Some(())
    }
}

fn delays(data: &[u8]) -> Option<Vec<u64>> {
    let frames = chunks(data)?.skip_while(|(name, _)| *name != b"ANMF");
    let frames = frames.map_while(|(name, frame)| {
        let &[low, middle, high] = frame.get(12..)?.first_chunk()?;
        let milliseconds = u32::from_le_bytes([low, middle, high, 0]);
        (name == b"ANMF" && frame.len().is_multiple_of(2))
            .then(|| shown_for(u64::from(milliseconds) * 1000))
    });
    Some(frames.collect())
}

pub(super) fn animation(data: &[u8]) -> Option<Media> {
    let mut film = Film::new(data)?;
    let count = film.decoder.num_frames() as usize;
    let Some(delays) = delays(data).filter(|delays| delays.len() == count) else {
        return film.read_all();
    };
    let mut duration = 0;
    let starts = delays.iter().map(|delay| {
        let start = duration;
        duration += delay;
        start
    });
    let starts: Vec<u64> = starts.collect();
    let (size, frames) = (film.size, Frames::new(film.size));
    if count < 2 || duration > MAX_DURATION || !frames.fits(count) {
        return None;
    }
    let mut player = Player {
        film: Some(film),
        frames,
    };
    player.reach(0)?;
    Some(Media {
        size,
        starts,
        duration,
        source: Source::Webp(Webp(Mutex::new(player))),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{MAX_FRAMES, MAX_OUTPUT};
    use image::{AnimationDecoder, Rgba};
    use image_webp::{ColorType, EncoderParams, WebPEncoder};
    use moxcms::ColorProfile;
    use std::thread;

    struct Rng(u64);

    impl Rng {
        fn below(&mut self, count: usize) -> usize {
            self.0 = self
                .0
                .wrapping_mul(6_364_136_223_846_793_005)
                .wrapping_add(1_442_695_040_888_963_407);
            (self.0 >> 33) as usize % count
        }

        fn is_one_of(&mut self, count: usize) -> bool {
            self.below(count) == 0
        }
    }

    fn chunk(name: &[u8], body: &[u8]) -> Vec<u8> {
        let size = (body.len() as u32).to_le_bytes();
        [name, &size, body, &[0][..body.len() % 2]].concat()
    }

    fn short(value: usize) -> [u8; 3] {
        let [low, middle, high, ..] = value.to_le_bytes();
        [low, middle, high]
    }

    fn picture(rng: &mut Rng, width: usize, height: usize) -> Vec<u8> {
        let (color, depth) = if rng.is_one_of(2) {
            (ColorType::Rgb8, 3)
        } else {
            (ColorType::Rgba8, 4)
        };
        let (shades, change) = (1 + rng.below(30), 1 + rng.below(12));
        let mut pixel = [0; 4];
        let mut pixels = Vec::new();
        for _ in 0..width * height {
            if rng.is_one_of(change) {
                pixel = pixel.map(|_| (rng.below(shades) * 255 / shades) as u8);
                pixel[3] = [0, 255, pixel[3]][rng.below(3)];
            }
            pixels.extend(&pixel[..depth]);
        }
        let mut params = EncoderParams::default();
        params.use_lossy = rng.is_one_of(2);
        params.lossy_quality = rng.below(101) as u8;
        let mut file = Vec::new();
        let mut encoder = WebPEncoder::new(&mut file);
        encoder.set_params(params);
        encoder
            .encode(&pixels, width as u32, height as u32, color)
            .unwrap();
        let header = if &file[12..16] == b"VP8X" { 30 } else { 12 };
        file.split_off(header)
    }

    fn frame(rng: &mut Rng, [across, down]: [usize; 2], milliseconds: usize) -> Vec<u8> {
        let is_whole = rng.is_one_of(3);
        let mut side = |side: usize| {
            if is_whole {
                return (0, side);
            }
            let start = rng.below(side.div_ceil(2));
            (start, 1 + rng.below(side - 2 * start))
        };
        let ((left, width), (top, height)) = (side(across), side(down));
        let place = [left, top, width - 1, height - 1, milliseconds].map(short);
        let rules = rng.below(4) as u8;
        let mut body = [place.as_flattened(), &[rules], &picture(rng, width, height)].concat();
        if rng.is_one_of(4) {
            body.extend(chunk(b"MORE", &[7; 5]));
        }
        chunk(b"ANMF", &body)
    }

    fn file(size: [usize; 2], frames: &[Vec<u8>], rng: &mut Rng) -> Vec<u8> {
        let (has_profile, has_alpha) = (rng.is_one_of(3), rng.is_one_of(2));
        let flags = 2 | u8::from(has_alpha) << 4 | u8::from(has_profile) << 5;
        let size = size.map(|side| short(side - 1));
        let header = [&[flags, 0, 0, 0][..], size.as_flattened()].concat();
        let mut body = [&b"WEBP"[..], &chunk(b"VP8X", &header)].concat();
        if has_profile {
            let profile = ColorProfile::new_display_p3().encode().unwrap();
            body.extend(chunk(b"ICCP", &profile));
        }
        body.extend(chunk(b"ANIM", &[rng.below(256) as u8; 6]));
        body.extend(frames.concat());
        if rng.is_one_of(3) {
            body.extend(chunk(b"EXIF", &[3; 9]));
        }
        chunk(b"RIFF", &body)
    }

    fn sample(rng: &mut Rng, most: usize) -> Vec<u8> {
        let size = [1 + rng.below(most), 1 + rng.below(most)];
        let frames = (0..1 + rng.below(6)).map(|_| {
            let milliseconds = [0, 10, 11, 40, 70_000][rng.below(5)];
            frame(rng, size, milliseconds)
        });
        let frames: Vec<_> = frames.collect();
        file(size, &frames, rng)
    }

    fn read_at_once(data: &[u8]) -> Option<Media> {
        let mut decoder = webp::WebPDecoder::new(Cursor::new(data)).ok()?;
        if !decoder.has_animation() {
            return None;
        }
        let (width, height) = decoder.dimensions();
        let size = Size::new(width, height)?;
        decoder.set_background_color(Rgba([0; 4])).ok()?;
        let colors = Colors::of::<4>(&mut decoder);
        let mut frames = Frames::new(size);
        let (mut starts, mut duration) = (Vec::new(), 0);
        let mut decoded = decoder.into_frames();
        while let Ok(Some(Ok(frame))) = catch_unwind(AssertUnwindSafe(|| decoded.next())) {
            let (milliseconds, parts) = frame.delay().numer_denom_ms();
            starts.push(duration);
            duration += shown_for(u64::from(milliseconds) * 1000 / u64::from(parts.max(1)));
            if duration > MAX_DURATION {
                return None;
            }
            let mut pixels = frame.into_buffer().into_raw();
            if let Some(colors) = &colors {
                colors.apply::<4>(&mut pixels);
            }
            frames.push(pixels)?;
        }
        if starts.len() < 2 {
            return None;
        }
        Media::animation(starts, duration, frames)
    }

    fn shown(media: &Media, index: usize) -> Vec<u8> {
        let start = media.starts[index] as f64 / 1e6;
        media.take(start, u32::MAX).unwrap().2
    }

    fn read(media: &Media) -> (usize, bool) {
        let Source::Webp(webp) = &media.source else {
            panic!("read at once")
        };
        let player = webp.0.lock().unwrap();
        (player.frames.len(), player.film.is_some())
    }

    #[test]
    fn frames_in_any_order_are_those_of_a_file_that_is_read_at_once() {
        let (mut rng, mut played) = (Rng(7), 0);
        for _ in 0..300 {
            let data = sample(&mut rng, 40);
            let expected = read_at_once(&data);
            let media = animation(&data);
            assert_eq!(media.is_some(), expected.is_some());
            let Some((media, expected)) = media.zip(expected) else {
                continue;
            };
            assert_eq!(read(&media), (1, true));
            assert_eq!(media.starts, expected.starts);
            assert_eq!(media.duration, expected.duration);
            let count = media.starts.len();
            thread::scope(|scope| {
                for seed in [rng.below(9999), rng.below(9999)] {
                    let (media, expected) = (&media, &expected);
                    scope.spawn(move || {
                        let mut rng = Rng(seed as u64);
                        for _ in 0..2 * count {
                            let index = rng.below(count);
                            assert!(shown(media, index) == shown(expected, index));
                        }
                    });
                }
            });
            played += 1;
        }
        assert!(played > 150, "{played}");
    }

    #[test]
    fn frames_are_read_when_they_are_asked_for_and_then_kept() {
        let mut rng = Rng(1);
        let frames: Vec<_> = (0..5).map(|_| frame(&mut rng, [9, 7], 40)).collect();
        let data = file([9, 7], &frames, &mut rng);
        let (media, expected) = (animation(&data).unwrap(), read_at_once(&data).unwrap());
        for (index, seen) in [
            (0, (1, true)),
            (2, (3, true)),
            (1, (3, true)),
            (4, (5, false)),
            (0, (5, false)),
        ] {
            assert!(shown(&media, index) == shown(&expected, index));
            assert_eq!(read(&media), seen);
        }
    }

    #[test]
    fn a_cut_file_shows_the_frames_that_are_left() {
        let (mut rng, mut played) = (Rng(5), 0);
        for _ in 0..20 {
            let data = sample(&mut rng, 9);
            for length in 0..data.len() {
                let data = &data[..length];
                let (media, expected) = (animation(data), read_at_once(data));
                assert_eq!(media.is_some(), expected.is_some(), "{length}");
                let Some((media, expected)) = media.zip(expected) else {
                    continue;
                };
                assert_eq!(media.starts, expected.starts);
                assert_eq!(media.duration, expected.duration);
                for index in 0..media.starts.len() {
                    assert!(shown(&media, index) == shown(&expected, index));
                }
                played += 1;
            }
        }
        assert!(played > 1000, "{played}");
    }

    #[test]
    fn a_cut_file_is_read_until_it_is_too_long() {
        let mut rng = Rng(4);
        let frames = [200_000, 100_000, 10, 40, 40].map(|time| frame(&mut rng, [9, 7], time));
        let data = file([9, 7], &frames, &mut rng);
        let data = &data[..data.len() - 1];
        assert!(animation(data).is_none());
        let mut film = Film::new(data).unwrap();
        assert!(film.read_all().is_none());
        assert_eq!(film.read().map(|(delay, _)| delay), Some(40_000));
    }

    #[test]
    fn the_frame_before_a_damaged_one_stays_until_the_end() {
        let (mut rng, mut held) = (Rng(2), 0);
        for _ in 0..1000 {
            let mut data = sample(&mut rng, 12);
            let at = rng.below(data.len());
            data[at] ^= 1 << rng.below(8);
            let (media, expected) = (animation(&data), read_at_once(&data));
            let Some(media) = media else {
                assert!(expected.is_none(), "{at}");
                continue;
            };
            let good = expected
                .as_ref()
                .map_or(1, |expected| expected.starts.len());
            if let Some(expected) = &expected {
                assert!(media.starts.starts_with(&expected.starts));
                assert!(media.duration >= expected.duration);
            }
            let first = shown(&media, 0);
            for index in 0..media.starts.len() {
                let expected = expected
                    .as_ref()
                    .map(|expected| shown(expected, index.min(good - 1)));
                assert!(shown(&media, index) == *expected.as_ref().unwrap_or(&first));
            }
            held += usize::from(media.starts.len() > good);
        }
        assert!(held > 100, "{held}");
    }

    #[test]
    fn an_animation_over_the_limits_is_left_to_the_still_reader() {
        let mut rng = Rng(3);
        let one = frame(&mut rng, [1, 1], 40);
        for (count, side, plays) in [
            (MAX_FRAMES, 1, true),
            (MAX_FRAMES + 1, 1, false),
            (MAX_OUTPUT / (512 * 512 * 4), 512, true),
            (MAX_OUTPUT / (512 * 512 * 4) + 1, 512, false),
        ] {
            let data = file([side, side], &vec![one.clone(); count], &mut rng);
            assert_eq!(animation(&data).is_some(), plays, "{count}");
            let expected = if plays { count } else { 1 };
            assert_eq!(Media::open(&data).unwrap().starts.len(), expected);
        }
    }
}
