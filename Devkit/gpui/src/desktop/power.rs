use super::bus;
use futures::{
    StreamExt,
    future::{AbortHandle, Abortable},
};
use safer_ffi::prelude::*;
use std::{
    collections::{BTreeMap, HashMap, VecDeque},
    fs,
    num::NonZeroU32,
    path::Path,
    sync::{Mutex, MutexGuard, PoisonError, mpsc},
    thread,
    time::{Duration, Instant},
};
use zbus::{Connection, Message, MessageStream, connection::Builder, fdo::DBusProxy, message::Type, zvariant::Value};

const SERVICE: &str = "org.freedesktop.UPower";
const PATH: &str = "/org/freedesktop/UPower/devices/DisplayDevice";
const DEVICE: &str = "org.freedesktop.UPower.Device";
const PROPERTIES: &str = "org.freedesktop.DBus.Properties";
const BODY_LIMIT: usize = 64 << 10;

type Changed = extern "C" fn(u64, bool, f64);

const FIRST_RETRY: Duration = Duration::from_millis(250);
const MAX_RETRY: Duration = Duration::from_secs(30);
const POLL: Duration = Duration::from_secs(30);
const GRACE: Duration = Duration::from_secs(3);
const SUPPLIES: &str = "/sys/class/power_supply";

#[derive(Clone, Copy, Debug, PartialEq)]
enum Battery {
    Absent,
    Level(f64),
}

fn level(percent: f64) -> Option<Battery> {
    (0.0..=100.0).contains(&percent).then_some(Battery::Level(percent))
}

#[derive(Default)]
struct Readings {
    device: Option<(bool, f64)>,
    unknown_since: BTreeMap<u64, Option<Instant>>,
}

impl Readings {
    fn update(&mut self, device: Option<(bool, f64)>) -> bool {
        let changed = !self.unknown_since.is_empty() && self.device != device;
        if changed {
            self.device = device;
        }
        changed
    }

    fn remove(&mut self, id: u64) -> bool {
        self.unknown_since.remove(&id);
        let idle = self.unknown_since.is_empty();
        if idle {
            self.device = None;
        }
        idle
    }

    fn reports(&mut self, only: Option<u64>, polling: bool, now: Instant, mut system: impl FnMut() -> Option<Battery>) -> Vec<(u64, Battery)> {
        let device = self.device;
        let mut reports = Vec::new();
        for (&id, since) in self.unknown_since.iter_mut().filter(|(id, _)| only.is_none_or(|only| only == **id)) {
            let battery = match device {
                Some((present, percentage)) => {
                    *since = None;
                    if present { level((percentage * 100.).round() / 100.).filter(|battery| *battery != Battery::Level(0.)) } else { Some(Battery::Absent) }
                }
                None => {
                    let since = *since.get_or_insert(now);
                    if polling && now.duration_since(since) >= GRACE { system() } else { None }
                }
            };
            reports.extend(battery.map(|battery| (id, battery)));
        }
        reports
    }
}

fn number(pack: &HashMap<String, String>, key: &str) -> Option<f64> {
    pack.get(key)?.parse().ok()
}

fn charge(pack: &HashMap<String, String>) -> Option<(&'static str, f64, f64, f64)> {
    let minimum = |unit: &str| number(pack, &format!("{unit}_EMPTY")).or_else(|| number(pack, &format!("{unit}_EMPTY_DESIGN"))).unwrap_or(0.);
    let mut estimate = None;
    for threshold in ["FULL", "FULL_DESIGN"] {
        for unit in ["ENERGY", "CHARGE"] {
            let Some(full) = number(pack, &format!("{unit}_{threshold}")) else { continue };
            let current = format!("{unit}_NOW");
            if let Some(now) = number(pack, &current) {
                return Some((unit, now, full, minimum(unit)));
            }
            if estimate.is_some() || pack.contains_key(&current) {
                continue;
            }
            let Some(percent) = number(pack, "CAPACITY").filter(|percent| (0.0..=100.0).contains(percent)) else { continue };
            let empty = minimum(unit);
            estimate = Some((unit, empty + (full - empty) * percent / 100., full, empty));
        }
    }
    estimate
}

