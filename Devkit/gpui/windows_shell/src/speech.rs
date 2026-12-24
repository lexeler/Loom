use super::APARTMENT;
use std::{
    collections::VecDeque,
    ffi::c_void,
    ptr::null_mut,
    sync::{Arc, Condvar, LazyLock, Mutex, MutexGuard, PoisonError},
};
use windows::{
    Win32::{
        Foundation::{E_NOTIMPL, E_OUTOFMEMORY},
        Globalization::{LCIDToLocaleName, LOCALE_ALLOW_NEUTRAL_NAMES},
        Media::{
            Audio::WAVEFORMATEX,
            Speech::{
                ISpNotifySink, ISpNotifySink_Impl, ISpObjectToken, ISpRecoContext, ISpRecoResult, ISpRecognizer, ISpStream, SPEI_END_SR_STREAM,
                SPEI_FALSE_RECOGNITION, SPEI_HYPOTHESIS, SPEI_RECOGNITION, SPEI_RESERVED1, SPEI_RESERVED2, SPET_LPARAM_IS_OBJECT, SPEVENT, SPLO_STATIC,
                SPRS_ACTIVE, SpInprocRecognizer, SpObjectToken, SpStream,
            },
        },
        System::Com::{
            CLSCTX_INPROC_SERVER, CoCreateInstance, CoTaskMemFree, ISequentialStream_Impl, IStream, IStream_Impl, LOCKTYPE, STATFLAG, STATSTG, STGC,
            STREAM_SEEK, STREAM_SEEK_CUR, STREAM_SEEK_SET,
        },
        UI::Shell::SHCreateMemStream,
    },
    core::{GUID, HRESULT, HSTRING, Interface, PCWSTR, PWSTR, Ref, Result, implement, w},
};

pub const ENDED: i32 = SPEI_END_SR_STREAM.0;
const EVENTS: u64 = 1 << SPEI_RESERVED1.0
    | 1 << SPEI_RESERVED2.0
    | 1 << SPEI_END_SR_STREAM.0
    | 1 << SPEI_RECOGNITION.0
    | 1 << SPEI_HYPOTHESIS.0
    | 1 << SPEI_FALSE_RECOGNITION.0;
const WAVE_FORMAT: GUID = GUID::from_u128(0xc31adbae_527f_4ff5_a230_f62bb61ff70c);
const LIMIT: usize = 64 << 20;

#[derive(Default)]
struct Audio {
    bytes: VecDeque<u8>,
    position: u64,
    ended: bool,
    lost: bool,
    closed: bool,
    notified: bool,
}

#[derive(Default)]
pub struct Feed {
    audio: Mutex<Audio>,
    changed: Condvar,
}

impl Feed {
    fn lock(&self) -> MutexGuard<'_, Audio> {
        self.audio.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn change(&self, change: impl FnOnce(&mut Audio)) {
        change(&mut self.lock());
        self.changed.notify_all();
    }

    fn wait(&self, waits: impl Fn(&Audio) -> bool) -> MutexGuard<'_, Audio> {
        self.changed.wait_while(self.lock(), |audio| waits(audio)).unwrap_or_else(PoisonError::into_inner)
    }

    pub fn write(&self, samples: &[i16]) {
        self.change(|audio| {
            if audio.ended {
                return;
            }
            audio.lost = audio.bytes.len() + size_of_val(samples) > LIMIT;
            audio.ended = audio.lost;
            if !audio.lost {
                audio.bytes.extend(samples.iter().flat_map(|sample| sample.to_le_bytes()));
            }
        });
    }

    pub fn finish(&self) {
        self.change(|audio| audio.ended = true);
    }

    pub fn close(&self) {
        self.change(|audio| *audio = Audio { ended: true, closed: true, ..Default::default() });
    }

    pub fn read(&self, target: &mut [u8]) -> usize {
        let mut audio = self.wait(|audio| !audio.ended && audio.bytes.len() < target.len());
        let count = target.len().min(audio.bytes.len());
        target.iter_mut().zip(audio.bytes.drain(..count)).for_each(|(to, from)| *to = from);
        audio.position += count as u64;
        count
    }

    fn notified(&self) -> bool {
        let mut audio = self.wait(|audio| !audio.notified && !audio.closed);
        audio.notified = false;
        !audio.closed
    }
}

