use loom_win32_shell::speech::{ENDED, Feed, locale, recognize};
use safer_ffi::prelude::*;
use std::{
    collections::HashMap,
    sync::{Arc, LazyLock, Mutex, MutexGuard, PoisonError},
    thread,
};
use windows::core::Result;
use windows_registry::LOCAL_MACHINE;

const ENGINES: &str = r"SOFTWARE\Microsoft\Speech\Recognizers\Tokens";

static FEEDS: LazyLock<Mutex<HashMap<u32, Arc<Feed>>>> = LazyLock::new(Mutex::default);

fn feeds() -> MutexGuard<'static, HashMap<u32, Arc<Feed>>> {
    FEEDS.lock().unwrap_or_else(PoisonError::into_inner)
}

fn feed(id: u32) -> Option<Arc<Feed>> {
    feeds().get(&id).cloned()
}

fn engines(mut found: impl FnMut(String, String, String)) -> Result<()> {
    let engines = LOCAL_MACHINE.open(ENGINES)?;
    for name in engines.keys()? {
        let Ok(attributes) = engines.open(format!(r"{name}\Attributes")) else { continue };
        for (key, value) in attributes.values().into_iter().flatten() {
            if let Ok(value) = value.try_into() {
                found(format!(r"HKEY_LOCAL_MACHINE\{ENGINES}\{name}"), key, value);
            }
        }
    }
    Ok(())
}

#[ffi_export]
pub fn loom_speech_engines(attribute: extern "C" fn(char_p::Raw, char_p::Raw, char_p::Raw)) {
    let _ = engines(|engine, name, value| {
        if let (Ok(engine), Ok(name), Ok(value)) = (char_p::Box::try_from(engine), char_p::Box::try_from(name), char_p::Box::try_from(value)) {
            attribute(engine.as_ref().into(), name.as_ref().into(), value.as_ref().into());
        }
    });
}

#[ffi_export]
pub fn loom_speech_locale(language: u32, found: extern "C" fn(char_p::Raw)) {
    if let Some(name) = locale(language).and_then(|name| char_p::Box::try_from(name).ok()) {
        found(name.as_ref().into());
    }
}

fn listen(engine: &str, feed: &Arc<Feed>, rate: u32, send: impl Fn(i32, i32, &str)) {
    let ended = recognize(engine, feed, rate, |kind, words| send(kind, 0, words));
    feed.close();
    if let Some(status) = ended.unwrap_or_else(|error| Some(error.code())) {
        send(ENDED, status.0, "");
    }
}

#[ffi_export]
pub fn loom_speech_open(id: u32, engine: char_p::Ref<'_>, rate: u32, event: extern "C" fn(u32, i32, i32, char_p::Raw)) -> bool {
    let send = move |kind, status, words: &str| {
        if let Ok(words) = char_p::Box::try_from(words.to_owned()) {
            event(id, kind, status, words.as_ref().into());
        }
    };
    let (engine, feed) = (engine.to_string(), Arc::new(Feed::default()));
    feeds().insert(id, feed.clone());
    thread::Builder::new().name("loom-speech".into()).spawn(move || listen(&engine, &feed, rate, send)).is_ok()
}

#[ffi_export]
pub fn loom_speech_write(id: u32, samples: c_slice::Ref<'_, i16>) {
    if let Some(feed) = feed(id) {
        feed.write(&samples);
    }
}

#[ffi_export]
pub fn loom_speech_finish(id: u32) {
    if let Some(feed) = feed(id) {
        feed.finish();
    }
}

