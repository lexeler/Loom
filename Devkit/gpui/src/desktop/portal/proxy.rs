use zbus::message::{Message, Type};

pub const INTERFACE: &str = "org.freedesktop.portal.ProxyResolver";
const BODY_LIMIT: usize = 64 << 10;
const FAILED: u32 = u32::MAX;
const MISSING: [&str; 5] = [
    "org.freedesktop.DBus.Error.ServiceUnknown",
    "org.freedesktop.DBus.Error.NameHasNoOwner",
    "org.freedesktop.DBus.Error.UnknownObject",
    "org.freedesktop.DBus.Error.UnknownInterface",
    "org.freedesktop.DBus.Error.UnknownMethod",
];

pub fn finish(event: super::Event, id: u32, message: Option<&Message>) {
    let (code, proxies) = outcome(message);
    for proxy in proxies {
        super::emit(event, 14, id, 0, &proxy);
    }
    super::emit(event, 15, id, code, "");
}

fn outcome(message: Option<&Message>) -> (u32, Vec<String>) {
    let Some(message) = message else { return (FAILED, Vec::new()) };
    if message.message_type() == Type::Error {
        let missing = message.header().error_name().is_some_and(|name| MISSING.contains(&name.as_str()));
        return (if missing { 1 } else { FAILED }, Vec::new());
    }
    let body = message.body();
    let proxies = (body.data().len() <= BODY_LIMIT).then(|| body.deserialize::<Vec<String>>().ok()).flatten();
    proxies.map_or((FAILED, Vec::new()), |proxies| (0, proxies))
}

#[cfg(test)]
mod tests {
    use super::{super::PATH, *};
    use zbus::zvariant::DynamicType;

    fn lookup() -> Message {
        Message::method_call(PATH, "Lookup").unwrap().interface(INTERFACE).unwrap().build(&("https://example.org:443/",)).unwrap()
    }

    fn answer(body: &(impl serde::Serialize + DynamicType)) -> (u32, Vec<String>) {
        outcome(Some(&Message::method_return(&lookup().header()).unwrap().build(body).unwrap()))
    }

    fn error(name: &str) -> (u32, Vec<String>) {
        outcome(Some(&Message::error(&lookup().header(), name).unwrap().build(&("no",)).unwrap()))
    }

    #[test]
    fn proxies_keep_their_order() {
        let proxies = ["http://10.0.0.1:3128", "socks5://10.0.0.2:1080", "direct://"];
        assert_eq!(answer(&(proxies.as_slice(),)), (0, proxies.map(String::from).to_vec()));
        assert_eq!(answer(&(Vec::<String>::new(),)), (0, Vec::new()));
    }

    #[test]
    fn only_an_unknown_service_or_method_is_missing() {
        for name in ["ServiceUnknown", "NameHasNoOwner", "UnknownObject", "UnknownInterface", "UnknownMethod"] {
            assert_eq!(error(&format!("org.freedesktop.DBus.Error.{name}")), (1, Vec::new()), "{name}");
        }
        for name in ["Failed", "NoReply", "Timeout", "AccessDenied", "Disconnected", "Spawn.ChildExited"] {
            assert_eq!(error(&format!("org.freedesktop.DBus.Error.{name}")), (FAILED, Vec::new()), "{name}");
        }
        assert_eq!(error("org.freedesktop.portal.Error.NotAllowed"), (FAILED, Vec::new()));
    }

    #[test]
    fn a_lost_or_broken_answer_is_a_failure() {
        let failed = (FAILED, Vec::new());
        assert_eq!(outcome(None), failed);
        assert_eq!(answer(&("direct://",)), failed);
        assert_eq!(answer(&(1u32,)), failed);
        assert_eq!(answer(&(["direct://"].as_slice(), "more")), failed);
        assert_eq!(answer(&(["direct://", "a".repeat(BODY_LIMIT).as_str()].as_slice(),)), failed);
    }
}