struct Closing<'a>(&'a Feed);

impl Drop for Closing<'_> {
    fn drop(&mut self) {
        self.0.close();
    }
}

#[implement(ISpNotifySink)]
struct Notices(Arc<Feed>);

impl ISpNotifySink_Impl for Notices_Impl {
    fn Notify(&self) -> Result<()> {
        self.0.change(|audio| audio.notified = true);
        Ok(())
    }
}

#[implement(IStream)]
struct Samples(Arc<Feed>);

impl ISequentialStream_Impl for Samples_Impl {
    fn Read(&self, target: *mut c_void, size: u32, count: *mut u32) -> HRESULT {
        let mut piece = vec![0; size as usize];
        let read = self.0.read(&mut piece);
        unsafe { SHCreateMemStream(Some(&piece[..read])).map_or(E_OUTOFMEMORY, |piece| piece.Read(target, size, Some(count))) }
    }

    fn Write(&self, _: *const c_void, _: u32, _: *mut u32) -> HRESULT {
        E_NOTIMPL
    }
}

impl IStream_Impl for Samples_Impl {
    fn Seek(&self, by: i64, from: STREAM_SEEK, position: *mut u64) -> Result<()> {
        if by != 0 || from != STREAM_SEEK_CUR {
            return Err(E_NOTIMPL.into());
        }
        let reached = self.0.lock().position;
        unsafe { SHCreateMemStream(None).ok_or(E_OUTOFMEMORY)?.Seek(reached as i64, STREAM_SEEK_SET, Some(position)) }
    }

    fn SetSize(&self, _: u64) -> Result<()> {
        Err(E_NOTIMPL.into())
    }

    fn CopyTo(&self, _: Ref<IStream>, _: u64, _: *mut u64, _: *mut u64) -> Result<()> {
        Err(E_NOTIMPL.into())
    }

    fn Commit(&self, _: &STGC) -> Result<()> {
        Err(E_NOTIMPL.into())
    }

    fn Revert(&self) -> Result<()> {
        Err(E_NOTIMPL.into())
    }

    fn LockRegion(&self, _: u64, _: u64, _: &LOCKTYPE) -> Result<()> {
        Err(E_NOTIMPL.into())
    }

    fn UnlockRegion(&self, _: u64, _: u64, _: u32) -> Result<()> {
        Err(E_NOTIMPL.into())
    }

    fn Stat(&self, _: *mut STATSTG, _: &STATFLAG) -> Result<()> {
        Err(E_NOTIMPL.into())
    }

    fn Clone(&self) -> Result<IStream> {
        Err(E_NOTIMPL.into())
    }
}

fn words(result: &ISpRecoResult) -> String {
    let mut text = PWSTR::null();
    unsafe {
        if result.GetText(u32::MAX, u32::MAX, true, &mut text, None).is_err() || text.is_null() {
            return String::new();
        }
        let words = String::from_utf16_lossy(text.as_wide());
        CoTaskMemFree(Some(text.0.cast()));
        words
    }
}

fn hear(context: &ISpRecoContext, feed: &Feed, heard: impl Fn(i32, &str)) -> Result<Option<HRESULT>> {
    while feed.notified() {
        loop {
            let mut event = SPEVENT::default();
            let result = unsafe {
                context.GetEvents(1, &mut event, null_mut())?;
                (event._bitfield >> 16 == SPET_LPARAM_IS_OBJECT.0).then(|| ISpRecoResult::from_raw(event.lParam.0 as _))
            };
            match event._bitfield & 0xffff {
                0 => break,
                ENDED => {
                    let (audio, status) = (feed.lock(), HRESULT(event.lParam.0 as i32));
                    return Ok((!audio.closed).then_some(if status.is_ok() && audio.lost { E_OUTOFMEMORY } else { status }));
                }
                kind => heard(kind, &result.as_ref().map(words).unwrap_or_default()),
            }
        }
    }
    Ok(None)
}

