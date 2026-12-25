use loom_media::{SOUND_RATE, decode_sound};
use std::fs;

fn crossings(samples: &[f32]) -> usize {
    let side: Vec<_> = samples.iter().step_by(2).collect();
    side.windows(2).filter(|pair| *pair[0] < 0. && *pair[1] >= 0.).count()
}

#[test]
fn compressed_sounds_decode_to_the_same_tone() {
    for name in ["tone.ogg", "tone.opus", "tone.mp3", "tone.m4a", "tone.flac", "tone.caf", "tone.aiff"] {
        let samples = decode_sound(&fs::read(format!("fixtures/{name}")).unwrap()).expect(name);
        let seconds = samples.len() as f64 / 2. / f64::from(SOUND_RATE);
        assert!((0.19..0.3).contains(&seconds), "{name} {seconds}");
        let pitch = crossings(&samples) as f64 / seconds;
        assert!((850.0..1100.0).contains(&pitch), "{name} {pitch}");
        let peak = samples.iter().fold(0f32, |peak, sample| peak.max(sample.abs()));
        assert!((0.3..0.8).contains(&peak), "{name} {peak}");
        assert!(samples.chunks_exact(2).all(|sides| sides[0] == sides[1]), "{name}");
    }
}

#[test]
fn a_video_without_sound_is_no_sound() {
    assert!(decode_sound(&fs::read("fixtures/sample.mp4").unwrap()).is_none());
}

#[test]
fn a_wave_with_more_than_two_sides_or_double_precision_is_mixed_down() {
    let wave = |kind: u16, channels: u16, sample: &[u8]| {
        let (block, bits) = (channels * sample.len() as u16, sample.len() as u16 * 8);
        let data = sample.repeat(usize::from(channels) * 4800);
        let mut wave = b"RIFF".to_vec();
        wave.extend((data.len() as u32 + 36).to_le_bytes());
        wave.extend(b"WAVEfmt \x10\0\0\0");
        wave.extend([kind, channels].map(u16::to_le_bytes).as_flattened());
        wave.extend([SOUND_RATE, SOUND_RATE * u32::from(block)].map(u32::to_le_bytes).as_flattened());
        wave.extend([block, bits].map(u16::to_le_bytes).as_flattened());
        wave.extend(b"data");
        wave.extend((data.len() as u32).to_le_bytes());
        wave.extend(data);
        wave
    };
    let (whole, double) = (8192i16.to_le_bytes(), 0.25f64.to_le_bytes());
    for (kind, channels, sample) in [(1, 4, &whole[..]), (1, 6, &whole), (1, 6, &[0, 0, 32]), (3, 2, &double)] {
        let samples = decode_sound(&wave(kind, channels, sample)).unwrap_or_else(|| panic!("{channels} sides of {} bytes", sample.len()));
        assert_eq!(samples.len(), 9600);
        assert!(samples.iter().all(|sample| (0.1..0.8).contains(sample)), "{channels} {:?}", &samples[..2]);
    }
}

#[test]
fn a_sound_with_one_side_keeps_its_level_on_both_sides() {
    for name in ["tone.flac", "tone.aiff", "tone.caf"] {
        let samples = decode_sound(&fs::read(format!("fixtures/{name}")).unwrap()).expect(name);
        let peak = samples.iter().fold(0f32, |peak, sample| peak.max(sample.abs()));
        assert!((0.49..0.51).contains(&peak), "{name} {peak}");
    }
}

fn caf(kind: &[u8; 4], flags: u32, sample: &[u8]) -> Vec<u8> {
    let data = sample.repeat(4800);
    let size = sample.len() as u32;
    let mut caf = b"caff\0\x01\0\0desc\0\0\0\0\0\0\0\x20".to_vec();
    caf.extend(f64::from(SOUND_RATE).to_be_bytes());
    caf.extend(kind);
    caf.extend([flags, size, 1, 1, size * 8].map(u32::to_be_bytes).as_flattened());
    caf.extend(b"data");
    caf.extend((data.len() as u64 + 4).to_be_bytes());
    caf.extend([0; 4]);
    caf.extend(data);
    caf
}

fn aifc(kind: &[u8; 4], sample: &[u8]) -> Vec<u8> {
    let data = sample.repeat(4800);
    let mut body = b"AIFCCOMM\0\0\0\x18\0\x01".to_vec();
    body.extend(4800u32.to_be_bytes());
    body.extend((sample.len() as u16 * 8).to_be_bytes());
    body.extend(b"\x40\x0e\xbb\x80\0\0\0\0\0\0");
    body.extend(kind);
    body.extend(b"\0\0SSND");
    body.extend((data.len() as u32 + 8).to_be_bytes());
    body.extend([0; 8]);
    body.extend(data);
    let mut aifc = b"FORM".to_vec();
    aifc.extend((body.len() as u32).to_be_bytes());
    aifc.extend(body);
    aifc
}