fn system_battery(directory: &Path) -> Option<Battery> {
    let mut packs = Vec::new();
    let mut unreadable = false;
    for supply in fs::read_dir(directory).ok()? {
        let Ok(data) = supply.and_then(|supply| fs::read(supply.path().join("uevent"))) else {
            unreadable = true;
            continue;
        };
        let fields: HashMap<String, String> = String::from_utf8_lossy(&data)
            .lines()
            .filter_map(|line| line.strip_prefix("POWER_SUPPLY_")?.split_once('='))
            .filter(|(key, value)| !key.is_empty() && !value.is_empty())
            .map(|(key, value)| (key.to_owned(), value.to_owned()))
            .collect();
        let Some(kind) = fields.get("TYPE") else {
            unreadable = true;
            continue;
        };
        if kind == "Battery" && fields.get("SCOPE").is_none_or(|scope| scope != "Device") && fields.get("PRESENT").is_none_or(|present| present != "0") {
            packs.push(fields);
        }
    }
    if packs.is_empty() {
        return (!unreadable).then_some(Battery::Absent);
    }
    if let [pack] = packs.as_slice()
        && let Some(capacity) = number(pack, "CAPACITY")
    {
        return level(capacity);
    }
    let (mut remaining, mut total) = (0., 0.);
    for pack in &packs {
        let (unit, now, full, empty) = charge(pack)?;
        if !(now >= 0. && empty >= 0. && full > empty) {
            return None;
        }
        let scale = if unit == "ENERGY" || packs.len() == 1 {
            1.
        } else {
            number(pack, "VOLTAGE_MIN_DESIGN").filter(|voltage| *voltage > 0.)? / 1_000_000.
        };
        remaining += (now.max(empty).min(full) - empty) * scale;
        total += (full - empty) * scale;
    }
    level((10_000. * remaining / total).round() / 100.)
}

struct Watch {
    abort: AbortHandle,
    _stop: [mpsc::Sender<()>; 2],
}

#[derive(Default)]
struct Power {
    readings: Readings,
    subscribers: BTreeMap<u64, Changed>,
    generation: u64,
    watch: Option<Watch>,
    reports: VecDeque<(u64, Battery)>,
    delivering: bool,
}

static POWER: Mutex<Option<Power>> = Mutex::new(None);

fn power() -> MutexGuard<'static, Option<Power>> {
    POWER.lock().unwrap_or_else(PoisonError::into_inner)
}

fn next_report() -> Option<(Changed, u64, Battery)> {
    let mut guard = power();
    let power = guard.as_mut()?;
    while let Some((id, battery)) = power.reports.pop_front() {
        if let Some(&changed) = power.subscribers.get(&id) {
            return Some((changed, id, battery));
        }
    }
    power.delivering = false;
    None
}

fn deliver(only: Option<u64>, polling: bool) {
    {
        let mut guard = power();
        let Some(power) = guard.as_mut() else { return };
        let reports = power.readings.reports(only, polling, Instant::now(), || system_battery(Path::new(SUPPLIES)));
        power.reports.extend(reports);
        if std::mem::replace(&mut power.delivering, true) {
            return;
        }
    }
    while let Some((changed, id, battery)) = next_report() {
        match battery {
            Battery::Absent => changed(id, false, 0.),
            Battery::Level(percent) => changed(id, true, percent),
        }
    }
}

fn update(generation: u64, device: Option<(bool, f64)>) {
    if power().as_mut().is_some_and(|power| power.generation == generation && power.readings.update(device)) {
        deliver(None, false);
    }
}

fn reading(message: &Message) -> Option<(bool, f64)> {
    let body = message.body();
    if body.data().len() > BODY_LIMIT {
        return None;
    }
    let properties: HashMap<&str, Value> = body.deserialize().ok()?;
    match (properties.get("IsPresent"), properties.get("Percentage")) {
        (Some(Value::Bool(false)), _) => Some((false, 0.)),
        (Some(Value::Bool(true)), Some(Value::F64(level))) if level.is_finite() => Some((true, *level)),
        _ => None,
    }
}