fn recognizer(engine: &HSTRING) -> Result<ISpRecognizer> {
    LazyLock::force(&APARTMENT);
    unsafe {
        let token: ISpObjectToken = CoCreateInstance(&SpObjectToken, None, CLSCTX_INPROC_SERVER)?;
        token.SetId(PCWSTR::null(), engine, false)?;
        let recognizer: ISpRecognizer = CoCreateInstance(&SpInprocRecognizer, None, CLSCTX_INPROC_SERVER)?;
        recognizer.SetRecognizer(&token)?;
        recognizer.SetPropertyNum(w!("AdaptationOn"), 0)?;
        Ok(recognizer)
    }
}

pub fn recognize(engine: &str, feed: &Arc<Feed>, rate: u32, heard: impl Fn(i32, &str)) -> Result<Option<HRESULT>> {
    let recognizer = recognizer(&engine.into())?;
    let wave = WAVEFORMATEX {
        wFormatTag: 1,
        nChannels: 1,
        nSamplesPerSec: rate,
        nAvgBytesPerSec: rate.saturating_mul(2),
        nBlockAlign: 2,
        wBitsPerSample: 16,
        cbSize: 0,
    };
    unsafe {
        let context = recognizer.CreateRecoContext()?;
        context.SetNotifySink(&ISpNotifySink::from(Notices(feed.clone())))?;
        context.SetInterest(EVENTS, EVENTS)?;
        let grammar = context.CreateGrammar(0)?;
        grammar.LoadDictation(PCWSTR::null(), SPLO_STATIC)?;
        let _closing = Closing(feed);
        let samples: ISpStream = CoCreateInstance(&SpStream, None, CLSCTX_INPROC_SERVER)?;
        samples.SetBaseStream(&IStream::from(Samples(feed.clone())), &WAVE_FORMAT, &wave)?;
        recognizer.SetInput(&samples, true)?;
        grammar.SetDictationState(SPRS_ACTIVE)?;
        hear(&context, feed, heard)
    }
}

pub fn locale(language: u32) -> Option<String> {
    let mut name = [0; 85];
    let length = unsafe { LCIDToLocaleName(language, Some(&mut name), LOCALE_ALLOW_NEUTRAL_NAMES) };
    (length > 1).then(|| String::from_utf16_lossy(&name[..length as usize - 1]))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_stream_copies_the_audio_and_counts_it() -> Result<()> {
        let feed = Arc::new(Feed::default());
        feed.write(&[1, -2, 3]);
        feed.finish();
        let stream = IStream::from(Samples(feed));
        for expected in [([1, 0, 254, 255], 4, 4), ([3, 0, 0, 0], 2, 6), ([0; 4], 0, 6)] {
            let (mut piece, mut count, mut position) = ([0u8; 4], 9, 9);
            unsafe {
                stream.Read(piece.as_mut_ptr().cast(), 4, Some(&mut count)).ok()?;
                stream.Seek(0, STREAM_SEEK_CUR, Some(&mut position))?;
            }
            assert_eq!((piece, count, position), expected);
        }
        Ok(())
    }

    fn adapts(recognizer: &ISpRecognizer) -> Result<i32> {
        let mut adapts = -1;
        unsafe { recognizer.GetPropertyNum(w!("AdaptationOn"), &mut adapts)? };
        Ok(adapts)
    }

    #[test]
    #[ignore = "needs a speech recognizer"]
    fn dictation_does_not_train_the_speech_profile() -> Result<()> {
        LazyLock::force(&APARTMENT);
        let installed = || unsafe { CoCreateInstance::<_, ISpRecognizer>(&SpInprocRecognizer, None, CLSCTX_INPROC_SERVER) };
        let engine = unsafe { installed()?.GetRecognizer()?.GetId()?.to_hstring() };
        let ours = recognizer(&engine)?;
        assert_eq!((adapts(&ours)?, adapts(&installed()?)?), (0, 1));
        drop(ours);
        assert_eq!(adapts(&installed()?)?, 1);
        Ok(())
    }
}
