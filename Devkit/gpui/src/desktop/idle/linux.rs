use safer_ffi::prelude::*;
use std::{sync::LazyLock, time::Duration};
use x11rb::{
    connection::Connection as _,
    protocol::{screensaver::ConnectionExt as _, xproto::Window},
    rust_connection::RustConnection,
};
use zbus::blocking::{Connection, connection::Builder};

const MONITOR: &str = "org.gnome.Mutter.IdleMonitor";
const CORE: &str = "/org/gnome/Mutter/IdleMonitor/Core";
pub(super) const PATIENCE: Duration = Duration::from_millis(250);

static BUS: LazyLock<Option<Connection>> = LazyLock::new(|| Builder::session().ok()?.method_timeout(PATIENCE).build().ok());
static DISPLAY: LazyLock<Option<(RustConnection, Window)>> = LazyLock::new(|| {
    let (connection, index) = RustConnection::connect(None).ok()?;
    let root = connection.setup().roots.get(index)?.root;
    Some((connection, root))
});

fn mutter() -> Option<i64> {
    let reply = BUS.as_ref()?.call_method(Some(MONITOR), CORE, Some(MONITOR), "GetIdletime", &()).ok()?;
    reply.body().deserialize::<u64>().ok()?.try_into().ok()
}

fn screen_saver() -> Option<i64> {
    let (connection, root) = DISPLAY.as_ref()?;
    let info = connection.screensaver_query_info(*root).ok()?.reply().ok()?;
    Some(info.ms_since_user_input.into())
}

#[ffi_export]
pub fn loom_idle_mutter() -> i64 {
    mutter().or_else(super::wayland::idle).unwrap_or(-1)
}

#[ffi_export]
pub fn loom_idle_screen_saver() -> i64 {
    screen_saver().unwrap_or(-1)
}
