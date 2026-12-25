use super::APARTMENT;
use std::{
    collections::HashMap,
    sync::{
        Arc, LazyLock, Mutex, MutexGuard, PoisonError,
        mpsc::{RecvTimeoutError, Sender, channel},
    },
    thread,
    time::Duration,
};
use windows::{
    Win32::{
        Foundation::S_OK,
        Globalization::{ISpellChecker, ISpellCheckerFactory, SpellCheckerFactory},
        System::Com::{CLSCTX_INPROC_SERVER, CoCreateInstance, CoTaskMemFree, IEnumString},
    },
    core::{HSTRING, PWSTR, Result},
};

const MOST_STUCK: usize = 3;
const MOST_STRINGS: usize = 1_024;

pub trait Engine: Sized + 'static {
    fn open() -> Result<Self>;
    fn languages(&mut self) -> Result<Vec<String>>;
    fn accepts(&mut self, language: &str, word: &str) -> Result<bool>;
    fn suggestions(&mut self, language: &str, word: &str, limit: usize) -> Result<Vec<String>>;
    fn learn(&mut self, language: &str, word: &str) -> Result<()>;
}

pub struct System {
    factory: ISpellCheckerFactory,
    checkers: HashMap<String, ISpellChecker>,
}

fn text(string: PWSTR) -> String {
    if string.is_null() {
        return String::new();
    }
    unsafe {
        let text = String::from_utf16_lossy(string.as_wide());
        CoTaskMemFree(Some(string.0.cast()));
        text
    }
}

fn strings(list: &IEnumString, limit: usize) -> Vec<String> {
    let mut result = Vec::new();
    while result.len() < limit {
        let mut next = [PWSTR::null()];
        if unsafe { list.Next(&mut next, None) } != S_OK {
            break;
        }
        result.push(text(next[0]));
    }
    result
}

impl System {
    fn checker(&mut self, language: &str) -> Result<ISpellChecker> {
        if let Some(checker) = self.checkers.get(language) {
            return Ok(checker.clone());
        }
        let checker = unsafe { self.factory.CreateSpellChecker(&HSTRING::from(language))? };
        self.checkers.insert(language.to_owned(), checker.clone());
        Ok(checker)
    }
}

impl Engine for System {
    fn open() -> Result<Self> {
        LazyLock::force(&APARTMENT);
        let factory = unsafe { CoCreateInstance(&SpellCheckerFactory, None, CLSCTX_INPROC_SERVER)? };
        Ok(Self { factory, checkers: HashMap::new() })
    }

    fn languages(&mut self) -> Result<Vec<String>> {
        Ok(strings(&unsafe { self.factory.SupportedLanguages()? }, MOST_STRINGS))
    }

    fn accepts(&mut self, language: &str, word: &str) -> Result<bool> {
        let checker = self.checker(language)?;
        let mut mistake = None;
        let found = unsafe { checker.Check(&HSTRING::from(word))?.Next(&mut mistake) };
        found.ok()?;
        Ok(mistake.is_none())
    }

    fn suggestions(&mut self, language: &str, word: &str, limit: usize) -> Result<Vec<String>> {
        let (checker, word) = (self.checker(language)?, HSTRING::from(word));
        let mut mistake = None;
        let list = unsafe {
            checker.Check(&word)?.Next(&mut mistake).ok()?;
            checker.Suggest(&word)?
        };
        let replacement = mistake.and_then(|mistake| unsafe { mistake.Replacement() }.ok()).map(text);
        let mut result: Vec<String> = replacement.into_iter().filter(|word| !word.is_empty()).collect();
        for guess in strings(&list, limit) {
            if !result.contains(&guess) {
                result.push(guess);
            }
        }
        result.truncate(limit);
        Ok(result)
    }

    fn learn(&mut self, language: &str, word: &str) -> Result<()> {
        unsafe { self.checker(language)?.Add(&HSTRING::from(word)) }
    }
}

