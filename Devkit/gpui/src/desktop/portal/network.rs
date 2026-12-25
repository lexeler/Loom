use std::collections::HashMap;
use zbus::{message::Message, zvariant::Value};

pub const INTERFACE: &str = "org.freedesktop.portal.NetworkMonitor";
const BODY_LIMIT: usize = 4 << 10;

pub async fn status(connection: &zbus::Connection, generation: u64) -> Option<(bool, bool, u32)> {
    let message = connection
        .call_method(
            Some(super::SERVICE),
            super::PATH,
            Some(INTERFACE),
            "GetStatus",
            &(),
        )
        .await
        .ok()?;
    if !super::current(connection, generation, &message) {
        return None;
    }
    read(&message)
}

fn read(message: &Message) -> Option<(bool, bool, u32)> {
    let body = message.body();
    if body.data().len() > BODY_LIMIT {
        return None;
    }
    let fields: HashMap<&str, Value> = body.deserialize().ok()?;
    let Value::Bool(available) = fields.get("available")? else {
        return None;
    };
    let Value::Bool(metered) = fields.get("metered")? else {
        return None;
    };
    let Value::U32(connectivity @ 1..=4) = fields.get("connectivity")? else {
        return None;
    };
    Some((*available, *metered, *connectivity))
}

#[cfg(test)]
mod tests {
    use super::{BODY_LIMIT, INTERFACE, read};
    use std::collections::HashMap;
    use zbus::{message::Message, zvariant::Value};

