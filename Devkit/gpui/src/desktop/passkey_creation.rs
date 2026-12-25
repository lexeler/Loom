use loom_win32_shell::{
    hello::owned_foreground_window,
    passkey_creation::{CreatedPasskey, PasskeyRequest, cancellation, close, create, is_supported},
};
use safer_ffi::prelude::*;
use std::{
    collections::HashMap,
    sync::{LazyLock, Mutex, MutexGuard, PoisonError},
    thread,
    time::Duration,
};
use windows::{
    Win32::Foundation::{E_FAIL, ERROR_CANCELLED},
    core::{GUID, HRESULT},
};

const FIRST_PAUSE: Duration = Duration::from_millis(100);

type Reply = extern "C" fn(u32, i32, usize, usize);

#[derive(Clone, Copy, PartialEq)]
struct Creation {
    cancellation: GUID,
    stopped: bool,
}

#[derive(Default)]
struct Creations {
    open: HashMap<u32, Creation>,
    created: HashMap<u32, CreatedPasskey>,
}

#[derive_ReprC]
#[repr(C)]
pub struct LoomPasskeyOptions {
    user_verification: u32,
    attestation: u32,
    timeout: u32,
    resident_key: bool,
}

static CREATIONS: LazyLock<Mutex<Creations>> = LazyLock::new(Mutex::default);

fn creations() -> MutexGuard<'static, Creations> {
    CREATIONS.lock().unwrap_or_else(PoisonError::into_inner)
}

fn cancelled() -> HRESULT {
    ERROR_CANCELLED.to_hresult()
}

fn run(id: u32, make: impl FnOnce() -> Result<CreatedPasskey, HRESULT>, reply: Reply) {
    let is_wanted = creations().open.get(&id).is_some_and(|creation| !creation.stopped);
    let made = if is_wanted { make() } else { Err(cancelled()) };
    let (status, credential, attestation) = {
        let mut creations = creations();
        creations.open.remove(&id);
        match made {
            Ok(passkey) => {
                let lengths = (0, passkey.credential.len(), passkey.attestation.len());
                creations.created.insert(id, passkey);
                lengths
            }
            Err(status) => (if status.is_err() { status.0 } else { E_FAIL.0 }, 0, 0),
        }
    };
    reply(id, status, credential, attestation);
    creations().created.remove(&id);
}

fn start(id: u32, cancellation: GUID, make: impl FnOnce() -> Result<CreatedPasskey, HRESULT> + Send + 'static, reply: Reply) -> bool {
    {
        let mut creations = creations();
        if creations.open.contains_key(&id) {
            return false;
        }
        creations.open.insert(id, Creation { cancellation, stopped: false });
    }
    let is_started = thread::Builder::new().name("loom-passkey".into()).spawn(move || run(id, make, reply)).is_ok();
    if !is_started {
        creations().open.remove(&id);
    }
    is_started
}

fn stop(id: u32, close: impl Fn(&GUID) + Send + 'static) {
    let stopping = {
        let mut creations = creations();
        let Some(creation) = creations.open.get_mut(&id).filter(|creation| !creation.stopped) else { return };
        creation.stopped = true;
        *creation
    };
    let _ = thread::Builder::new().name("loom-passkey-stop".into()).spawn(move || {
        let mut pause = FIRST_PAUSE;
        while creations().open.get(&id) == Some(&stopping) {
            close(&stopping.cancellation);
            thread::sleep(pause);
            pause *= 2;
        }
    });
}

#[ffi_export]
pub fn loom_passkey_supported() -> bool {
    is_supported()
}

#[ffi_export]
pub fn loom_passkey_create(
    id: u32,
    window: u64,
    relying_party: char_p::Ref<'_>,
    user: c_slice::Ref<'_, u8>,
    user_name: char_p::Ref<'_>,
    client_data: char_p::Ref<'_>,
    hash_algorithm: char_p::Ref<'_>,
    algorithms: c_slice::Ref<'_, i32>,
    options: LoomPasskeyOptions,
    reply: extern "C" fn(u32, i32, usize, usize),
) -> bool {
    let Ok(cancellation) = cancellation() else { return false };
    let request = PasskeyRequest {
        relying_party: relying_party.to_string(),
        user: user.to_vec(),
        user_name: user_name.to_string(),
        client_data: client_data.to_bytes().to_vec(),
        hash_algorithm: hash_algorithm.to_string(),
        algorithms: algorithms.to_vec(),
        resident_key: options.resident_key,
        user_verification: options.user_verification,
        attestation: options.attestation,
        timeout: options.timeout,
    };
    let make = move || {
        let owner = owned_foreground_window(window).ok_or_else(cancelled)?;
        create(owner, &request, &cancellation).map_err(|error| error.code())
    };
    start(id, cancellation, make, reply)
}

