use crate::{Record, Value, json};
use std::{fs::File, io::Read};

/// Commands of the Swift `DevInspectorCommand`, in the same order.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Command {
    Ping,
    Windows,
    RecordStart,
    RecordStop,
    Replay,
    Step,
    Shot,
    Tree,
    Screens,
    Open,
    Back,
    Close,
    Wait,
    Click,
    Key,
    Type,
    Scroll,
    Fling,
    Mock,
    Stubs,
}

impl Command {
    pub const ALL: [Command; 20] = [
        Command::Ping,
        Command::Windows,
        Command::RecordStart,
        Command::RecordStop,
        Command::Replay,
        Command::Step,
        Command::Shot,
        Command::Tree,
        Command::Screens,
        Command::Open,
        Command::Back,
        Command::Close,
        Command::Wait,
        Command::Click,
        Command::Key,
        Command::Type,
        Command::Scroll,
        Command::Fling,
        Command::Mock,
        Command::Stubs,
    ];

    pub fn name(self) -> &'static str {
        match self {
            Command::Ping => "ping",
            Command::Windows => "windows",
            Command::RecordStart => "record_start",
            Command::RecordStop => "record_stop",
            Command::Replay => "replay",
            Command::Step => "step",
            Command::Shot => "shot",
            Command::Tree => "tree",
            Command::Screens => "screens",
            Command::Open => "open",
            Command::Back => "back",
            Command::Close => "close",
            Command::Wait => "wait",
            Command::Click => "click",
            Command::Key => "key",
            Command::Type => "type",
            Command::Scroll => "scroll",
            Command::Fling => "fling",
            Command::Mock => "mock",
            Command::Stubs => "stubs",
        }
    }

    pub fn from_name(name: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|c| c.name() == name)
    }

    /// Commands that act as a person would and need "Allow Input".
    pub fn needs_input(self) -> bool {
        matches!(
            self,
            Command::Click | Command::Key | Command::Type | Command::Scroll | Command::Fling
        )
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Error {
    pub code: String,
    pub message: String,
}

impl Error {
    pub fn new(code: &str, message: impl Into<String>) -> Self {
        Self {
            code: code.into(),
            message: message.into(),
        }
    }
    pub fn malformed() -> Self {
        Self::new(
            "malformed",
            "The request is not a JSON object with a string \"cmd\".",
        )
    }
    pub fn unauthorized() -> Self {
        Self::new("unauthorized", "Missing or wrong token.")
    }
    pub fn input_disabled() -> Self {
        Self::new(
            "input_disabled",
            "Input commands are off. Enable Developer > Dev Inspector > Allow Input.",
        )
    }
    pub fn hidden_chat() -> Self {
        Self::new("hidden_chat", "A hidden chat is on screen.")
    }
    pub fn unknown_command(name: &str) -> Self {
        Self::new("unknown_command", format!("Unknown command \"{name}\"."))
    }
    pub fn bad_argument(name: &str) -> Self {
        Self::new("bad_argument", format!("Missing or invalid \"{name}\"."))
    }
    pub fn not_found(what: &str) -> Self {
        Self::new("not_found", format!("{what} not found."))
    }
}

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}: {}", self.code, self.message)
    }
}

impl std::error::Error for Error {}

pub struct Request {
    pub command: Command,
    pub args: Record,
}

fn number_text(n: f64) -> String {
    if n.fract() == 0. && n.abs() < 1e15 {
        format!("{}", n as i64)
    } else {
        format!("{n}")
    }
}

impl Request {
    /// The largest request, in bytes.
    pub const MAX_SIZE: usize = 1 << 20;

    pub fn new(command: Command) -> Self {
        Self {
            command,
            args: Record::empty(),
        }
    }

    pub fn with(mut self, key: &str, value: Value) -> Self {
        self.args.set(key, value);
        self
    }

    /// The same checks in the same order as `DevInspectorRequest.parse`.
    pub fn parse(data: &[u8], token: &str, input_allowed: bool) -> Result<Self, Error> {
        let object = if data.len() <= Self::MAX_SIZE {
            json::read(data, 32_768, 24, false)
        } else {
            None
        };
        let Some(Value::Record(object)) = object else {
            return Err(Error::malformed());
        };
        match object.get("token") {
            Some(Value::String(sent)) if matches_token(sent, token) => {}
            _ => return Err(Error::unauthorized()),
        }
        let Some(Value::String(name)) = object.get("cmd") else {
            return Err(Error::malformed());
        };
        let Some(command) = Command::from_name(name) else {
            return Err(Error::unknown_command(name));
        };
        if command.needs_input() && !input_allowed {
            return Err(Error::input_disabled());
        }
        let mut args = Record::empty();
        for (key, value) in object.iter() {
            if &**key != "token" && &**key != "cmd" {
                args.set(key, value.clone());
            }
        }
        Ok(Self { command, args })
    }