#[test]
fn every_uncompressed_caf_and_aiff_plays() {
    let (single, double) = (0.5f32, 0.5f64);
    let sounds = [
        ("caf 8", caf(b"lpcm", 0, &[64])),
        ("caf 24 big", caf(b"lpcm", 0, &[64, 0, 0])),
        ("caf 32 big", caf(b"lpcm", 0, &[64, 0, 0, 0])),
        ("caf 32 little", caf(b"lpcm", 2, &[0, 0, 0, 64])),
        ("caf float big", caf(b"lpcm", 1, &single.to_be_bytes())),
        ("caf double big", caf(b"lpcm", 1, &double.to_be_bytes())),
        ("caf double little", caf(b"lpcm", 3, &double.to_le_bytes())),
        ("caf alaw", caf(b"alaw", 0, &[0xba])),
        ("caf ulaw", caf(b"ulaw", 0, &[0x8f])),
        ("aiff unsigned", aifc(b"raw ", &[192])),
        ("aiff double", aifc(b"fl64", &double.to_be_bytes())),
        ("aiff alaw", aifc(b"alaw", &[0xba])),
        ("aiff ulaw", aifc(b"ulaw", &[0x8f])),
    ];
    let wrong: Vec<_> = sounds
        .iter()
        .filter(|(_, sound)| {
            !decode_sound(sound).is_some_and(|samples| {
                samples.len() == 9600 && samples.iter().all(|sample| (sample - 0.5).abs() < 0.02)
            })
        })
        .map(|(name, _)| name)
        .collect();
    assert!(wrong.is_empty(), "{wrong:?}");
}

#[test]
fn an_aac_file_without_a_container_decodes_to_the_same_tone() {
    let samples = decode_sound(&fs::read("fixtures/tone.aac").unwrap()).unwrap();
    assert!((0.19..0.3).contains(&(samples.len() as f64 / 2. / f64::from(SOUND_RATE))));
    let start = SOUND_RATE as usize / 10;
    let middle = &samples[start..start * 2];
    assert!((48..=52).contains(&crossings(middle)), "{}", crossings(middle));
    let peak = middle.iter().fold(0f32, |peak, sample| peak.max(sample.abs()));
    assert!((0.45..0.6).contains(&peak), "{peak}");
}

#[test]
fn a_wave_with_another_rate_keeps_its_tones_and_gets_no_new_ones() {
    let power = |samples: &[f32], pitch: f64| {
        let (mut wave, mut total) = ([0f64; 2], 0.);
        for (at, sample) in samples.iter().enumerate() {
            let (sine, cosine) = (at as f64 * pitch * std::f64::consts::TAU / f64::from(SOUND_RATE)).sin_cos();
            wave[0] += f64::from(*sample) * sine;
            wave[1] += f64::from(*sample) * cosine;
            total += f64::from(*sample).powi(2);
        }
        ((wave[0].powi(2) + wave[1].powi(2)) * 2. / samples.len() as f64, total)
    };
    for (rate, pitch) in [(22_050, 10_000.), (44_100, 1000.), (44_100, 10_000.), (44_100, 15_000.), (44_100, 20_000.), (96_000, 20_000.), (96_000, 30_000.)] {
        let tone: Vec<_> = (0..rate).map(|at| ((f64::from(at) * pitch * std::f64::consts::TAU / f64::from(rate)).sin() * 16_384.).round() as i16).collect();
        let samples = decode_sound(&pcm(rate, &tone)).unwrap();
        assert_eq!(samples.len(), SOUND_RATE as usize * 2);
        let left: Vec<_> = samples[9600..86_400].iter().step_by(2).copied().collect();
        let (tone, total) = power(&left, pitch);
        let full = left.len() as f64 / 8.;
        if pitch > 24_000. {
            assert!(total / full < 1e-9, "{rate} {pitch} {}", total / full);
        } else {
            assert!((tone / full - 1.).abs() < 0.001, "{rate} {pitch} {}", tone / full);
            assert!((total - tone).abs() / full < 1e-8, "{rate} {pitch} {}", (total - tone) / full);
        }
    }
}

fn pcm(rate: u32, samples: &[i16]) -> Vec<u8> {
    let data = samples.len() as u32 * 2;
    let mut wave = b"RIFF".to_vec();
    wave.extend((data + 36).to_le_bytes());
    wave.extend(b"WAVEfmt \x10\0\0\0\x01\0\x01\0");
    wave.extend([rate, rate * 2].map(u32::to_le_bytes).as_flattened());
    wave.extend(b"\x02\0\x10\0data");
    wave.extend(data.to_le_bytes());
    wave.extend(samples.iter().flat_map(|sample| sample.to_le_bytes()));
    wave
}