type Job<E> = Box<dyn FnOnce(&mut Option<E>) + Send>;

pub struct Desk<E> {
    jobs: Mutex<Option<Sender<Job<E>>>>,
    threads: Arc<()>,
    patience: Duration,
    rest: Duration,
}

impl<E: Engine> Desk<E> {
    pub fn new(patience: Duration, rest: Duration) -> Self {
        Self { jobs: Mutex::new(None), threads: Arc::new(()), patience, rest }
    }

    fn jobs(&self) -> MutexGuard<'_, Option<Sender<Job<E>>>> {
        self.jobs.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn sender(&self) -> Option<Sender<Job<E>>> {
        let mut jobs = self.jobs();
        if jobs.is_none() && Arc::strong_count(&self.threads) <= MOST_STUCK {
            let (send, receive) = channel::<Job<E>>();
            let (alive, rest) = (self.threads.clone(), self.rest);
            let work = move || {
                let mut engine = None;
                while let Ok(job) = receive.recv_timeout(rest) {
                    job(&mut engine);
                }
                drop(engine);
                drop(alive);
            };
            thread::Builder::new().name("loom-spelling".into()).spawn(work).ok()?;
            *jobs = Some(send);
        }
        jobs.clone()
    }

    fn forget(&self) {
        *self.jobs() = None;
    }

    pub fn ask<T: Send + 'static>(&self, question: impl Fn(&mut E) -> Result<T> + Send + Sync + 'static) -> Option<T> {
        let question = Arc::new(question);
        for _ in 0..2 {
            let (reply, answer) = channel();
            let asked = question.clone();
            let job: Job<E> = Box::new(move |engine| {
                for _ in 0..2 {
                    if engine.is_none() {
                        *engine = E::open().ok();
                    }
                    let Some(open) = engine else { break };
                    if let Ok(found) = asked(open) {
                        let _ = reply.send(Some(found));
                        return;
                    }
                    *engine = None;
                }
                let _ = reply.send(None);
            });
            if self.sender()?.send(job).is_err() {
                self.forget();
                continue;
            }
            match answer.recv_timeout(self.patience) {
                Ok(found) => return found,
                Err(RecvTimeoutError::Timeout) => {
                    self.forget();
                    return None;
                }
                Err(RecvTimeoutError::Disconnected) => self.forget(),
            }
        }
        None
    }

    pub fn languages(&self) -> Vec<String> {
        self.ask(E::languages).unwrap_or_default()
    }

    pub fn mistakes(&self, languages: Vec<String>, words: Vec<String>) -> Option<Vec<bool>> {
        self.ask(move |engine| words.iter().map(|word| is_mistake(engine, &languages, word)).collect())
    }

    pub fn suggestions(&self, language: String, word: String, limit: usize) -> Vec<String> {
        self.ask(move |engine| engine.suggestions(&language, &word, limit)).unwrap_or_default()
    }

    pub fn learn(&self, language: String, word: String) -> bool {
        self.ask(move |engine| engine.learn(&language, &word)).is_some()
    }
}

