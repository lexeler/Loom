use super::{activation, parent};
use safer_ffi::prelude::*;
use std::{
    collections::HashMap,
    sync::{Mutex, MutexGuard, PoisonError},
    thread,
    time::Duration,
};
use zbus::{
    blocking::{Connection, MessageIterator, Proxy, connection::Builder, fdo::DBusProxy},
    message::{Message, Type},
    proxy::MethodFlags,
    zvariant::OwnedValue,
};

const BUS: &str = "org.freedesktop.DBus";
const PROPERTIES: &str = "org.freedesktop.DBus.Properties";
const SERVICE: &str = "org.gnome.NautilusPreviewer";
const INTERFACE: &str = "org.gnome.NautilusPreviewer2";
const PATH: &str = "/org/gnome/NautilusPreviewer";
const INVALID: &str = "org.freedesktop.DBus.Error.InvalidArgs";
const PATIENCE: Duration = Duration::from_secs(10);

static PREVIEWER: Mutex<Option<Connection>> = Mutex::new(None);

fn lock() -> MutexGuard<'static, Option<Connection>> {
    PREVIEWER.lock().unwrap_or_else(PoisonError::into_inner)
}

fn visibility(message: &Message) -> Option<bool> {
    let header = message.header();
    if message.message_type() != Type::Signal {
        return None;
    }
    match header.member()?.as_str() {
        "PropertiesChanged" if header.path()?.as_str() == PATH => {
            let (interface, changed, _): (String, HashMap<String, OwnedValue>, Vec<String>) = message.body().deserialize().ok()?;
            changed.get("Visible").filter(|_| interface == INTERFACE).and_then(|visible| visible.downcast_ref().ok())
        }
        "NameOwnerChanged" if header.sender()?.as_str() == BUS => {
            let (name, old, _): (String, String, String) = message.body().deserialize().ok()?;
            (name == SERVICE && !old.is_empty()).then_some(false)
        }
        _ => None,
    }
}

fn connect(connection: Connection, changed: extern "C" fn(bool)) -> zbus::Result<()> {
    let messages = MessageIterator::from(&connection);
    let bus = DBusProxy::new(&connection)?;
    let rules = [
        format!("type='signal',sender='{SERVICE}',path='{PATH}',interface='{PROPERTIES}',member='PropertiesChanged',arg0='{INTERFACE}'"),
        format!("type='signal',sender='{BUS}',interface='{BUS}',member='NameOwnerChanged',arg0='{SERVICE}'"),
    ];
    for rule in &rules {
        bus.add_match_rule(rule.as_str().try_into()?)?;
    }
    *lock() = Some(connection);
    thread::Builder::new().name("loom-previewer".into()).spawn(move || {
        for message in messages {
            let Ok(message) = message else { break };
            if let Some(visible) = visibility(&message) {
                changed(visible);
            }
        }
        lock().take();
        changed(false);
    })?;
    Ok(())
}

fn show(connection: &Connection, uri: &str) -> bool {
    let parent = parent::or_window("");
    let token = activation::token().unwrap_or_default();
    let recent = connection.call_method(Some(SERVICE), PATH, Some(INTERFACE), "ShowFile", &(uri, &parent, false, token));
    match recent {
        Err(zbus::Error::MethodError(name, ..)) if name.as_str() == INVALID => {
            connection.call_method(Some(SERVICE), PATH, Some(INTERFACE), "ShowFile", &(uri, &parent, false)).is_ok()
        }
        reply => reply.is_ok(),
    }
}

fn hide(connection: &Connection) -> zbus::Result<()> {
    let proxy = Proxy::new(connection, SERVICE, PATH, INTERFACE)?;
    proxy.call_with_flags::<_, _, ()>("Close", MethodFlags::NoAutoStart.into(), &()).map(|_| ())
}

#[ffi_export]
pub fn loom_previewer_connect(changed: extern "C" fn(bool)) -> bool {
    lock().is_none()
        && Builder::session().and_then(|builder| builder.method_timeout(PATIENCE).build()).and_then(|connection| connect(connection, changed)).is_ok()
}

#[ffi_export]
pub fn loom_previewer_show(uri: char_p::Ref<'_>) -> bool {
    let connection = lock().clone();
    connection.is_some_and(|connection| show(&connection, uri.to_str()))
}

