use super::audio::{self, RATE, lock};
use loom_media::{SOUND_RATE, decode_sound};
use safer_ffi::prelude::*;
use std::{
    sync::{
        Mutex,
        atomic::{AtomicU32, Ordering},
    },
    thread,
};

const MAX_VOICES: usize = 32;
const _: () = assert!(RATE == SOUND_RATE);

struct Voice {
    id: u32,
    volume: f32,
    samples: Option<Vec<f32>>,
    at: usize,
}

struct Mixer {
    voices: Vec<Voice>,
    playing: bool,
}

static LAST: AtomicU32 = AtomicU32::new(0);
static MIXER: Mutex<Mixer> = Mutex::new(Mixer::new());

impl Mixer {
    const fn new() -> Self {
        Self { voices: Vec::new(), playing: false }
    }

    fn add(&mut self, id: u32, volume: f32) -> bool {
        let fits = self.voices.len() < MAX_VOICES;
        if fits {
            self.voices.push(Voice { id, volume: level(volume), samples: None, at: 0 });
        }
        fits
    }

    fn start(&mut self, id: u32, samples: Option<Vec<f32>>) -> bool {
        let Some(voice) = self.voices.iter_mut().find(|voice| voice.id == id) else { return false };
        voice.samples = samples;
        if voice.samples.is_none() {
            self.stop(id);
            return false;
        }
        !std::mem::replace(&mut self.playing, true)
    }

    fn change(&mut self, id: u32, volume: f32) {
        if let Some(voice) = self.voices.iter_mut().find(|voice| voice.id == id) {
            voice.volume = level(volume);
        }
    }

    fn stop(&mut self, id: u32) {
        self.voices.retain(|voice| voice.id != id);
    }

    fn sounding(&self) -> bool {
        self.voices.iter().any(|voice| voice.samples.is_some())
    }

    fn mix(&mut self, block: &mut [f32]) -> bool {
        self.voices.retain_mut(|voice| {
            let Some(samples) = &voice.samples else { return true };
            let part = &samples[voice.at..];
            for (out, sample) in block.iter_mut().zip(part) {
                *out += sample * voice.volume;
            }
            voice.at += block.len().min(part.len());
            voice.at < samples.len()
        });
        for out in block {
            *out = out.clamp(-1., 1.);
        }
        self.sounding()
    }

    fn finish(&mut self, played: bool) -> bool {
        if !played {
            self.voices.retain(|voice| voice.samples.is_none());
        }
        self.playing = self.sounding();
        !self.playing
    }
}

fn level(volume: f32) -> f32 {
    if volume.is_finite() { volume.clamp(0., 1.) } else { 0. }
}

fn run() {
    loop {
        let played = audio::play_until_done(|block| lock(&MIXER).mix(block));
        if lock(&MIXER).finish(played) {
            return;
        }
    }
}

#[ffi_export]
pub fn loom_sound_audible() -> bool {
    audio::has_device()
}

#[ffi_export]
pub fn loom_sound_open(volume: f32) -> u32 {
    let id = LAST.fetch_add(1, Ordering::Relaxed).wrapping_add(1).max(1);
    if lock(&MIXER).add(id, volume) { id } else { 0 }
}

#[ffi_export]
pub fn loom_sound_start(id: u32, bytes: c_slice::Ref<'_, u8>) {
    let bytes = bytes.to_vec();
    let started = thread::Builder::new().name("loom-sound".into()).spawn(move || {
        let samples = decode_sound(&bytes);
        drop(bytes);
        if lock(&MIXER).start(id, samples) {
            run();
        }
    });
    if started.is_err() {
        lock(&MIXER).stop(id);
    }
}

#[ffi_export]
pub fn loom_sound_volume(id: u32, volume: f32) {
    lock(&MIXER).change(id, volume);
}

#[ffi_export]
pub fn loom_sound_stop(id: u32) {
    lock(&MIXER).stop(id);
}

#[cfg(test)]
mod tests {
    use super::*;

    fn mixer(sounds: &[(u32, f32, &[f32])]) -> Mixer {
        let mut mixer = Mixer::new();
        for (id, volume, samples) in sounds {
            assert!(mixer.add(*id, *volume));
            mixer.start(*id, Some(samples.to_vec()));
        }
        mixer
    }

    #[test]
    fn sounds_are_added_up_and_end_on_their_own() {
        let mut mixer = mixer(&[(1, 1., &[0.5; 6]), (2, 0.5, &[0.5; 2])]);
        let mut block = [0.; 4];
        assert!(mixer.mix(&mut block));
        assert_eq!(block, [0.75, 0.75, 0.5, 0.5]);
        block.fill(0.);
        assert!(!mixer.mix(&mut block));
        assert_eq!((block, mixer.voices.len()), ([0.5, 0.5, 0., 0.], 0));
    }

    #[test]
    fn loud_sounds_stay_in_range_and_volume_applies_at_once() {
        let mut mixer = mixer(&[(1, 9., &[1.; 8]), (2, 1., &[1.; 8])]);
        let mut block = [0.; 2];
        mixer.mix(&mut block);
        assert_eq!(block, [1.; 2]);
        mixer.stop(2);
        mixer.change(1, 0.25);
        block.fill(0.);
        mixer.mix(&mut block);
        assert_eq!(block, [0.25; 2]);
        assert_eq!([f32::NAN, -1.].map(level), [0.; 2]);
    }

    #[test]
    fn a_sound_stopped_while_it_is_decoded_never_starts() {
        let mut mixer = mixer(&[]);
        assert!(mixer.add(1, 1.) && mixer.add(2, 1.) && mixer.add(3, 1.));
        mixer.stop(1);
        assert!(!mixer.start(1, Some(vec![1.; 2])));
        assert!(!mixer.start(2, None));
        assert_eq!(mixer.voices.len(), 1);
        assert!(mixer.start(3, Some(vec![1.; 2])));
    }

    #[test]
    fn one_player_serves_all_sounds() {
        let mut mixer = mixer(&[(1, 1., &[1.; 2])]);
        assert!(mixer.add(2, 1.) && mixer.add(3, 1.));
        assert!(!mixer.start(2, Some(vec![1.; 2])));
        assert!(!mixer.finish(true));
        assert!(!mixer.mix(&mut [0.; 2]));
        assert!(mixer.finish(true));
        assert!(mixer.start(3, Some(vec![1.; 2])));
        assert!(mixer.finish(false));
        assert!(mixer.voices.is_empty());
    }

    #[test]
    #[ignore = "needs an audio device"]
    fn sounds_reach_the_device_and_end() {
        assert!(loom_sound_audible());
        let files = ["tone.ogg", "tone.mp3", "tone.caf"].map(|name| std::fs::read(format!("../media/fixtures/{name}")).unwrap());
        let play = |file: &[u8]| {
            let id = loom_sound_open(0.2);
            assert_ne!(id, 0);
            loom_sound_start(id, file.into());
            id
        };
        for file in &files {
            play(file);
        }
        loom_sound_stop(play(&files[0]));
        play(b"not a sound");
        let end = std::time::Instant::now() + std::time::Duration::from_secs(10);
        while !lock(&MIXER).voices.is_empty() || lock(&MIXER).playing {
            assert!(std::time::Instant::now() < end);
            thread::sleep(std::time::Duration::from_millis(5));
        }
    }

    #[test]
    fn only_so_many_sounds_play_at_once() {
        let mut mixer = mixer(&[]);
        assert_eq!((0..40).filter(|id| mixer.add(*id, 1.)).count(), MAX_VOICES);
    }
}
