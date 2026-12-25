use serde_json::Value;
use std::{
    io::{self, Read, Write},
    os::{fd::AsFd, unix::net::UnixStream},
    sync::{Arc, Mutex, PoisonError},
};

pub const TEXT: u8 = 1;
pub const PIXELS: u8 = 2;
const MAX: usize = 64 << 20;

#[derive(Clone)]
pub struct Host(Arc<Mutex<UnixStream>>);

pub fn connect() -> io::Result<(Host, UnixStream)> {
    let stream = UnixStream::from(io::stdin().as_fd().try_clone_to_owned()?);
    stream.peer_addr()?;
    Ok((Host(Arc::new(Mutex::new(stream.try_clone()?))), stream))
}

impl Host {
    fn write(&self, kind: u8, parts: &[&[u8]]) {
        let length = parts.iter().map(|part| part.len()).sum::<usize>() as u32;
        let mut stream = self.0.lock().unwrap_or_else(PoisonError::into_inner);
        let sent = stream.write_all(&length.to_le_bytes()).and_then(|()| stream.write_all(&[kind])).and_then(|()| parts.iter().try_for_each(|part| stream.write_all(part)));
        if sent.is_err() {
            std::process::exit(0);
        }
    }

    pub fn tell(&self, event: &Value) {
        self.write(TEXT, &[event.to_string().as_bytes()]);
    }

    pub fn show(&self, head: [u32; 7], pixels: &[u8]) {
        let head: Vec<u8> = head.iter().flat_map(|number| number.to_le_bytes()).collect();
        self.write(PIXELS, &[&head, pixels]);
    }
}

pub fn read(stream: &mut impl Read) -> io::Result<Value> {
    let mut length = [0; 4];
    stream.read_exact(&mut length)?;
    let length = u32::from_le_bytes(length) as usize;
    if length > MAX {
        return Err(io::ErrorKind::InvalidData.into());
    }
    let mut text = vec![0; length];
    stream.read_exact(&mut text)?;
    Ok(serde_json::from_slice(&text)?)
}
