use safer_ffi::prelude::*;
use std::{
    collections::HashMap,
    sync::{
        LazyLock,
        atomic::{AtomicU32, Ordering},
        mpsc::{Receiver, Sender, channel},
    },
    thread,
};
use windows::{
    Foundation::TypedEventHandler,
    Media::{
        Core::MediaSource,
        Playback::{MediaPlayer, MediaPlayerAudioCategory},
    },
    Storage::Streams::{DataWriter, InMemoryRandomAccessStream},
    core::{HSTRING, Result},
};
use winsafe::{MessageBeep, co};

enum Step {
    Play(Vec<u8>, f32),
    Volume(f32),
    Stop,
}

static LAST: AtomicU32 = AtomicU32::new(0);
static STEPS: LazyLock<Option<Sender<(u32, Step)>>> = LazyLock::new(|| {
    let (send, receive) = channel();
    let ended = send.clone();
    thread::Builder::new().name("loom-sounds".into()).spawn(move || run(receive, &ended)).ok()?;
    Some(send)
});

pub(super) fn stream(bytes: &[u8]) -> Result<InMemoryRandomAccessStream> {
    let stream = InMemoryRandomAccessStream::new()?;
    let writer = DataWriter::CreateDataWriter(&stream)?;
    writer.WriteBytes(bytes)?;
    writer.StoreAsync()?.join()?;
    writer.DetachStream()?;
    stream.Seek(0)?;
    Ok(stream)
}

fn play(bytes: &[u8], volume: f32, ended: impl Fn(bool) + Clone + Send + 'static) -> Result<MediaPlayer> {
    let stream = stream(bytes)?;
    let player = MediaPlayer::new()?;
    player.CommandManager()?.SetIsEnabled(false)?;
    player.SetAudioCategory(MediaPlayerAudioCategory::SoundEffects)?;
    player.SetVolume(volume.into())?;
    let failed = ended.clone();
    player.MediaEnded(&TypedEventHandler::new(move |_, _| {
        ended(true);
        Ok(())
    }))?;
    player.MediaFailed(&TypedEventHandler::new(move |_, _| {
        failed(false);
        Ok(())
    }))?;
    player.SetSource(&MediaSource::CreateFromStream(&stream, &HSTRING::new())?)?;
    player.Play()?;
    Ok(player)
}

fn run(steps: Receiver<(u32, Step)>, ended: &Sender<(u32, Step)>) {
    let mut players = HashMap::new();
    for (id, step) in steps {
        match step {
            Step::Play(bytes, volume) => {
                let ended = ended.clone();
                if let Ok(player) = play(&bytes, volume, move |_| _ = ended.send((id, Step::Stop))) {
                    players.insert(id, player);
                }
            }
            Step::Volume(volume) => _ = players.get(&id).map(|player: &MediaPlayer| player.SetVolume(volume.into())),
            Step::Stop => _ = players.remove(&id).map(|player| player.Close()),
        }
    }
}

fn send(id: u32, step: Step) -> bool {
    STEPS.as_ref().is_some_and(|steps| steps.send((id, step)).is_ok())
}

#[ffi_export]
pub fn loom_sound_audible() -> bool {
    loom_win32_shell::audible().unwrap_or(false)
}

#[ffi_export]
pub fn loom_sound_beep() {
    let _ = MessageBeep(co::MBP::OK);
}

#[ffi_export]
pub fn loom_sound_play(bytes: c_slice::Ref<'_, u8>, volume: f32) -> u32 {
    let id = LAST.fetch_add(1, Ordering::Relaxed).wrapping_add(1);
    if send(id, Step::Play(bytes.to_vec(), volume)) { id } else { 0 }
}

#[ffi_export]
pub fn loom_sound_volume(id: u32, volume: f32) {
    send(id, Step::Volume(volume));
}

#[ffi_export]
pub fn loom_sound_stop(id: u32) {
    send(id, Step::Stop);
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::Duration;

    fn silence(samples: u32) -> Vec<u8> {
        let size = samples * 2;
        let mut wave = b"RIFF".to_vec();
        wave.extend((36 + size).to_le_bytes());
        wave.extend(b"WAVEfmt \x10\0\0\0\x01\0\x01\0");
        wave.extend(24_000u32.to_le_bytes());
        wave.extend(48_000u32.to_le_bytes());
        wave.extend(b"\x02\0\x10\0data");
        wave.extend(size.to_le_bytes());
        wave.resize(wave.len() + size as usize, 0);
        wave
    }

    #[test]
    #[ignore = "needs an audio device"]
    fn a_device_that_is_on_is_audible() {
        assert!(loom_sound_audible());
    }

    #[test]
    #[ignore = "needs an audio device"]
    fn a_sound_ends_and_broken_data_fails() {
        let (send, receive) = channel();
        let ended = move |played| _ = send.send(played);
        let sound = play(&silence(2_400), 0., ended.clone());
        assert_eq!(receive.recv_timeout(Duration::from_secs(10)), Ok(true));
        let broken = play(b"not a sound", 0., ended);
        assert_eq!(receive.recv_timeout(Duration::from_secs(10)), Ok(false));
        assert!(broken.is_ok());
        assert_eq!(sound.unwrap().Volume().unwrap(), 0.);
    }

    #[test]
    #[ignore = "needs an audio device"]
    fn the_worker_plays_a_sound_and_hears_its_end() {
        let (steps, receive) = channel();
        let (ended, finished) = channel();
        thread::spawn(move || run(receive, &ended));
        steps.send((1, Step::Play(silence(240_000), 0.))).unwrap();
        steps.send((2, Step::Play(silence(2_400), 0.))).unwrap();
        steps.send((1, Step::Stop)).unwrap();
        assert!(matches!(finished.recv_timeout(Duration::from_secs(5)), Ok((2, Step::Stop))));
        assert!(finished.recv_timeout(Duration::from_secs(12)).is_err());
    }
}
