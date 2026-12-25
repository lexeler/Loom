use safer_ffi::prelude::*;
use std::net::{IpAddr, UdpSocket};

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct LoomLocalAddress {
    bytes: [u8; 16],
}

impl From<IpAddr> for LoomLocalAddress {
    fn from(address: IpAddr) -> Self {
        let bytes = match address {
            IpAddr::V4(address) => address.to_ipv6_mapped().octets(),
            IpAddr::V6(address) => address.octets(),
        };
        Self { bytes }
    }
}

fn local(target: &str, any: &str) -> Option<IpAddr> {
    let socket = UdpSocket::bind(any).ok()?;
    socket.connect(target).ok()?;
    socket.local_addr().ok().map(|address| address.ip())
}

fn outward() -> Option<IpAddr> {
    local("192.0.2.1:9", "0.0.0.0:0").or_else(|| local("[2001:db8::1]:9", "[::]:0"))
}

#[ffi_export]
pub fn loom_local_address() -> LoomLocalAddress {
    outward().map(LoomLocalAddress::from).unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn asks_the_routes_of_the_system() {
        let inside = local("127.0.0.1:9", "0.0.0.0:0");
        assert_eq!(inside, Some(IpAddr::from([127, 0, 0, 1])));
        assert_eq!(local("nowhere", "0.0.0.0:0"), None);
        assert_eq!(
            inside.map(LoomLocalAddress::from),
            Some(LoomLocalAddress { bytes: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 255, 127, 0, 0, 1] })
        );
        assert_eq!(outward().is_some(), loom_local_address() != LoomLocalAddress::default());
    }
}
