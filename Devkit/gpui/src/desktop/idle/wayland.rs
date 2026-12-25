use super::linux::PATIENCE;
use std::{
    sync::{
        Arc, LazyLock, Mutex, MutexGuard, PoisonError,
        mpsc::{Sender, channel},
    },
    thread,
    time::{Duration, Instant},
};
use wayland_client::{
    Connection, Dispatch, Proxy, QueueHandle, delegate_noop,
    globals::{GlobalListContents, registry_queue_init},
    protocol::{
        wl_registry::{self, WlRegistry},
        wl_seat::WlSeat,
    },
};
use wayland_protocols::ext::idle_notify::v1::client::{
    ext_idle_notification_v1::{self, ExtIdleNotificationV1},
    ext_idle_notifier_v1::ExtIdleNotifierV1,
};

const TIMEOUT: u32 = 5000;

#[derive(Clone, Copy)]
enum Input {
    Unknown,
    Recent,
    Last(Instant),
}

struct Watcher(Arc<Mutex<Input>>);

static INPUT: LazyLock<Arc<Mutex<Input>>> = LazyLock::new(|| {
    let input = Arc::new(Mutex::new(Input::Unknown));
    let mut watcher = Watcher(input.clone());
    let (ready, started) = channel();
    let _ = thread::Builder::new().name("loom-idle".into()).spawn(move || {
        watcher.watch(ready);
        *lock(&watcher.0) = Input::Unknown;
    });
    let _ = started.recv_timeout(PATIENCE);
    input
});

fn lock(input: &Mutex<Input>) -> MutexGuard<'_, Input> {
    input.lock().unwrap_or_else(PoisonError::into_inner)
}

impl Watcher {
    fn watch(&mut self, ready: Sender<()>) -> Option<()> {
        let connection = Connection::connect_to_env().ok()?;
        let (globals, mut queue) = registry_queue_init::<Self>(&connection).ok()?;
        let handle = queue.handle();
        let seat: WlSeat = globals.bind(&handle, 1..=1, ()).ok()?;
        let notifier: ExtIdleNotifierV1 = globals.bind(&handle, 1..=2, ()).ok()?;
        if notifier.version() >= 2 {
            notifier.get_input_idle_notification(TIMEOUT, &seat, &handle, ());
        } else {
            notifier.get_idle_notification(TIMEOUT, &seat, &handle, ());
        }
        *lock(&self.0) = Input::Recent;
        ready.send(()).ok()?;
        while queue.blocking_dispatch(self).is_ok() {}
        None
    }
}

delegate_noop!(Watcher: ignore WlSeat);
delegate_noop!(Watcher: ExtIdleNotifierV1);

impl Dispatch<WlRegistry, GlobalListContents> for Watcher {
    fn event(_: &mut Self, _: &WlRegistry, _: wl_registry::Event, _: &GlobalListContents, _: &Connection, _: &QueueHandle<Self>) {}
}

impl Dispatch<ExtIdleNotificationV1, ()> for Watcher {
    fn event(watcher: &mut Self, _: &ExtIdleNotificationV1, event: ext_idle_notification_v1::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {
        *lock(&watcher.0) = match event {
            ext_idle_notification_v1::Event::Idled => Input::Last(Instant::now()),
            _ => Input::Recent,
        };
    }
}

fn milliseconds(input: Input, now: Instant) -> Option<i64> {
    match input {
        Input::Unknown => None,
        Input::Recent => Some(0),
        Input::Last(idled) => (now.saturating_duration_since(idled).as_millis() + u128::from(TIMEOUT)).try_into().ok(),
    }
}

pub fn idle() -> Option<i64> {
    milliseconds(*lock(&INPUT), Instant::now())
}

#[cfg(test)]
mod tests {
    use super::{Input, idle, milliseconds};
    use std::{
        env,
        error::Error,
        thread,
        time::{Duration, Instant},
    };
    use wayland_client::{
        Connection, Dispatch, QueueHandle, delegate_noop,
        globals::{GlobalListContents, registry_queue_init},
        protocol::wl_registry::{self, WlRegistry},
    };
    use wayland_protocols_wlr::virtual_pointer::v1::client::{
        zwlr_virtual_pointer_manager_v1::ZwlrVirtualPointerManagerV1,
        zwlr_virtual_pointer_v1::ZwlrVirtualPointerV1,
    };

    struct Mouse;

    delegate_noop!(Mouse: ZwlrVirtualPointerManagerV1);
    delegate_noop!(Mouse: ZwlrVirtualPointerV1);

    impl Dispatch<WlRegistry, GlobalListContents> for Mouse {
        fn event(_: &mut Self, _: &WlRegistry, _: wl_registry::Event, _: &GlobalListContents, _: &Connection, _: &QueueHandle<Self>) {}
    }

    fn move_pointer() -> Result<(), Box<dyn Error>> {
        let connection = Connection::connect_to_env()?;
        let (globals, queue) = registry_queue_init::<Mouse>(&connection)?;
        let managers: ZwlrVirtualPointerManagerV1 = globals.bind(&queue.handle(), 1..=2, ())?;
        let pointer = managers.create_virtual_pointer(None, &queue.handle(), ());
        connection.roundtrip()?;
        pointer.motion_absolute(0, 10, 10, 100, 100);
        pointer.frame();
        connection.roundtrip()?;
        pointer.motion_absolute(0, 90, 90, 100, 100);
        pointer.frame();
        connection.roundtrip()?;
        Ok(())
    }

    #[test]
    fn a_pause_counts_from_the_last_input() {
        let now = Instant::now();
        assert_eq!(milliseconds(Input::Unknown, now), None);
        assert_eq!(milliseconds(Input::Recent, now), Some(0));
        assert_eq!(milliseconds(Input::Last(now), now), Some(5000));
        assert_eq!(milliseconds(Input::Last(now), now + Duration::from_millis(1234)), Some(6234));
        assert_eq!(milliseconds(Input::Last(now + Duration::from_millis(250)), now), Some(5000));
    }

    fn within(time: Duration, done: impl Fn(i64) -> bool) -> bool {
        let end = Instant::now() + time;
        while !idle().is_some_and(&done) && Instant::now() < end {
            thread::sleep(Duration::from_millis(20));
        }
        idle().is_some_and(done)
    }

    #[test]
    #[ignore = "requires a private headless sway and GPUI_TEST_ISOLATED_DISPLAY=$WAYLAND_DISPLAY"]
    fn input_in_another_program_ends_a_pause() -> Result<(), Box<dyn Error>> {
        assert_eq!(env::var("GPUI_TEST_ISOLATED_DISPLAY")?, env::var("WAYLAND_DISPLAY")?);
        assert_eq!(idle(), Some(0));
        assert!(within(Duration::from_secs(10), |time| time > 5200));
        move_pointer()?;
        assert!(within(Duration::from_secs(2), |time| time == 0));
        Ok(())
    }
}
