#[cfg(target_os = "macos")]
use safer_ffi::prelude::*;
#[cfg(not(target_os = "macos"))]
use std::sync::Once;
use std::sync::atomic::{AtomicBool, Ordering};

static RUNNING: AtomicBool = AtomicBool::new(false);
static CHANGED: AtomicBool = AtomicBool::new(false);

pub fn is_running() -> bool {
    RUNNING.load(Ordering::SeqCst)
}

pub fn changed() -> bool {
    CHANGED.swap(false, Ordering::SeqCst)
}

fn report(running: bool) {
    if RUNNING.swap(running, Ordering::SeqCst) != running {
        CHANGED.store(true, Ordering::SeqCst);
        #[cfg(target_os = "linux")]
        super::assistive::notify_access_changed();
        super::window::loom_host_signal();
    }
}

pub fn watch() {
    #[cfg(not(target_os = "macos"))]
    {
        static STARTED: Once = Once::new();
        STARTED.call_once(system::start);
    }
}

#[cfg(target_os = "macos")]
#[ffi_export]
pub fn loom_screen_reader_changed(running: bool) {
    report(running);
}

#[cfg(target_os = "windows")]
mod system {
    use loom_win32_shell::assistive::{AssistiveWatch, screen_reader_is_running};
    use std::sync::OnceLock;

    pub fn start() {
        static WATCH: OnceLock<Option<AssistiveWatch>> = OnceLock::new();
        if WATCH.get_or_init(|| AssistiveWatch::start(|| super::report(screen_reader_is_running()))).is_some() {
            super::report(screen_reader_is_running());
        }
    }
}

#[cfg(target_os = "linux")]
mod system {
    use futures::{StreamExt, stream};
    use std::{thread, time::Duration};
    use zbus::{connection::Builder, fdo::PropertiesProxy, zvariant::OwnedValue};

    const SERVICE: &str = "org.a11y.Bus";
    const PATH: &str = "/org/a11y/bus";
    const STATUS: &str = "org.a11y.Status";

    fn flag(answer: zbus::fdo::Result<OwnedValue>) -> bool {
        answer.is_ok_and(|value| matches!(bool::try_from(value), Ok(true)))
    }

    async fn observe() -> zbus::Result<()> {
        let connection = Builder::session()?.method_timeout(Duration::from_secs(3)).build().await?;
        let status = PropertiesProxy::builder(&connection).destination(SERVICE)?.path(PATH)?.build().await?;
        let changes = status.receive_properties_changed_with_args(&[(0, STATUS)]).await?.map(|_| false);
        let owners = status.inner().receive_owner_changed().await?.map(|_| true);
        let mut events = stream::select(changes, owners);
        loop {
            super::report(flag(status.get(STATUS.try_into()?, "ScreenReaderEnabled").await));
            match events.next().await {
                Some(true) => super::report(false),
                Some(false) => {}
                None => return Ok(()),
            }
        }
    }

    pub fn start() {
        _ = thread::Builder::new().name("loom-screen-reader".into()).spawn(|| {
            _ = zbus::block_on(observe());
            super::report(false);
        });
    }

    #[cfg(test)]
    mod tests {
        use super::*;
        use crate::desktop::{assistive::{loom_assistive_observe, loom_assistive_screen_reader, loom_assistive_stop}, media::tests::exclusive};
        use std::{env, process::Command, sync::{OnceLock, mpsc}};
        use zbus::{blocking::connection, fdo::Error, zvariant::Value};

        static CHANGES: OnceLock<mpsc::Sender<bool>> = OnceLock::new();

        struct Status(bool);

        #[zbus::interface(name = "org.a11y.Status")]
        impl Status {
            #[zbus(property)]
            fn screen_reader_enabled(&self) -> bool {
                self.0
            }

            #[zbus(property)]
            fn set_screen_reader_enabled(&mut self, on: bool) {
                self.0 = on;
            }
        }

        extern "C" fn changed() {
            CHANGES.get().unwrap().send(loom_assistive_screen_reader()).unwrap();
        }

        #[test]
        #[ignore = "requires dbus-run-session"]
        fn the_reader_of_the_bus_is_reported_until_the_watch_stops() {
            if env::var_os("LOOM_READER_BUS").is_none() {
                let (_, module) = module_path!().split_once("::").unwrap();
                let status = Command::new("dbus-run-session")
                    .arg("--")
                    .arg(env::current_exe().unwrap())
                    .args(["--ignored", "--exact"])
                    .arg(format!("{module}::the_reader_of_the_bus_is_reported_until_the_watch_stops"))
                    .env("LOOM_READER_BUS", "1")
                    .status()
                    .unwrap();
                return assert!(status.success());
            }
            let _guard = exclusive();
            let (tx, rx) = mpsc::channel();
            CHANGES.set(tx).unwrap();
            let next = || rx.recv_timeout(Duration::from_secs(5));
            let service = connection::Builder::session().unwrap().serve_at(PATH, Status(true)).unwrap().name(SERVICE).unwrap().build().unwrap();
            let turn = |on: bool| {
                let client = zbus::blocking::Connection::session().unwrap();
                let status = zbus::blocking::fdo::PropertiesProxy::builder(&client).destination(SERVICE).unwrap().path(PATH).unwrap().build().unwrap();
                status.set(STATUS.try_into().unwrap(), "ScreenReaderEnabled", Value::from(on)).unwrap();
            };
            assert!(!loom_assistive_screen_reader());
            assert!(loom_assistive_observe(changed));
            assert_eq!(next(), Ok(true));
            turn(false);
            assert_eq!(next(), Ok(false));
            turn(true);
            assert_eq!(next(), Ok(true));
            assert!(service.release_name(SERVICE).unwrap());
            assert_eq!(next(), Ok(false));
            service.request_name(SERVICE).unwrap();
            assert_eq!(next(), Ok(true));
            loom_assistive_stop();
            turn(false);
            assert!(rx.recv_timeout(Duration::from_secs(1)).is_err());
            assert!(!loom_assistive_screen_reader());
        }

        #[test]
        fn only_a_clear_yes_means_that_a_screen_reader_runs() {
            let answer = |value: Value<'static>| flag(Ok(value.try_to_owned().unwrap()));
            assert!(answer(Value::Bool(true)));
            assert!(!answer(Value::Bool(false)));
            assert!(!answer(Value::U32(1)));
            assert!(!answer(Value::from("true")));
            assert!(!flag(Err(Error::ServiceUnknown("gone".into()))));
        }
    }
}