fn is_mistake<E: Engine>(engine: &mut E, languages: &[String], word: &str) -> Result<bool> {
    for language in languages {
        if engine.accepts(language, word)? {
            return Ok(false);
        }
    }
    Ok(!languages.is_empty())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{
        sync::atomic::{AtomicUsize, Ordering::SeqCst},
        thread::sleep,
        time::Instant,
    };
    use windows::Win32::Foundation::E_FAIL;

    const LONG: Duration = Duration::from_secs(20);

    macro_rules! counted {
        ($name:ident, $accepts:expr) => {
            static OPENED: AtomicUsize = AtomicUsize::new(0);
            static CLOSED: AtomicUsize = AtomicUsize::new(0);

            struct $name;

            impl Drop for $name {
                fn drop(&mut self) {
                    CLOSED.fetch_add(1, SeqCst);
                }
            }

            impl Engine for $name {
                fn open() -> Result<Self> {
                    OPENED.fetch_add(1, SeqCst);
                    Ok(Self)
                }

                fn languages(&mut self) -> Result<Vec<String>> {
                    Ok(vec!["en-US".into(), "ru-RU".into()])
                }

                fn accepts(&mut self, language: &str, word: &str) -> Result<bool> {
                    let accepts: fn(&str, &str) -> Result<bool> = $accepts;
                    accepts(language, word)
                }

                fn suggestions(&mut self, _: &str, word: &str, limit: usize) -> Result<Vec<String>> {
                    Ok(vec![word.to_uppercase(); limit])
                }

                fn learn(&mut self, _: &str, _: &str) -> Result<()> {
                    Err(E_FAIL.into())
                }
            }
        };
    }

    fn all(words: &[&str]) -> Vec<String> {
        words.iter().map(|word| word.to_string()).collect()
    }

    fn until(done: impl Fn() -> bool) {
        let start = Instant::now();
        while !done() {
            assert!(start.elapsed() < LONG);
            sleep(Duration::from_millis(2));
        }
    }

    #[test]
    fn a_word_is_right_when_one_of_the_languages_knows_it() {
        counted!(Words, |language, word| Ok(word.starts_with(&language[..2])));
        let desk = Desk::<Words>::new(LONG, LONG);
        assert_eq!(desk.languages(), ["en-US", "ru-RU"]);
        assert_eq!(desk.mistakes(all(&["en-US", "ru-RU"]), all(&["enough", "rust", "fox"])), Some(vec![false, false, true]));
        assert_eq!(desk.mistakes(all(&["en-US"]), all(&["enough", "rust"])), Some(vec![false, true]));
        assert_eq!(desk.mistakes(vec![], all(&["fox"])), Some(vec![false]));
        assert_eq!(desk.mistakes(all(&["en-US"]), vec![]), Some(vec![]));
        assert_eq!(desk.suggestions("en-US".into(), "fox".into(), 2), ["FOX", "FOX"]);
        assert_eq!((OPENED.load(SeqCst), CLOSED.load(SeqCst)), (1, 0));
    }

    #[test]
    fn an_error_opens_the_checker_once_more_and_then_gives_up() {
        static TIMES: AtomicUsize = AtomicUsize::new(0);
        counted!(Shaky, |_, word| if word == "dead" || TIMES.fetch_add(1, SeqCst) == 0 { Err(E_FAIL.into()) } else { Ok(false) });
        let desk = Desk::<Shaky>::new(LONG, LONG);
        assert_eq!(desk.mistakes(all(&["en-US"]), all(&["word"])), Some(vec![true]));
        assert_eq!((OPENED.load(SeqCst), CLOSED.load(SeqCst)), (2, 1));
        assert_eq!(desk.mistakes(all(&["en-US"]), all(&["dead"])), None);
        assert_eq!((OPENED.load(SeqCst), CLOSED.load(SeqCst)), (3, 3));
        assert!(!desk.learn("en-US".into(), "word".into()));
        assert_eq!(desk.mistakes(all(&["en-US"]), all(&["word"])), Some(vec![true]));
    }

    #[test]
    fn a_checker_that_hangs_is_left_behind_and_only_a_few_times() {
        static HELD: Mutex<()> = Mutex::new(());
        counted!(Stuck, |_, word| {
            if word == "hang" {
                drop(HELD.lock());
            }
            Ok(false)
        });
        let desk = Desk::<Stuck>::new(Duration::from_millis(100), LONG);
        let held = HELD.lock().unwrap();
        for _ in 0..MOST_STUCK {
            assert_eq!(desk.mistakes(all(&["en-US"]), all(&["hang"])), None);
        }
        assert_eq!(OPENED.load(SeqCst), MOST_STUCK);
        let start = Instant::now();
        assert_eq!(desk.mistakes(all(&["en-US"]), all(&["word"])), None);
        assert!(start.elapsed() < Duration::from_millis(80));
        assert_eq!(OPENED.load(SeqCst), MOST_STUCK);
        drop(held);
        until(|| CLOSED.load(SeqCst) == MOST_STUCK);
        until(|| desk.mistakes(all(&["en-US"]), all(&["word"])) == Some(vec![true]));
        assert_eq!(OPENED.load(SeqCst), MOST_STUCK + 1);
    }

    #[test]
    fn a_checker_that_panics_costs_one_answer_at_most() {
        static TIMES: AtomicUsize = AtomicUsize::new(0);
        counted!(Broken, |_, word| {
            assert!(word != "dead" && TIMES.fetch_add(1, SeqCst) > 0);
            Ok(false)
        });
        let desk = Desk::<Broken>::new(LONG, LONG);
        assert_eq!(desk.mistakes(all(&["en-US"]), all(&["word"])), Some(vec![true]));
        assert_eq!(desk.mistakes(all(&["en-US"]), all(&["dead"])), None);
        assert_eq!(desk.mistakes(all(&["en-US"]), all(&["word"])), Some(vec![true]));
        until(|| Arc::strong_count(&desk.threads) == 2);
        assert_eq!(OPENED.load(SeqCst), CLOSED.load(SeqCst) + 1);
    }

    #[test]
    fn a_resting_checker_is_closed_and_opened_again() {
        counted!(Sleepy, |_, _| Ok(false));
        let desk = Desk::<Sleepy>::new(LONG, Duration::from_millis(1));
        for round in 1..40 {
            assert_eq!(desk.mistakes(all(&["en-US"]), all(&["word"])), Some(vec![true]));
            if round % 2 == 0 {
                until(|| OPENED.load(SeqCst) == CLOSED.load(SeqCst));
            }
        }
        until(|| Arc::strong_count(&desk.threads) == 1);
        assert_eq!(OPENED.load(SeqCst), CLOSED.load(SeqCst));
        assert!(OPENED.load(SeqCst) >= 20);
    }

    #[test]
    fn many_threads_get_their_own_answers() {
        counted!(Shared, |_, word| Ok(word.len() % 2 == 0));
        let desk = Desk::<Shared>::new(LONG, LONG);
        thread::scope(|scope| {
            for size in 1..9 {
                let desk = &desk;
                scope.spawn(move || {
                    for _ in 0..200 {
                        assert_eq!(desk.mistakes(all(&["en-US"]), vec!["x".repeat(size)]), Some(vec![size % 2 == 1]));
                    }
                });
            }
        });
        assert_eq!(OPENED.load(SeqCst), 1);
        drop(desk);
        until(|| CLOSED.load(SeqCst) == 1);
    }

    #[test]
    #[ignore = "needs the English spell checker of Windows"]
    fn windows_finds_and_corrects_mistakes() {
        let desk = Desk::<System>::new(LONG, LONG);
        assert!(desk.languages().contains(&"en-US".to_owned()), "{:?}", desk.languages());
        let words = all(&["hello", "beleive", "It's", "it\u{2019}s", "Telegram", "wrold", "HELLO"]);
        assert_eq!(desk.mistakes(all(&["en-US"]), words), Some(vec![false, true, false, false, false, true, false]));
        assert_eq!(desk.suggestions("en-US".into(), "beleive".into(), 8), ["believe"]);
        assert_eq!(desk.suggestions("en-US".into(), "helo".into(), 8)[0], "hello");
        assert_eq!(desk.suggestions("en-US".into(), "wrold".into(), 1).len(), 1);
        assert_eq!(desk.mistakes(all(&["xx-XX"]), all(&["hello"])), None);
        for count in [1, 1_000] {
            let (words, start) = ((0..count).map(|n| format!("wrold{}", "abcdefghij".chars().nth(n % 10).unwrap())).collect(), Instant::now());
            assert_eq!(desk.mistakes(all(&["en-US"]), words).unwrap().len(), count);
            println!("{count} words: {:?}", start.elapsed());
        }
    }
}
