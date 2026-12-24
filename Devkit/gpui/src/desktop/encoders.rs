use loom_win32_shell::encoders::{Packet, SoundEncoder, SoundFormat, VideoEncoder, VideoFormat};
use safer_ffi::prelude::*;
use std::{
    collections::{HashMap, VecDeque},
    sync::{Arc, LazyLock, Mutex, MutexGuard, PoisonError},
};
use windows::core::Result;

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy)]
pub struct LoomH264Format {
    width: u32,
    height: u32,
    rate: u32,
    rate_base: u32,
    key_interval: u32,
    bit_rate: u32,
}

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy)]
pub struct LoomAacFormat {
    input_rate: u32,
    input_channels: u32,
    rate: u32,
    channels: u32,
    bit_rate: u32,
    priming: u32,
}

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct LoomEncodedPacket {
    length: usize,
    time: i64,
    key: bool,
}

enum Encoder {
    Video(VideoEncoder),
    Sound(SoundEncoder),
}

struct Session {
    encoder: Encoder,
    packets: VecDeque<Packet>,
}

#[derive(Default)]
struct Sessions {
    last: u32,
    open: HashMap<u32, Arc<Mutex<Session>>>,
}

static SESSIONS: LazyLock<Mutex<Sessions>> = LazyLock::new(Mutex::default);

fn sessions() -> MutexGuard<'static, Sessions> {
    SESSIONS.lock().unwrap_or_else(PoisonError::into_inner)
}

fn open(encoder: Encoder, packets: VecDeque<Packet>) -> u32 {
    let mut sessions = sessions();
    loop {
        sessions.last = sessions.last.wrapping_add(1);
        let id = sessions.last;
        if id != 0 && !sessions.open.contains_key(&id) {
            sessions.open.insert(id, Arc::new(Mutex::new(Session { encoder, packets })));
            return id;
        }
    }
}

fn with<T>(id: u32, work: impl FnOnce(&mut Session) -> T) -> Option<T> {
    let session = sessions().open.get(&id).cloned()?;
    let mut session = session.lock().unwrap_or_else(PoisonError::into_inner);
    Some(work(&mut session))
}

fn encode(id: u32, work: impl FnOnce(&mut Encoder) -> Option<Result<Vec<Packet>>>) -> bool {
    with(id, |session| match work(&mut session.encoder) {
        Some(Ok(packets)) => {
            session.packets.extend(packets.into_iter().filter(|packet| !packet.bytes.is_empty()));
            true
        }
        _ => false,
    })
    .unwrap_or_default()
}

#[ffi_export]
pub fn loom_h264_open(format: LoomH264Format) -> u32 {
    let LoomH264Format { width, height, rate, rate_base, key_interval, bit_rate } = format;
    VideoEncoder::new(&VideoFormat { width, height, rate, rate_base, key_interval, bit_rate }).map_or(0, |encoder| {
        let header = Packet { bytes: encoder.header().to_vec(), time: 0, key: false };
        open(Encoder::Video(encoder), [header].into())
    })
}

#[ffi_export]
pub fn loom_aac_open(format: LoomAacFormat) -> u32 {
    let LoomAacFormat { input_rate, input_channels, rate, channels, bit_rate, priming } = format;
    SoundEncoder::new(&SoundFormat { input_rate, input_channels, rate, channels, bit_rate, priming }).map_or(0, |encoder| open(Encoder::Sound(encoder), VecDeque::new()))
}

#[ffi_export]
pub fn loom_h264_write(id: u32, planes: c_slice::Ref<'_, u8>, time: i64) -> bool {
    encode(id, |encoder| match encoder {
        Encoder::Video(encoder) => Some(encoder.write(&planes, time)),
        Encoder::Sound(_) => None,
    })
}

#[ffi_export]
pub fn loom_aac_write(id: u32, samples: c_slice::Ref<'_, f32>) -> bool {
    encode(id, |encoder| match encoder {
        Encoder::Sound(encoder) => Some(encoder.write(&samples)),
        Encoder::Video(_) => None,
    })
}