    fn status(values: &[(&str, Value<'_>)]) -> Option<(bool, bool, u32)> {
        let fields: HashMap<_, _> = values.iter().map(|(key, value)| (*key, value)).collect();
        let request = Message::method_call(super::super::PATH, "GetStatus")
            .ok()?
            .interface(INTERFACE)
            .ok()?
            .build(&())
            .ok()?;
        let reply = Message::method_return(&request.header())
            .ok()?
            .build(&fields)
            .ok()?;
        read(&reply)
    }

    #[test]
    fn status_preserves_availability_cost_and_connectivity() {
        for connectivity in 1..=4u32 {
            let fields = [
                ("available", Value::Bool(connectivity != 1)),
                ("metered", Value::Bool(true)),
                ("connectivity", Value::U32(connectivity)),
                ("extension", Value::U32(0)),
            ];
            assert_eq!(
                status(&fields),
                Some((connectivity != 1, true, connectivity))
            );
        }
    }

    #[test]
    fn partial_or_invalid_status_is_unknown() {
        let mut fields = [
            ("available", Value::Bool(true)),
            ("metered", Value::Bool(false)),
            ("connectivity", Value::U32(4)),
            ("extension", Value::from("a".repeat(BODY_LIMIT))),
        ];
        assert_eq!(status(&fields[..3]), Some((true, false, 4)));
        assert_eq!(status(&fields), None);
        assert_eq!(status(&fields[..2]), None);
        assert_eq!(status(&fields[1..3]), None);
        for invalid in [Value::U32(0), Value::U32(5), Value::I32(1)] {
            fields[2].1 = invalid;
            assert_eq!(status(&fields[..3]), None);
        }
        fields[2].1 = Value::U32(4);
        fields[1].1 = Value::U32(0);
        assert_eq!(status(&fields[..3]), None);
    }
}

#[cfg(test)]
mod session_tests {
    use super::super::{
        LoomLocation, PATH, SERVICE, loom_portal_connect, loom_portal_network,
        loom_portal_network_observe, portal,
    };
    use futures::channel::oneshot;
    use safer_ffi::prelude::char_p;
    use std::{
        collections::HashMap,
        env,
        process::Command,
        sync::{Arc, Mutex, OnceLock, mpsc},
        time::Duration,
    };
    use zbus::{
        blocking::{Connection, connection::Builder},
        fdo,
        zvariant::OwnedValue,
    };

    type Status = (bool, bool, u32);
    #[derive(Clone)]
    struct Monitor {
        state: Arc<Mutex<Option<Status>>>,
        delay: Arc<Mutex<Option<oneshot::Receiver<()>>>>,
    }

    #[zbus::interface(name = "org.freedesktop.portal.NetworkMonitor")]
    impl Monitor {
        async fn get_status(&self) -> fdo::Result<HashMap<String, OwnedValue>> {
            let delay = self.delay.lock().unwrap().take();
            if let Some(resume) = delay {
                record(Received::Started);
                resume.await.expect("resume the delayed response");
            }
            let Some((available, metered, connectivity)) = *self.state.lock().unwrap() else {
                return Err(fdo::Error::Failed("No status".into()));
            };
            Ok(HashMap::from([
                ("available".into(), available.into()),
                ("metered".into(), metered.into()),
                ("connectivity".into(), connectivity.into()),
            ]))
        }
    }

    #[derive(Debug, PartialEq)]
    enum Received {
        Started,
        Changed,
        Reply(u32, Option<Status>),
    }

    static EVENTS: OnceLock<mpsc::Sender<Received>> = OnceLock::new();

    fn record(message: Received) {
        if let Some(tx) = EVENTS.get() {
            let _ = tx.send(message);
        }
    }

    extern "C" fn event(_: u32, _: u32, _: u32, _: char_p::Raw) {}

    extern "C" fn changed() {
        record(Received::Changed);
    }

    extern "C" fn located(_: char_p::Raw, _: LoomLocation) {}

    extern "C" fn reply(id: u32, known: bool, available: bool, metered: bool, connectivity: u32) {
        record(Received::Reply(
            id,
            known.then_some((available, metered, connectivity)),
        ));
    }

    struct Session {
        service: Connection,
        monitor: Monitor,
        rx: mpsc::Receiver<Received>,
    }

    fn private_session(test: &str) -> Option<Session> {
        let address = env::var_os("DBUS_SESSION_BUS_ADDRESS").unwrap_or_default();
        let Some(parent) = env::var_os("LOOM_NETWORK_PARENT_BUS") else {
            let (_, module) = module_path!().split_once("::").unwrap();
            let status = Command::new("dbus-run-session")
                .arg("--")
                .arg(env::current_exe().unwrap())
                .args(["--ignored", "--exact"])
                .arg(format!("{module}::{test}"))
                .env("LOOM_NETWORK_PARENT_BUS", address)
                .env_remove("DBUS_SESSION_BUS_ADDRESS")
                .status()
                .unwrap();
            assert!(status.success());
            return None;
        };
        assert!(!address.is_empty() && address != parent);
        let monitor = Monitor {
            state: Arc::new(Mutex::new(Some((true, false, 4)))),
            delay: Arc::new(Mutex::new(None)),
        };
        let service = Builder::session()
            .unwrap()
            .name(SERVICE)
            .unwrap()
            .serve_at(PATH, monitor.clone())
            .unwrap()
            .build()
            .unwrap();
        let (tx, rx) = mpsc::channel();
        EVENTS.set(tx).unwrap();
        Some(Session {
            service,
            monitor,
            rx,
        })
    }

    #[test]
    #[ignore = "requires dbus-run-session"]
    fn network_monitor_round_trip() {
        let Some(Session {
            service,
            monitor: Monitor { state, delay },
            rx,
        }) = private_session("network_monitor_round_trip")
        else {
            return;
        };
        let next = || rx.recv_timeout(Duration::from_secs(5)).unwrap();
        loom_portal_network(16, reply);
        assert_eq!(next(), Received::Reply(16, None));
        assert!(!loom_portal_network_observe(changed));
        assert!(loom_portal_connect(event, located));
        let signals = portal(|p| std::mem::take(&mut p.network_signals)).unwrap();
        assert!(!loom_portal_network_observe(changed));
        assert_eq!(portal(|p| p.network_changed.is_none()), Some(true));
        loom_portal_network(23, reply);
        assert_eq!(next(), Received::Reply(23, Some((true, false, 4))));
        portal(|p| p.network_signals = signals);
        assert!(loom_portal_network_observe(changed));

        service
            .emit_signal(None::<&str>, PATH, super::INTERFACE, "changed", &true)
            .unwrap();
        loom_portal_network(17, reply);
        assert_eq!(next(), Received::Reply(17, Some((true, false, 4))));

        *state.lock().unwrap() = Some((true, true, 3));
        service
            .emit_signal(None::<&str>, PATH, super::INTERFACE, "changed", &())
            .unwrap();
        assert_eq!(next(), Received::Changed);
        loom_portal_network(18, reply);
        assert_eq!(next(), Received::Reply(18, Some((true, true, 3))));

        *state.lock().unwrap() = None;
        loom_portal_network(19, reply);
        assert_eq!(next(), Received::Reply(19, None));

        *state.lock().unwrap() = Some((false, false, 1));
        assert!(service.release_name(SERVICE).unwrap());
        assert_eq!(next(), Received::Changed);
        service.request_name(SERVICE).unwrap();
        assert_eq!(next(), Received::Changed);
        loom_portal_network(20, reply);
        assert_eq!(next(), Received::Reply(20, Some((false, false, 1))));

        let (resume, wait) = oneshot::channel();
        *delay.lock().unwrap() = Some(wait);
        loom_portal_network(21, reply);
        assert_eq!(next(), Received::Started);
        assert_eq!(next(), Received::Reply(21, None));
        resume.send(()).unwrap();
        *state.lock().unwrap() = Some((true, false, 1));
        loom_portal_network(22, reply);
        assert_eq!(next(), Received::Reply(22, Some((true, false, 1))));
    }

    #[test]
    #[ignore = "requires dbus-run-session"]
    fn network_rejects_replies_from_an_earlier_owner() {
        let Some(Session {
            service,
            monitor,
            rx,
        }) = private_session("network_rejects_replies_from_an_earlier_owner")
        else {
            return;
        };
        let next = || rx.recv_timeout(Duration::from_secs(5)).unwrap();
        assert!(loom_portal_connect(event, located));
        assert!(loom_portal_network_observe(changed));
        let (resume, wait) = oneshot::channel();
        *monitor.delay.lock().unwrap() = Some(wait);
        loom_portal_network(1, reply);
        assert_eq!(next(), Received::Started);
        assert!(service.release_name(SERVICE).unwrap());
        assert_eq!(next(), Received::Changed);
        service.request_name(SERVICE).unwrap();
        assert_eq!(next(), Received::Changed);
        resume.send(()).unwrap();
        assert_eq!(next(), Received::Reply(1, None));
        loom_portal_network(2, reply);
        assert_eq!(next(), Received::Reply(2, Some((true, false, 4))));
    }
}
