use zbus::{message::Message, zvariant::Value};

pub const INTERFACE: &str = "org.freedesktop.portal.ScreenCast";
const PROPERTIES: &str = "org.freedesktop.DBus.Properties";
const BODY_LIMIT: usize = 4 << 10;

/// The `AvailableSourceTypes` of the portal's ScreenCast interface: 1 monitors, 2 windows, 4 virtual.
pub async fn source_types(connection: &zbus::Connection, generation: u64) -> Option<u32> {
    let message = connection
        .call_method(
            Some(super::SERVICE),
            super::PATH,
            Some(PROPERTIES),
            "Get",
            &(INTERFACE, "AvailableSourceTypes"),
        )
        .await
        .ok()?;
    let header = message.header();
    let sender = header.sender()?.as_str();
    let current = super::portal(|p| {
        p.owner_generation == generation
            && p.owner == sender
            && p.connection.unique_name() == connection.unique_name()
    })?;
    if !current {
        return None;
    }
    read(&message)
}

fn read(message: &Message) -> Option<u32> {
    let body = message.body();
    if body.data().len() > BODY_LIMIT {
        return None;
    }
    match body.deserialize::<Value>().ok()? {
        Value::U32(types) => Some(types),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::{BODY_LIMIT, read};
    use zbus::{message::Message, zvariant::Value};

    fn answer(value: Value<'_>) -> Option<u32> {
        let request = Message::method_call(super::super::PATH, "Get")
            .ok()?
            .interface(super::PROPERTIES)
            .ok()?
            .build(&())
            .ok()?;
        let reply = Message::method_return(&request.header())
            .ok()?
            .build(&value)
            .ok()?;
        read(&reply)
    }

    #[test]
    fn the_source_types_are_read_as_the_portal_sends_them() {
        for types in [0u32, 1, 2, 3, 7] {
            assert_eq!(answer(Value::U32(types)), Some(types));
        }
    }

    #[test]
    fn an_answer_of_another_kind_is_not_taken_for_source_types() {
        assert_eq!(answer(Value::Bool(true)), None);
        assert_eq!(answer(Value::I32(3)), None);
        assert_eq!(answer(Value::from("3")), None);
    }

    #[test]
    fn a_huge_answer_is_refused() {
        assert_eq!(answer(Value::from("x".repeat(BODY_LIMIT + 1))), None);
    }
}