#[ffi_export]
pub fn loom_speech_close(id: u32) {
    if let Some(feed) = feeds().remove(&id) {
        feed.close();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{
        iter::repeat_n,
        sync::mpsc::{Receiver, channel},
        thread::JoinHandle,
        time::{Duration, Instant},
    };
    use windows::{Media::SpeechSynthesis::SpeechSynthesizer, Storage::Streams::DataReader, core::h};

    const HYPOTHESIS: i32 = 39;
    const RECOGNITION: i32 = 38;
    const LONGEST: Duration = Duration::from_secs(60);
    static VOICE: LazyLock<(u32, Vec<i16>)> = LazyLock::new(|| voice().unwrap());

    fn open(engine: &str, rate: u32) -> (Arc<Feed>, JoinHandle<()>, Receiver<(i32, i32, String)>) {
        let (engine, feed, (send, receive)) = (engine.to_owned(), Arc::new(Feed::default()), channel());
        let listened = feed.clone();
        let thread = thread::spawn(move || listen(&engine, &listened, rate, |kind, status, words| send.send((kind, status, words.to_owned())).unwrap()));
        (feed, thread, receive)
    }

    fn installed() -> String {
        let mut dictation = None;
        engines(|engine, name, _| {
            if name == "Dictation" {
                dictation = Some(engine);
            }
        })
        .unwrap();
        dictation.unwrap()
    }

    fn voice() -> Result<(u32, Vec<i16>)> {
        let stream = SpeechSynthesizer::new()?.SynthesizeTextToStreamAsync(h!("good morning, how are you today"))?.join()?;
        let reader = DataReader::CreateDataReader(&stream)?;
        let mut wave = vec![0; reader.LoadAsync(stream.Size()? as u32)?.join()? as usize];
        reader.ReadBytes(&mut wave)?;
        let start = wave.windows(4).position(|name| name == b"data").unwrap() + 8;
        let samples = wave[start..].chunks_exact(2).map(|sample| i16::from_le_bytes([sample[0], sample[1]])).collect();
        Ok((u32::from_le_bytes(wave[24..28].try_into().unwrap()), samples))
    }

    #[test]
    fn audio_is_read_in_whole_pieces_until_it_ends() {
        let (feed, (send, pieces)) = (Arc::new(Feed::default()), channel());
        let reader = feed.clone();
        feed.write(&[1, -2]);
        thread::spawn(move || {
            let mut piece = [0; 6];
            while let count @ 1.. = reader.read(&mut piece) {
                send.send(piece[..count].to_vec()).unwrap();
            }
        });
        feed.write(&[3, 4]);
        assert_eq!(pieces.recv_timeout(LONGEST), Ok(vec![1, 0, 254, 255, 3, 0]));
        feed.finish();
        feed.write(&[5]);
        assert_eq!(pieces.iter().collect::<Vec<_>>(), [vec![4, 0]]);
    }

    #[test]
    fn closing_or_too_much_audio_ends_a_waiting_read() {
        let ends: [fn(&Feed); 2] = [Feed::close, |feed| feed.write(&vec![0; 40 << 20])];
        for end in ends {
            let feed = Arc::new(Feed::default());
            let reader = feed.clone();
            let thread = thread::spawn(move || reader.read(&mut [0; 2]));
            end(&feed);
            feed.write(&[1]);
            assert_eq!(thread.join().unwrap(), 0);
            assert_eq!(Arc::strong_count(&feed), 1);
        }
    }

    #[test]
    fn a_missing_engine_ends_with_an_error() {
        let (feed, thread, events) = open(&format!(r"HKEY_LOCAL_MACHINE\{ENGINES}\loom-missing"), 16_000);
        thread.join().unwrap();
        let events: Vec<_> = events.iter().collect();
        assert!(matches!(&events[..], [(ENDED, ..0, words)] if words.is_empty()), "{events:?}");
        assert_eq!(Arc::strong_count(&feed), 1);
    }

    #[test]
    #[ignore = "needs an English speech recognizer"]
    fn a_spoken_sentence_is_recognized_at_both_rates_of_the_app() {
        let (rate, samples) = &*VOICE;
        assert_eq!(*rate, 16_000);
        for times in [1, 3] {
            let (feed, thread, events) = open(&installed(), rate * times as u32);
            for part in samples.chunks(1_600) {
                feed.write(&part.iter().flat_map(|sample| repeat_n(*sample, times)).collect::<Vec<_>>());
            }
            feed.write(&vec![0; *rate as usize * times]);
            let mut heard = vec![events.recv_timeout(LONGEST).unwrap()];
            while heard[heard.len() - 1].0 != RECOGNITION {
                heard.push(events.recv_timeout(LONGEST).unwrap());
            }
            feed.finish();
            thread.join().unwrap();
            let events: Vec<_> = heard.into_iter().chain(events).collect();
            assert!(events.iter().any(|(kind, _, words)| *kind == HYPOTHESIS && words.starts_with("good")), "{events:?}");
            assert!(events.iter().any(|(kind, _, words)| *kind == RECOGNITION && words.to_lowercase().contains("good morning")), "{events:?}");
            assert_eq!(events.iter().filter(|(kind, ..)| *kind == ENDED).count(), 1);
            assert_eq!(events.last(), Some(&(ENDED, 0, String::new())));
            assert_eq!(Arc::strong_count(&feed), 1);
        }
    }

    #[test]
    #[ignore = "needs an English speech recognizer"]
    fn closing_releases_the_engine_at_any_time() {
        let (rate, samples) = &*VOICE;
        for delay in [0, 5, 20, 50, 100, 300, 1_000] {
            let (feed, thread, events) = open(&installed(), *rate);
            feed.write(samples);
            thread::sleep(Duration::from_millis(delay));
            let closed = Instant::now();
            feed.close();
            thread.join().unwrap();
            assert!(closed.elapsed() < Duration::from_secs(5), "{delay} ms: {:?}", closed.elapsed());
            assert!(events.iter().all(|(kind, ..)| kind != ENDED), "{delay} ms");
            assert_eq!(Arc::strong_count(&feed), 1);
        }
    }
}