    /// A string, or a number written out; empty strings count as missing.
    pub fn string(&self, key: &str) -> Option<String> {
        match self.args.get(key)? {
            Value::String(s) if s.is_empty() => None,
            Value::String(s) => Some(s.to_string()),
            Value::Int(n) => Some(n.to_string()),
            Value::Double(n) => Some(number_text(*n)),
            Value::Bool(b) => Some(if *b { "1" } else { "0" }.into()),
            _ => None,
        }
    }

    pub fn int(&self, key: &str) -> Option<i64> {
        match self.args.get(key)? {
            Value::Int(n) => Some(*n),
            Value::Double(n) => Some(*n as i64),
            Value::Bool(b) => Some(i64::from(*b)),
            Value::String(s) => s.parse().ok(),
            _ => None,
        }
    }

    pub fn double(&self, key: &str) -> Option<f64> {
        match self.args.get(key)? {
            Value::Int(n) => Some(*n as f64),
            Value::Double(n) => Some(*n),
            Value::Bool(b) => Some(f64::from(u8::from(*b))),
            Value::String(s) => s.parse().ok(),
            _ => None,
        }
    }

    pub fn bool(&self, key: &str) -> bool {
        match self.args.get(key) {
            Some(Value::Int(n)) => *n != 0,
            Some(Value::Double(n)) => *n != 0.,
            Some(Value::Bool(b)) => *b,
            Some(Value::String(s)) => &**s == "1" || &**s == "true",
            _ => false,
        }
    }

    pub fn point(&self, key: &str) -> Option<(f64, f64)> {
        let Some(Value::List(items)) = self.args.get(key) else {
            return None;
        };
        let number = |v: &Value| match v {
            Value::Int(n) => Some(*n as f64),
            Value::Double(n) => Some(*n),
            Value::Bool(b) => Some(f64::from(u8::from(*b))),
            _ => None,
        };
        match items.as_slice() {
            [x, y] => Some((number(x)?, number(y)?)),
            _ => None,
        }
    }
}

/// 32 random bytes as lowercase hex.
pub fn generate_token() -> String {
    let mut bytes = [0u8; 32];
    let read = File::open("/dev/urandom").and_then(|mut f| f.read_exact(&mut bytes));
    if read.is_err() {
        use std::hash::{BuildHasher, Hasher};
        let state = std::collections::hash_map::RandomState::new();
        for (i, byte) in bytes.iter_mut().enumerate() {
            let mut hasher = state.build_hasher();
            hasher.write_usize(i);
            *byte = hasher.finish() as u8;
        }
    }
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// Compares in time that doesn't depend on where the texts differ.
pub fn matches_token(sent: &str, expected: &str) -> bool {
    let (a, b) = (sent.as_bytes(), expected.as_bytes());
    if b.is_empty() || a.len() != b.len() {
        return false;
    }
    a.iter().zip(b).fold(0u8, |diff, (x, y)| diff | (x ^ y)) == 0
}

pub struct Response;

impl Response {
    pub fn ok(payload: Record) -> Vec<u8> {
        let mut body = payload;
        body.set("ok", Value::Bool(true));
        encode(&Value::Record(body))
    }

    pub fn failure(error: &Error) -> Vec<u8> {
        let mut body = Record::empty();
        body.set("ok", Value::Bool(false));
        body.set("error", Value::string(&error.code));
        body.set("message", Value::string(&error.message));
        encode(&Value::Record(body))
    }
}

/// What `JSONSerialization` with `.sortedKeys` writes, plus the newline that ends a reply.
pub fn encode(value: &Value) -> Vec<u8> {
    let mut out = String::new();
    write(value, &mut out);
    out.push('\n');
    out.into_bytes()
}

/// The text of a JSON value as `JSONSerialization` with `.sortedKeys` writes it.
pub fn sorted_json(value: &Value) -> String {
    let mut out = String::new();
    write(value, &mut out);
    out
}

fn write(value: &Value, out: &mut String) {
    match value {
        Value::Null => out.push_str("null"),
        Value::Bool(b) => out.push_str(if *b { "true" } else { "false" }),
        Value::Int(n) => out.push_str(&n.to_string()),
        Value::Double(n) if n.is_finite() => out.push_str(&number_text(*n)),
        Value::Double(_) => out.push_str("null"),
        Value::String(s) => quote(s, out),
        Value::List(items) => {
            out.push('[');
            for (i, item) in items.iter().enumerate() {
                if i > 0 {
                    out.push(',')
                }
                write(item, out)
            }
            out.push(']')
        }
        Value::Record(fields) => {
            let mut keys = fields.iter().collect::<Vec<_>>();
            keys.sort_by(|a, b| a.0.encode_utf16().cmp(b.0.encode_utf16()));
            out.push('{');
            for (i, (key, item)) in keys.into_iter().enumerate() {
                if i > 0 {
                    out.push(',')
                }
                quote(key, out);
                out.push(':');
                write(item, out)
            }
            out.push('}')
        }
        _ => out.push_str("null"),
    }
}

fn quote(text: &str, out: &mut String) {
    out.push('"');
    for c in text.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '/' => out.push_str("\\/"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            '\u{8}' => out.push_str("\\b"),
            '\u{c}' => out.push_str("\\f"),
            c if (c as u32) < 0x20 => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out.push('"');
}