#[ffi_export]
pub fn loom_previewer_hide() {
    let connection = lock().clone();
    if let Some(connection) = connection {
        let _ = hide(&connection);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use zbus::zvariant::Value;

    fn changed(path: &'static str, interface: &str, values: &[(&str, Value<'_>)]) -> Message {
        let values: HashMap<_, _> = values.iter().map(|(name, value)| (*name, value)).collect();
        Message::signal(path, PROPERTIES, "PropertiesChanged").unwrap().sender(":1.4").unwrap().build(&(interface, values, Vec::<&str>::new())).unwrap()
    }

    fn owner(sender: &'static str, name: &str, old: &str) -> Message {
        Message::signal("/org/freedesktop/DBus", BUS, "NameOwnerChanged").unwrap().sender(sender).unwrap().build(&(name, old, "")).unwrap()
    }

    #[test]
    fn the_window_of_the_previewer_is_followed() {
        for visible in [true, false] {
            assert_eq!(visibility(&changed(PATH, INTERFACE, &[("Visible", visible.into())])), Some(visible));
        }
        assert_eq!(visibility(&changed(PATH, INTERFACE, &[("ParentHandle", "x11:0".into())])), None);
        assert_eq!(visibility(&changed(PATH, INTERFACE, &[("Visible", "yes".into())])), None);
        assert_eq!(visibility(&changed(PATH, "org.example.Other", &[("Visible", true.into())])), None);
        assert_eq!(visibility(&changed("/org/example", INTERFACE, &[("Visible", true.into())])), None);
    }

    #[test]
    fn a_previewer_that_ends_has_no_window() {
        assert_eq!(visibility(&owner(BUS, SERVICE, ":1.4")), Some(false));
        assert_eq!(visibility(&owner(BUS, SERVICE, "")), None);
        assert_eq!(visibility(&owner(BUS, "org.example.Other", ":1.4")), None);
        assert_eq!(visibility(&owner(":1.9", SERVICE, ":1.4")), None);
    }

    struct Previewer(std::sync::Arc<Mutex<Vec<String>>>);

    #[zbus::interface(name = "org.gnome.NautilusPreviewer2")]
    impl Previewer {
        fn show_file(&self, uri: &str, _parent: &str, _toggle: bool, _activation_token: &str) {
            self.0.lock().unwrap().push(format!("show:{uri}"));
        }

        fn close(&self) {
            self.0.lock().unwrap().push("close".into());
        }
    }

    #[test]
    #[ignore = "requires dbus-run-session"]
    fn hiding_the_window_reaches_the_previewer() {
        let Some(parent_bus) = std::env::var_os("LOOM_PREVIEWER_PARENT_BUS") else {
            let (_, module) = module_path!().split_once("::").unwrap();
            let status = std::process::Command::new("dbus-run-session")
                .arg("--").arg(std::env::current_exe().unwrap())
                .args(["--ignored", "--exact"])
                .arg(format!("{module}::hiding_the_window_reaches_the_previewer"))
                .env("LOOM_PREVIEWER_PARENT_BUS", std::env::var_os("DBUS_SESSION_BUS_ADDRESS").unwrap_or_default())
                .env_remove("DBUS_SESSION_BUS_ADDRESS").status().unwrap();
            assert!(status.success());
            return;
        };
        let address = std::env::var_os("DBUS_SESSION_BUS_ADDRESS").unwrap();
        assert!(!address.is_empty() && address != parent_bus);
        let calls = std::sync::Arc::new(Mutex::new(Vec::new()));
        let service = Builder::session().unwrap().name(SERVICE).unwrap()
            .serve_at(PATH, Previewer(calls.clone())).unwrap().build().unwrap();
        let connection = Builder::session().unwrap().method_timeout(PATIENCE).build().unwrap();
        let uri = "file:///tmp/report.pdf";
        assert!(show(&connection, uri));
        *lock() = Some(connection.clone());
        loom_previewer_hide();
        lock().take();
        assert_eq!(*calls.lock().unwrap(), [format!("show:{uri}"), "close".into()]);
        service.release_name(SERVICE).unwrap();
        assert!(hide(&connection).is_err());
        assert_eq!(calls.lock().unwrap().len(), 2);
    }
}
