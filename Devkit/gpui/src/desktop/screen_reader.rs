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
        use zbus::{fdo::Error, zvariant::Value};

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