#[ffi_export]
pub fn loom_encoder_finish(id: u32) -> bool {
    encode(id, |encoder| {
        Some(match encoder {
            Encoder::Video(encoder) => encoder.finish(),
            Encoder::Sound(encoder) => encoder.finish(),
        })
    })
}

#[ffi_export]
pub fn loom_encoder_next(id: u32) -> LoomEncodedPacket {
    with(id, |session| session.packets.front().map(|packet| LoomEncodedPacket { length: packet.bytes.len(), time: packet.time, key: packet.key }))
        .flatten()
        .unwrap_or_default()
}

#[ffi_export]
pub fn loom_encoder_read(id: u32, mut bytes: c_slice::Mut<'_, u8>) -> bool {
    with(id, |session| {
        let fits = session.packets.front().is_some_and(|packet| packet.bytes.len() == bytes.len());
        if let Some(packet) = session.packets.pop_front_if(|_| fits) {
            bytes.copy_from_slice(&packet.bytes);
        }
        fits
    })
    .unwrap_or_default()
}

#[ffi_export]
pub fn loom_encoder_close(id: u32) {
    let session = sessions().open.remove(&id);
    drop(session);
}

#[cfg(test)]
mod tests {
    use super::*;

    const VIDEO: LoomH264Format = LoomH264Format { width: 64, height: 64, rate: 30, rate_base: 1, key_interval: 30, bit_rate: 200_000 };
    const SOUND: LoomAacFormat = LoomAacFormat { input_rate: 48_000, input_channels: 1, rate: 44_100, channels: 2, bit_rate: 96_000, priming: 1024 };

    fn packets(id: u32) -> Vec<(LoomEncodedPacket, Vec<u8>)> {
        let mut found = Vec::new();
        while let info @ LoomEncodedPacket { length: 1.., .. } = loom_encoder_next(id) {
            let mut bytes = vec![0; info.length];
            assert!(!loom_encoder_read(id, bytes[1..].as_mut().into()));
            assert!(loom_encoder_read(id, bytes.as_mut_slice().into()));
            found.push((info, bytes));
        }
        found
    }

    #[test]
    fn a_video_session_starts_with_its_header() {
        let id = loom_h264_open(VIDEO);
        assert_ne!(id, 0);
        let header = packets(id);
        assert_eq!(header.len(), 1);
        assert!(header[0].1.starts_with(&[0, 0, 0, 1, 0x67]));
        for index in 0..20 {
            assert!(loom_h264_write(id, vec![index as u8 * 10; 64 * 96].as_slice().into(), index * 333_333));
        }
        assert!(!loom_h264_write(id, [0; 8].as_slice().into(), 0));
        assert!(!loom_aac_write(id, [0.0; 8].as_slice().into()));
        assert!(loom_encoder_finish(id));
        assert_eq!(packets(id).iter().map(|(info, _)| info.time).collect::<Vec<_>>(), (0..20).map(|index| index * 333_333).collect::<Vec<_>>());
        loom_encoder_close(id);
        loom_encoder_close(id);
        assert_eq!(loom_encoder_next(id), LoomEncodedPacket::default());
        assert!(!loom_encoder_finish(id));
    }

    #[test]
    fn sound_sessions_are_independent() {
        let (first, second) = (loom_aac_open(SOUND), loom_aac_open(SOUND));
        assert!(first != 0 && second != 0 && first != second);
        assert!(loom_aac_write(first, vec![0.1; 48_000].as_slice().into()));
        assert!(!loom_h264_write(first, vec![0; 64 * 96].as_slice().into(), 0));
        assert!(loom_encoder_finish(first));
        assert!(packets(first).len() >= 45);
        assert!(packets(second).is_empty());
        loom_encoder_close(first);
        assert!(loom_aac_write(second, [0.1; 100].as_slice().into()));
        loom_encoder_close(second);
    }

    #[test]
    fn formats_windows_does_not_know_are_refused() {
        assert_eq!(loom_h264_open(LoomH264Format { width: 63, ..VIDEO }), 0);
        assert_eq!(loom_aac_open(LoomAacFormat { rate: 8_000, ..SOUND }), 0);
    }
}
