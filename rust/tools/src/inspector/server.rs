use super::protocol::{Error, Request, Response, generate_token, sorted_json};
use crate::{Record, Value};
use std::{
    fs,
    io::{Read, Write},
    path::{Path, PathBuf},
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
        mpsc::{Receiver, RecvTimeoutError, Sender, channel},
    },
    time::Duration,
};

#[cfg(not(unix))]
use std::net::{TcpListener as Listener, TcpStream as Stream};
#[cfg(unix)]
use std::os::unix::{
    fs::{DirBuilderExt, OpenOptionsExt, PermissionsExt},
    net::{UnixListener as Listener, UnixStream as Stream},
};

/// `sizeof(sockaddr_un.sun_path)`.
#[cfg(target_os = "macos")]
const SOCKET_PATH_SIZE: usize = 104;
#[cfg(all(unix, not(target_os = "macos")))]
const SOCKET_PATH_SIZE: usize = 108;

/// A socket that answers one request per connection: a JSON object and a newline in,
/// a JSON object and a newline out. The requests are served one after another on the
/// thread that calls `next`, as the Swift server runs its commands on the main thread.
///
/// On Linux and the Mac it is a Unix socket in a folder only the user can open. Where
/// there are no Unix sockets in the standard library it listens on the loopback
/// address, and the token alone keeps others out.
pub struct Server {
    incoming: Receiver<(Vec<u8>, Stream)>,
    closing: Arc<AtomicBool>,
    pub socket: String,
    pub info: PathBuf,
    pub token: String,
    pub input_allowed: bool,
}

/// A request that passed the token and the input switch, and the connection to answer it on.
pub struct Incoming {
    pub request: Request,
    stream: Stream,
}

impl Incoming {
    pub fn reply(mut self, data: &[u8]) {
        let _ = self.stream.write_all(data);
        let _ = self.stream.flush();
    }
    pub fn succeed(self, payload: Record) {
        self.reply(&Response::ok(payload))
    }
    pub fn fail(self, error: &Error) {
        self.reply(&Response::failure(error))
    }
}

fn posix(call: &str, error: std::io::Error) -> Error {
    Error::new("posix", format!("{call}: {error}"))
}

impl Server {
    /// Binds the socket and writes the info file. Nothing on disk is touched when the
    /// path is refused.
    pub fn start(
        socket: &str,
        info: &Path,
        token: Option<String>,
        input_allowed: bool,
    ) -> Result<Self, Error> {
        #[cfg(unix)]
        let limit = SOCKET_PATH_SIZE;
        #[cfg(not(unix))]
        let limit = usize::MAX;
        if socket.is_empty() || socket.len() >= limit || socket.contains('\0') {
            return Err(Error::new("path_too_long", socket));
        }
        let token = token.unwrap_or_else(generate_token);
        #[cfg(unix)]
        let (listener, address) = {
            let directory = Path::new(socket)
                .parent()
                .filter(|p| !p.as_os_str().is_empty());
            if let Some(directory) = directory {
                fs::DirBuilder::new()
                    .recursive(true)
                    .mode(0o700)
                    .create(directory)
                    .map_err(|e| posix("mkdir", e))?;
                let _ = fs::set_permissions(directory, fs::Permissions::from_mode(0o700));
            }
            let _ = fs::remove_file(socket);
            let listener = Listener::bind(socket).map_err(|e| posix("bind", e))?;
            fs::set_permissions(socket, fs::Permissions::from_mode(0o600))
                .map_err(|e| posix("chmod", e))?;
            (listener, socket.to_string())
        };
        #[cfg(not(unix))]
        let (listener, address) = {
            let listener = Listener::bind("127.0.0.1:0").map_err(|e| posix("bind", e))?;
            let port = listener.local_addr().map_err(|e| posix("bind", e))?.port();
            (listener, format!("127.0.0.1:{port}"))
        };
        let closing = Arc::new(AtomicBool::new(false));
        let (sender, incoming) = channel();
        let flag = closing.clone();
        std::thread::spawn(move || accept(listener, flag, sender));
        let server = Self {
            incoming,
            closing,
            socket: address,
            info: info.to_path_buf(),
            token,
            input_allowed,
        };
        server.write_info()?;
        Ok(server)
    }