fn device_changed(message: &Message) -> bool {
    let header = message.header();
    let body = message.body();
    header.path().is_some_and(|path| path.as_str() == PATH)
        && header.interface().is_some_and(|name| name.as_str() == PROPERTIES)
        && header.member().is_some_and(|name| name.as_str() == "PropertiesChanged")
        && body.data().len() <= BODY_LIMIT
        && body.deserialize::<(&str, HashMap<&str, Value>, Vec<&str>)>().is_ok_and(|(interface, changed, invalidated)| {
            interface == DEVICE && ["IsPresent", "Percentage"].iter().any(|key| changed.contains_key(key) || invalidated.contains(key))
        })
}

fn owner_change(message: &Message) -> Option<(String, String)> {
    let body = bus::owner_signal(message)?;
    if body.data().len() > BODY_LIMIT {
        return None;
    }
    let (name, old, new): (&str, &str, &str) = body.deserialize().ok()?;
    (name == SERVICE).then(|| (old.to_owned(), new.to_owned()))
}

async fn request(connection: &Connection) -> zbus::Result<NonZeroU32> {
    let call = Message::method_call(PATH, "GetAll")?.destination(SERVICE)?.interface(PROPERTIES)?.build(&DEVICE)?;
    connection.send(&call).await?;
    Ok(call.primary_header().serial_num())
}

async fn observe(id: u64) -> zbus::Result<()> {
    let connection = Builder::system()?.method_timeout(Duration::from_secs(3)).build().await?;
    let bus = DBusProxy::new(&connection).await?;
    let mut messages = MessageStream::from(&connection);
    let rule = format!("type='signal',sender='{SERVICE}',path='{PATH}',interface='{PROPERTIES}',member='PropertiesChanged',arg0='{DEVICE}'");
    bus.add_match_rule(rule.as_str().try_into()?).await?;
    let rule = bus::owner_rule(SERVICE);
    bus.add_match_rule(rule.as_str().try_into()?).await?;
    let mut owner = match bus.get_name_owner(SERVICE.try_into()?).await {
        Ok(name) => name.to_string(),
        Err(zbus::fdo::Error::NameHasNoOwner(_)) => String::new(),
        Err(error) => return Err(error.into()),
    };
    let mut pending = if owner.is_empty() { None } else { Some(request(&connection).await?) };
    while let Some(message) = messages.next().await {
        let message = message?;
        let header = message.header();
        if message.message_type() == Type::Signal
            && let Some((old, new)) = owner_change(&message)
        {
            if bus::apply_owner_change(&mut owner, &old, &new) {
                update(id, None);
                pending = if owner.is_empty() { None } else { Some(request(&connection).await?) };
            }
            continue;
        }
        if owner.is_empty() || !header.sender().is_some_and(|name| name.as_str() == owner) {
            continue;
        }
        match message.message_type() {
            Type::Signal if device_changed(&message) => {
                update(id, None);
                pending = Some(request(&connection).await?);
            }
            Type::MethodReturn if pending.is_some() && pending == header.reply_serial() => {
                pending = None;
                if let Some((present, level)) = reading(&message) {
                    update(id, Some((present, level)));
                }
            }
            _ => {}
        }
    }
    Ok(())
}

fn watch(generation: u64) -> Watch {
    let (abort, registration) = AbortHandle::new_pair();
    let (stop, stopped) = mpsc::channel();
    let (stop_polling, polling) = mpsc::channel();
    _ = thread::Builder::new().name("loom-power-poll".into()).spawn(move || {
        while polling.recv_timeout(POLL) == Err(mpsc::RecvTimeoutError::Timeout) {
            deliver(None, true);
        }
    });
    _ = thread::Builder::new().name("loom-power".into()).spawn(move || {
        let attempts = futures::stream::repeat(()).then(|()| observe(generation));
        let mut attempts = std::pin::pin!(Abortable::new(attempts, registration));
        let mut delay = FIRST_RETRY;
        loop {
            let start = Instant::now();
            if zbus::block_on(attempts.next()).is_none() {
                break;
            }
            update(generation, None);
            if start.elapsed() >= MAX_RETRY {
                delay = FIRST_RETRY;
            }
            if stopped.recv_timeout(delay) != Err(mpsc::RecvTimeoutError::Timeout) {
                break;
            }
            delay = (delay * 2).min(MAX_RETRY);
        }
    });
    Watch { abort, _stop: [stop, stop_polling] }
}