#[ffi_export]
pub fn loom_passkey_take(id: u32, mut bytes: c_slice::Mut<'_, u8>) -> bool {
    let Some(passkey) = creations().created.remove(&id) else { return false };
    let joined = [passkey.credential, passkey.attestation].concat();
    let fits = joined.len() == bytes.len();
    if fits {
        bytes.copy_from_slice(&joined);
    }
    fits
}

#[ffi_export]
pub fn loom_passkey_stop(id: u32) {
    stop(id, close);
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{
        sync::mpsc::{Receiver, Sender, channel},
        time::Instant,
    };
    use winsafe::HWND;

    type Answer = (i32, Option<Vec<u8>>);

    const WAIT: Duration = Duration::from_secs(10);

    static ANSWERS: LazyLock<Mutex<HashMap<u32, Sender<Answer>>>> = LazyLock::new(Mutex::default);

    extern "C" fn answered(id: u32, status: i32, credential: usize, attestation: usize) {
        let mut bytes = vec![0; credential + attestation];
        let is_taken = loom_passkey_take(id, bytes.as_mut_slice().into());
        let answers = ANSWERS.lock().unwrap();
        answers[&id].send((status, is_taken.then_some(bytes))).unwrap();
    }

    fn answers(id: u32) -> Receiver<Answer> {
        let (send, receive) = channel();
        ANSWERS.lock().unwrap().insert(id, send);
        receive
    }

    fn passkey() -> CreatedPasskey {
        CreatedPasskey { credential: vec![1, 2], attestation: vec![7, 1, 2] }
    }

    #[test]
    fn a_window_of_another_program_gets_no_dialog() {
        let receive = answers(1);
        let text = |value: &str| char_p::Box::try_from(value.to_owned()).unwrap();
        let (party, name, data, hash) = (text("telegram.org"), text("Test"), text("{}"), text("SHA-256"));
        let desktop = HWND::GetDesktopWindow().ptr() as u64;
        let options = LoomPasskeyOptions { user_verification: 2, attestation: 1, timeout: 1_000, resident_key: true };
        assert!(loom_passkey_create(1, desktop, party.as_ref(), [1_u8][..].into(), name.as_ref(), data.as_ref(), hash.as_ref(), [-7_i32][..].into(), options, answered));
        assert_eq!(receive.recv_timeout(WAIT).unwrap(), (cancelled().0, None));
    }

    #[test]
    fn a_created_passkey_can_be_taken_once_while_it_is_reported() {
        let receive = answers(2);
        assert!(start(2, GUID::from_u128(2), || Ok(passkey()), answered));
        assert_eq!(receive.recv_timeout(WAIT).unwrap(), (0, Some(vec![1, 2, 7, 1, 2])));
        assert!(!loom_passkey_take(2, [0_u8; 5].as_mut_slice().into()));
    }

    #[test]
    fn an_error_keeps_its_status() {
        let receive = answers(3);
        assert!(start(3, GUID::from_u128(3), || Err(HRESULT(0x8009_0036_u32 as i32)), answered));
        assert_eq!(receive.recv_timeout(WAIT).unwrap(), (0x8009_0036_u32 as i32, None));
        assert!(start(3, GUID::from_u128(3), || Err(HRESULT(0)), answered));
        assert_eq!(receive.recv_timeout(WAIT).unwrap(), (E_FAIL.0, None));
    }

    #[test]
    fn stopping_asks_less_and_less_often_until_the_dialog_has_closed() {
        let receive = answers(4);
        let (open, opened) = channel();
        let (ask, asked) = channel();
        let make = move || {
            open.send(()).unwrap();
            for _ in 0..4 {
                assert_eq!(asked.recv_timeout(WAIT), Ok(GUID::from_u128(4)));
            }
            Err(cancelled())
        };
        assert!(start(4, GUID::from_u128(4), make, answered));
        assert!(!start(4, GUID::from_u128(5), || Ok(passkey()), answered));
        opened.recv_timeout(WAIT).unwrap();
        let stopped = Instant::now();
        stop(4, move |cancellation| {
            let _ = ask.send(*cancellation);
        });
        stop(4, |_| panic!("stopped twice"));
        assert_eq!(receive.recv_timeout(WAIT).unwrap(), (cancelled().0, None));
        assert!(stopped.elapsed() >= FIRST_PAUSE * 7);
        assert!(receive.recv_timeout(FIRST_PAUSE * 3).is_err());
        loom_passkey_stop(4);
    }

    #[test]
    fn a_creation_stopped_before_its_turn_opens_no_dialog() {
        let receive = answers(5);
        creations().open.insert(5, Creation { cancellation: GUID::from_u128(5), stopped: true });
        run(5, || panic!("opened"), answered);
        assert_eq!(receive.recv_timeout(WAIT).unwrap(), (cancelled().0, None));
        assert!(!creations().open.contains_key(&5));
    }
}