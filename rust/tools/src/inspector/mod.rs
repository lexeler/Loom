//! The dev inspector: a local socket with a token and a JSON protocol, the Rust
//! counterpart of `Sources/LoomTools/Inspector` in Swift. This module holds the
//! parts every host shares, the protocol and the server. The commands that need
//! a running screen are in `runner::drive::inspector`.

pub mod protocol;
pub mod server;

pub use protocol::{Command, Error, Request, Response, generate_token, matches_token};
pub use server::{Incoming, Server};