#[ffi_export]
pub fn loom_power_observe(id: u64, changed: extern "C" fn(u64, bool, f64)) {
    {
        let mut guard = power();
        let power = guard.get_or_insert_default();
        power.readings.unknown_since.insert(id, None);
        power.subscribers.insert(id, changed);
        if power.watch.is_none() {
            power.generation += 1;
            power.watch = Some(watch(power.generation));
        }
    }
    deliver(Some(id), false);
}

#[ffi_export]
pub fn loom_power_stop(id: u64) {
    let mut guard = power();
    let Some(power) = guard.as_mut() else { return };
    power.subscribers.remove(&id);
    if power.readings.remove(id)
        && let Some(watch) = power.watch.take()
    {
        power.generation += 1;
        watch.abort.abort();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use super::bus::BUS;

    fn display<const N: usize>(properties: [(&str, Value<'_>); N]) -> Option<(bool, f64)> {
        let call = Message::method_call(PATH, "GetAll").unwrap().build(&DEVICE).unwrap();
        let reply = Message::method_return(&call.header()).unwrap().build(&HashMap::from(properties)).unwrap();
        reading(&reply)
    }

    #[test]
    fn a_missing_battery_differs_from_a_bad_reading() {
        let level = |value| display([("IsPresent", Value::Bool(true)), ("Percentage", value)]);
        assert_eq!(level(Value::F64(41.25)), Some((true, 41.25)));
        assert_eq!(display([("IsPresent", Value::Bool(false))]), Some((false, 0.)));
        assert_eq!(display([("Percentage", Value::F64(33.))]), None);
        assert_eq!(display([("IsPresent", Value::Bool(true))]), None);
        assert_eq!(level(Value::from("14")), None);
        assert_eq!(level(Value::F64(f64::NAN)), None);
        assert_eq!(level(Value::F64(f64::INFINITY)), None);
        assert_eq!(display([("IsPresent", Value::Bool(false)), ("other", Value::from("a".repeat(BODY_LIMIT)))]), None);
    }

    #[test]
    fn only_changes_to_the_display_battery_trigger_a_read() {
        let changed = |path: &str, interface: &str, key: &str| {
            let signal = Message::signal(path, PROPERTIES, "PropertiesChanged").unwrap();
            let body = (interface, HashMap::<&str, Value>::new(), vec![key]);
            device_changed(&signal.build(&body).unwrap())
        };
        assert!(changed(PATH, DEVICE, "Percentage"));
        assert!(changed(PATH, DEVICE, "IsPresent"));
        assert!(!changed(PATH, DEVICE, "UpdateTime"));
        assert!(!changed(PATH, SERVICE, "Percentage"));
        assert!(!changed("/other", DEVICE, "Percentage"));
    }

    fn owner_signal(sender: &str, path: &str, interface: &str, name: &str, old: &str, new: &str) -> Message {
        Message::signal(path, interface, "NameOwnerChanged")
            .unwrap()
            .sender(sender)
            .unwrap()
            .build(&(name, old, new))
            .unwrap()
    }

    fn apply_owner_change(current: &mut String, message: &Message) -> bool {
        let Some((old, new)) = owner_change(message) else {
            return false;
        };
        bus::apply_owner_change(current, &old, &new)
    }

    #[test]
    fn only_the_bus_can_announce_a_new_owner() {
        let check = |sender: &str, path: &str, interface: &str, name: &str| {
            let mut owner = ":1.1".to_owned();
            let applied = apply_owner_change(&mut owner, &owner_signal(sender, path, interface, name, ":1.1", ":1.2"));
            (applied, owner)
        };
        assert_eq!(check(BUS, "/org/freedesktop/DBus", BUS, SERVICE), (true, ":1.2".to_owned()));
        assert_eq!(check(":1.3", "/org/freedesktop/DBus", BUS, SERVICE), (false, ":1.1".to_owned()));
        assert_eq!(check(BUS, "/other", BUS, SERVICE), (false, ":1.1".to_owned()));
        assert_eq!(check(BUS, "/org/freedesktop/DBus", "other.interface", SERVICE), (false, ":1.1".to_owned()));
        assert_eq!(check(BUS, "/org/freedesktop/DBus", BUS, "other.service"), (false, ":1.1".to_owned()));
    }

    #[test]
    fn stale_loss_owner_change_is_ignored() {
        let mut owner = ":1.9".to_owned();
        let message = owner_signal(BUS, "/org/freedesktop/DBus", BUS, SERVICE, ":1.5", "");
        assert!(!apply_owner_change(&mut owner, &message));
        assert_eq!(owner, ":1.9");
    }

    #[test]
    fn stale_replace_owner_change_is_ignored() {
        let mut owner = ":1.9".to_owned();
        let other = owner_signal(BUS, "/org/freedesktop/DBus", BUS, SERVICE, ":1.5", ":1.7");
        assert!(!apply_owner_change(&mut owner, &other));
        assert_eq!(owner, ":1.9");
        let same_new = owner_signal(BUS, "/org/freedesktop/DBus", BUS, SERVICE, ":1.5", ":1.9");
        assert!(!apply_owner_change(&mut owner, &same_new));
        assert_eq!(owner, ":1.9");
    }

    #[test]
    fn stale_activation_owner_change_is_ignored() {
        let mut owner = ":1.9".to_owned();
        let other = owner_signal(BUS, "/org/freedesktop/DBus", BUS, SERVICE, "", ":1.5");
        assert!(!apply_owner_change(&mut owner, &other));
        assert_eq!(owner, ":1.9");
        let same_new = owner_signal(BUS, "/org/freedesktop/DBus", BUS, SERVICE, "", ":1.9");
        assert!(!apply_owner_change(&mut owner, &same_new));
        assert_eq!(owner, ":1.9");
    }

    #[test]
    fn duplicate_owner_change_is_ignored() {
        let mut owner = ":1.2".to_owned();
        let message = owner_signal(BUS, "/org/freedesktop/DBus", BUS, SERVICE, ":1.2", ":1.2");
        assert!(!apply_owner_change(&mut owner, &message));
        assert_eq!(owner, ":1.2");
        let mut empty = String::new();
        let empty_message = owner_signal(BUS, "/org/freedesktop/DBus", BUS, SERVICE, "", "");
        assert!(!apply_owner_change(&mut empty, &empty_message));
        assert_eq!(empty, "");
    }

    #[test]
    fn genuine_activation_replace_and_loss_update_owner() {
        let mut owner = String::new();
        let activation = owner_signal(BUS, "/org/freedesktop/DBus", BUS, SERVICE, "", ":1.2");
        assert!(apply_owner_change(&mut owner, &activation));
        assert_eq!(owner, ":1.2");
        let replace = owner_signal(BUS, "/org/freedesktop/DBus", BUS, SERVICE, ":1.2", ":1.3");
        assert!(apply_owner_change(&mut owner, &replace));
        assert_eq!(owner, ":1.3");
        let loss = owner_signal(BUS, "/org/freedesktop/DBus", BUS, SERVICE, ":1.3", "");
        assert!(apply_owner_change(&mut owner, &loss));
        assert_eq!(owner, "");
    }

    fn listening() -> Readings {
        let mut readings = Readings::default();
        readings.unknown_since.insert(1, None);
        readings
    }

    fn after(readings: &mut Readings, start: Instant, seconds: u64, polling: bool, system: Option<Battery>) -> Vec<(u64, Battery)> {
        readings.reports(None, polling, start + Duration::from_secs(seconds), || system)
    }

    fn of(present: bool, percentage: f64) -> Vec<(u64, Battery)> {
        let mut readings = listening();
        readings.update(Some((present, percentage)));
        after(&mut readings, Instant::now(), 0, false, None)
    }

    #[test]
    fn a_present_battery_has_a_level_and_rounding_errors_of_two_full_ones_are_gone() {
        for (percentage, percent) in [(0.4, 0.4), (15., 15.), (37.4285, 37.43), (39.49999999999999, 39.5), (100., 100.), (100. * (41.72 + 58.29) / (41.72 + 58.29), 100.), (20.000000000000004, 20.)] {
            assert_eq!(of(true, percentage), [(1, Battery::Level(percent))], "{percentage}");
        }
    }

    #[test]
    fn no_battery_is_said_and_an_unreadable_one_is_not() {
        assert_eq!(of(false, 0.), [(1, Battery::Absent)]);
        assert_eq!(of(false, 15.), [(1, Battery::Absent)]);
        for percentage in [0., -1., 100.5, 204.351, f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
            assert_eq!(of(true, percentage), [], "{percentage}");
        }
    }

    #[test]
    fn a_changed_reading_is_followed_and_an_unknown_one_reports_nothing() {
        let (mut readings, start) = (listening(), Instant::now());
        assert_eq!(after(&mut readings, start, 0, false, None), []);
        assert!(readings.update(Some((true, 15.))));
        assert!(!readings.update(Some((true, 15.))));
        assert_eq!(after(&mut readings, start, 0, false, None), [(1, Battery::Level(15.))]);
        assert!(readings.update(None));
        assert_eq!(after(&mut readings, start, 0, false, None), []);
        assert!(readings.update(Some((false, 0.))));
        assert_eq!(after(&mut readings, start, 0, false, None), [(1, Battery::Absent)]);
    }

    #[test]
    fn the_system_battery_is_polled_only_after_the_grace_and_upower_takes_precedence() {
        let (mut readings, start) = (listening(), Instant::now());
        let system = Some(Battery::Level(65.));
        assert_eq!(after(&mut readings, start, 0, false, system), []);
        assert_eq!(after(&mut readings, start, 2, true, system), []);
        assert_eq!(after(&mut readings, start, 30, false, system), []);
        assert_eq!(after(&mut readings, start, 30, true, system), [(1, Battery::Level(65.))]);
        readings.update(Some((true, 80.)));
        assert_eq!(after(&mut readings, start, 60, true, system), [(1, Battery::Level(80.))]);
        readings.update(None);
        assert_eq!(after(&mut readings, start, 90, true, system), []);
        assert_eq!(after(&mut readings, start, 120, true, system), [(1, Battery::Level(65.))]);
    }

    #[test]
    fn a_system_battery_that_cannot_be_read_gives_no_report() {
        let (mut readings, start) = (listening(), Instant::now());
        assert_eq!(after(&mut readings, start, 0, false, None), []);
        assert_eq!(after(&mut readings, start, 30, true, None), []);
    }

    #[test]
    fn a_removed_subscription_hears_nothing_and_the_last_one_forgets_the_device() {
        let (mut readings, start) = (listening(), Instant::now());
        readings.unknown_since.insert(2, None);
        readings.update(Some((true, 15.)));
        assert!(!readings.remove(1));
        assert_eq!(after(&mut readings, start, 0, false, None), [(2, Battery::Level(15.))]);
        assert!(readings.remove(2));
        assert_eq!(readings.device, None);
        assert!(!readings.update(Some((true, 30.))));
        assert_eq!(after(&mut readings, start, 0, false, None), []);
    }

    #[test]
    fn a_callback_finds_no_lock_and_may_observe_and_stop() {
        static HEARD: Mutex<Vec<(u64, bool, f64)>> = Mutex::new(Vec::new());
        extern "C" fn quiet(_: u64, _: bool, _: f64) {
            panic!("a stopped subscription was told");
        }
        extern "C" fn probe(id: u64, present: bool, percent: f64) {
            assert!(POWER.try_lock().is_ok());
            loom_power_observe(8, quiet);
            loom_power_stop(8);
            HEARD.lock().unwrap().push((id, present, percent));
        }
        let (stops, _stopped): (Vec<_>, Vec<_>) = (0..2).map(|_| mpsc::channel()).unzip();
        let mut state = Power { generation: 2, watch: Some(Watch { abort: AbortHandle::new_pair().0, _stop: stops.try_into().unwrap() }), ..Power::default() };
        state.readings.unknown_since.insert(7, None);
        state.subscribers.insert(7, probe);
        *power() = Some(state);
        update(1, Some((true, 90.)));
        let (done, finished) = mpsc::channel();
        thread::spawn(move || {
            update(2, Some((true, 41.)));
            done.send(()).unwrap();
        });
        finished.recv_timeout(Duration::from_secs(10)).expect("the callback's own calls returned");
        loom_power_stop(7);
        update(2, Some((true, 40.)));
        assert_eq!(*HEARD.lock().unwrap(), [(7, true, 41.)]);
    }

    fn supply(root: &Path, name: &str, fields: &[&str]) {
        fs::create_dir_all(root.join(name)).unwrap();
        fs::write(root.join(name).join("uevent"), fields.iter().map(|field| format!("POWER_SUPPLY_{field}\n")).collect::<String>()).unwrap();
    }

    fn folder(name: &str) -> std::path::PathBuf {
        let root = std::env::temp_dir().join(format!("loom-power-{name}-{}", std::process::id()));
        _ = fs::remove_dir_all(&root);
        root
    }

    #[test]
    fn system_batteries_without_upower() {
        let root = folder("system");
        let read = |root: &Path| system_battery(root);
        assert_eq!(read(&root), None);
        supply(&root, "AC", &["TYPE=Mains"]);
        supply(&root, "mouse", &["TYPE=Battery", "SCOPE=Device", "CAPACITY=10"]);
        supply(&root, "BAT1", &["TYPE=Battery", "PRESENT=0"]);
        assert_eq!(read(&root), Some(Battery::Absent));
        supply(&root, "BAT0", &["TYPE=Battery", "CAPACITY=80", "ENERGY_NOW=32000000", "ENERGY_FULL=40000000"]);
        assert_eq!(read(&root), Some(Battery::Level(80.)));
        supply(&root, "BAT1", &["TYPE=Battery", "ENERGY_FULL=10000000", "CAPACITY=95", "CHARGE_NOW=200000", "CHARGE_FULL=1000000", "VOLTAGE_MIN_DESIGN=10000000"]);
        assert_eq!(read(&root), Some(Battery::Level(68.)));
        supply(&root, "BAT0", &["TYPE=Battery", "CAPACITY=80", "ENERGY_FULL=40000000"]);
        assert_eq!(read(&root), Some(Battery::Level(68.)));
        supply(&root, "BAT0", &["TYPE=Battery", "CAPACITY=101", "ENERGY_FULL=40000000"]);
        assert_eq!(read(&root), None);
        supply(&root, "BAT0", &["TYPE=Battery", "CAPACITY=80"]);
        assert_eq!(read(&root), None);
        supply(&root, "BAT0", &["TYPE=Battery", "ENERGY_NOW=30000000", "ENERGY_FULL=40000000", "ENERGY_EMPTY=10000000", "ENERGY_FULL_DESIGN=50000000", "ENERGY_EMPTY_DESIGN=5000000"]);
        assert_eq!(read(&root), Some(Battery::Level(55.)));
        supply(&root, "BAT1", &["TYPE=Battery", "CHARGE_NOW=100000", "CHARGE_FULL_DESIGN=1200000", "CHARGE_EMPTY_DESIGN=200000", "VOLTAGE_MIN_DESIGN=10000000"]);
        assert_eq!(read(&root), Some(Battery::Level(50.)));
        supply(&root, "BAT1", &["TYPE=Battery", "CAPACITY=40", "CHARGE_FULL_DESIGN=1200000", "CHARGE_EMPTY_DESIGN=200000", "VOLTAGE_MIN_DESIGN=10000000"]);
        assert_eq!(read(&root), Some(Battery::Level(60.)));
        supply(&root, "BAT1", &["TYPE=Battery", "PRESENT=0"]);
        supply(&root, "BAT0", &["TYPE=Battery", "ENERGY_NOW=30000000", "ENERGY_FULL_DESIGN=50000000"]);
        assert_eq!(read(&root), Some(Battery::Level(60.)));
        supply(&root, "BAT1", &["TYPE=Battery", "PRESENT=1"]);
        assert_eq!(read(&root), None);
        fs::remove_dir_all(&root).unwrap();
    }

    #[test]
    fn an_unreadable_or_untyped_sibling_does_not_hide_a_battery() {
        let root = folder("sibling");
        fs::create_dir_all(root.join("unreadable")).unwrap();
        assert_eq!(system_battery(&root), None);
        supply(&root, "untyped", &["NAME=ucsi"]);
        assert_eq!(system_battery(&root), None);
        supply(&root, "BAT0", &["TYPE=Battery", "CAPACITY=73"]);
        assert_eq!(system_battery(&root), Some(Battery::Level(73.)));
        fs::remove_dir_all(&root).unwrap();
    }
}