    fn write_info(&self) -> Result<(), Error> {
        let directory = self.info.parent().filter(|p| !p.as_os_str().is_empty());
        let pid = std::process::id();
        let mut body = Record::empty();
        body.set("socket", Value::string(&self.socket));
        body.set("token", Value::string(&self.token));
        body.set("pid", Value::Int(pid as i64));
        body.set("version", Value::Int(1));
        let text = sorted_json(&Value::Record(body));
        let temporary = directory
            .unwrap_or(Path::new("."))
            .join(format!(".inspector-{pid}.json"));
        if let Some(directory) = directory {
            #[cfg(unix)]
            fs::DirBuilder::new()
                .recursive(true)
                .mode(0o700)
                .create(directory)
                .map_err(|e| posix("mkdir", e))?;
            #[cfg(not(unix))]
            fs::create_dir_all(directory).map_err(|e| posix("mkdir", e))?;
        }
        let _ = fs::remove_file(&temporary);
        let mut options = fs::OpenOptions::new();
        options.write(true).create_new(true);
        #[cfg(unix)]
        options.mode(0o600);
        let written = options
            .open(&temporary)
            .map_err(|e| posix("open", e))
            .and_then(|mut file| {
                file.write_all(text.as_bytes())
                    .map_err(|e| posix("write", e))
            })
            .and_then(|_| fs::rename(&temporary, &self.info).map_err(|e| posix("write", e)));
        if written.is_err() {
            let _ = fs::remove_file(&temporary);
        }
        written
    }

    /// Waits for the next valid request. Requests with a wrong token, an unknown command
    /// or input that is off are answered here. Returns `None` once `stop` is set.
    pub fn next(&self, stop: &AtomicBool) -> Option<Incoming> {
        while !stop.load(Ordering::Relaxed) {
            let (data, mut stream) = match self.incoming.recv_timeout(Duration::from_millis(5)) {
                Ok(received) => received,
                Err(RecvTimeoutError::Timeout) => continue,
                Err(RecvTimeoutError::Disconnected) => return None,
            };
            match Request::parse(&data, &self.token, self.input_allowed) {
                Ok(request) => return Some(Incoming { request, stream }),
                Err(error) => {
                    let _ = stream.write_all(&Response::failure(&error));
                }
            }
        }
        None
    }
}

/// Every connection is read on a thread of its own, so a client that says nothing holds
/// up nobody. The requests themselves are handled by whoever calls `next`.
fn accept(listener: Listener, closing: Arc<AtomicBool>, sender: Sender<(Vec<u8>, Stream)>) {
    for stream in listener.incoming() {
        if closing.load(Ordering::Relaxed) {
            return;
        }
        let Ok(mut stream) = stream else { continue };
        let sender = sender.clone();
        std::thread::spawn(move || {
            let _ = stream.set_read_timeout(Some(Duration::from_secs(10)));
            let _ = stream.set_write_timeout(Some(Duration::from_secs(10)));
            let data = read_request(&mut stream);
            let _ = sender.send((data, stream));
        });
    }
}

/// Reads in blocks of 16 KiB until a block ends with a newline, the peer is done, or
/// more than the largest request has arrived.
fn read_request(stream: &mut Stream) -> Vec<u8> {
    let mut data = Vec::new();
    let mut buffer = [0u8; 16 * 1024];
    while data.len() <= Request::MAX_SIZE {
        match stream.read(&mut buffer) {
            Ok(0) | Err(_) => break,
            Ok(count) => {
                data.extend_from_slice(&buffer[..count]);
                if buffer[count - 1] == b'\n' {
                    break;
                }
            }
        }
    }
    data
}

impl Drop for Server {
    fn drop(&mut self) {
        self.closing.store(true, Ordering::Relaxed);
        let _ = Stream::connect(&self.socket);
        #[cfg(unix)]
        let _ = fs::remove_file(&self.socket);
        let _ = fs::remove_file(&self.info);
    }
}
