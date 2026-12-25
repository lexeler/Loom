use super::{MAX_INFO, read_bounded};
use ffmpeg_sidecar::{child::FfmpegChild, command::FfmpegCommand};
use std::{
    io::{BufReader, Read},
    process::{ChildStderr, ChildStdout},
    sync::{
        Arc, OnceLock,
        atomic::{AtomicBool, Ordering},
        mpsc::{Receiver, SyncSender, sync_channel},
    },
    thread,
    time::{Duration, Instant},
};

pub(super) const DEADLINE: Duration = Duration::from_secs(10);
const MAX_LISTING: usize = 256 << 10;

pub(super) fn command() -> FfmpegCommand {
    let mut command = FfmpegCommand::new();
    command
        .hide_banner()
        .args(["-loglevel", "quiet", "-nostdin", "-nostats", "-xerror"])
        .args(["-max_alloc", "134217728", "-protocol_whitelist", "file"])
        .args(["-max_streams", "8"]);
    command
}

pub(super) fn decoder(codec: &str, allowed: &[&'static str]) -> Result<&'static str, String> {
    static LISTED: OnceLock<String> = OnceLock::new();
    let listed = match LISTED.get() {
        Some(listed) => listed,
        None => {
            let found = decoders().ok_or("FFmpeg didn't run")?;
            LISTED.get_or_init(|| found)
        }
    };
    chosen(listed, allowed).ok_or_else(|| format!("the FFmpeg here has no {codec} decoder"))
}

fn decoders() -> Option<String> {
    let mut command = command();
    command.arg("-decoders");
    let (listed, _) = run(
        command,
        |output| read_bounded(output, MAX_LISTING),
        |info| read_bounded(info, MAX_INFO),
    )?;
    String::from_utf8(listed?).ok()
}

fn chosen(listed: &str, allowed: &[&'static str]) -> Option<&'static str> {
    allowed.iter().copied().find(|&name| {
        listed.lines().any(|line| {
            let mut words = line.split_whitespace();
            words.next().is_some_and(|flags| flags.starts_with('V')) && words.next() == Some(name)
        })
    })
}

pub(super) fn run<T: Send + 'static>(
    mut command: FfmpegCommand,
    output: impl FnOnce(ChildStdout) -> Option<T> + Send + 'static,
    metadata: impl FnOnce(ChildStderr) -> Option<Vec<u8>> + Send + 'static,
) -> Option<(Option<T>, Vec<u8>)> {
    let mut child = command.spawn().ok()?;
    let stdout = child.take_stdout()?;
    let stderr = child.take_stderr()?;
    let deadline = Instant::now() + DEADLINE;
    let refused = Arc::new(AtomicBool::new(false));
    let refuse = Arc::clone(&refused);
    let output = thread::Builder::new().spawn(move || {
        let output = output(stdout);
        refuse.store(output.is_none(), Ordering::Release);
        output
    });
    let metadata = thread::Builder::new().spawn(move || metadata(stderr));
    let success = loop {
        match child.as_inner_mut().try_wait() {
            Ok(Some(status)) => break status.success(),
            Ok(None)
                if output.is_ok()
                    && metadata.is_ok()
                    && !refused.load(Ordering::Acquire)
                    && Instant::now() < deadline =>
            {
                thread::sleep(Duration::from_millis(2));
            }
            _ => {
                let _ = child.kill();
                let _ = child.wait();
                break false;
            }
        }
    };
    let output = output.ok()?.join().ok()?;
    let metadata = metadata.ok()?.join().ok()?;
    Some((output.filter(|_| success), metadata?))
}

pub(super) struct Frames {
    child: FfmpegChild,
    ready: Receiver<Vec<u8>>,
    eof: Arc<AtomicBool>,
}

impl Frames {
    pub(super) fn start(mut command: FfmpegCommand, bytes: usize) -> Option<Self> {
        let mut child = command.spawn().ok()?;
        let (send, ready) = sync_channel(1);
        let eof = Arc::new(AtomicBool::new(false));
        let output = child.take_stdout();
        let frames = Self {
            child,
            ready,
            eof: Arc::clone(&eof),
        };
        let mut output = output?;
        thread::Builder::new()
            .spawn(move || Self::read_frames(&mut output, bytes, &send, &eof))
            .ok()?;
        Some(frames)
    }

    pub(super) fn start_with_info<T: Send + 'static>(
        mut command: FfmpegCommand,
        metadata: impl FnOnce(&mut BufReader<ChildStderr>, SyncSender<usize>) -> T + Send + 'static,
    ) -> Option<(Self, Receiver<T>)> {
        let mut child = command.spawn().ok()?;
        let (send, ready) = sync_channel(1);
        let eof = Arc::new(AtomicBool::new(false));
        let output = child.take_stdout();
        let stderr = child.take_stderr();
        let frames = Self {
            child,
            ready,
            eof: Arc::clone(&eof),
        };
        let (mut output, stderr) = (output?, stderr?);
        let (send_bytes, recv_bytes) = sync_channel(1);
        let (send_info, recv_info) = sync_channel(1);
        thread::Builder::new()
            .spawn(move || {
                let mut stderr = BufReader::new(stderr);
                let _ = send_info.send(metadata(&mut stderr, send_bytes));
                let _ = std::io::copy(&mut stderr, &mut std::io::sink());
            })
            .ok()?;
        thread::Builder::new()
            .spawn(move || {
                if let Ok(bytes) = recv_bytes.recv() {
                    Self::read_frames(&mut output, bytes, &send, &eof);
                }
            })
            .ok()?;
        Some((frames, recv_info))
    }

    fn read_frames(
        output: &mut ChildStdout,
        bytes: usize,
        send: &SyncSender<Vec<u8>>,
        eof: &AtomicBool,
    ) {
        loop {
            let mut frame = Vec::with_capacity(bytes);
            match output.by_ref().take(bytes as u64).read_to_end(&mut frame) {
                Ok(0) => {
                    eof.store(true, Ordering::Release);
                    break;
                }
                Ok(read) if read == bytes => {
                    if send.send(frame).is_err() {
                        break;
                    }
                }
                _ => break,
            }
        }
    }

    pub(super) fn next(&self) -> Option<Vec<u8>> {
        self.ready.recv_timeout(DEADLINE).ok()
    }

    #[cfg(test)]
    pub(super) fn id(&mut self) -> u32 {
        self.child.as_inner_mut().id()
    }

    pub(super) fn finish(mut self) -> Option<()> {
        let deadline = Instant::now() + DEADLINE;
        if self
            .ready
            .recv_timeout(deadline.saturating_duration_since(Instant::now()))
            .is_ok()
            || !self.eof.load(Ordering::Acquire)
        {
            return None;
        }
        loop {
            match self.child.as_inner_mut().try_wait() {
                Ok(Some(status)) => return status.success().then_some(()),
                Ok(None) if Instant::now() < deadline => {
                    thread::sleep(Duration::from_millis(2));
                }
                _ => return None,
            }
        }
    }
}

impl Drop for Frames {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_decoder_is_taken_in_the_order_of_the_allowed_list() {
        let listed = "Decoders:\n V..... = Video\n ------\n V....D libaom-av1 AV1\n \
                      VFS..D hevc HEVC\n A....D libdav1d not a video decoder\n";
        let av1 = ["libdav1d", "libaom-av1"];
        assert_eq!(chosen(listed, &av1), Some("libaom-av1"));
        assert_eq!(chosen(listed, &["hevc"]), Some("hevc"));
        assert_eq!(chosen(listed, &["h264"]), None);
        assert_eq!(chosen("", &av1), None);
        let both = format!("{listed} V..... libdav1d dav1d\n");
        assert_eq!(chosen(&both, &av1), Some("libdav1d"));
    }
}
