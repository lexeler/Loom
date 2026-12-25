use jiff::tz::TimeZone;
use safer_ffi::prelude::*;

fn name() -> Option<String> {
    TimeZone::try_system().ok()?.iana_name().map(str::to_owned)
}

#[ffi_export]
pub fn loom_time_zone(found: extern "C" fn(char_p::Raw)) {
    if let Some(name) = name().and_then(|name| char_p::Box::try_from(name).ok()) {
        found(name.as_ref().into());
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_zone_of_windows_has_an_iana_name() {
        let name = name().unwrap();
        assert!(TimeZone::get(&name).is_ok());
    }
}
