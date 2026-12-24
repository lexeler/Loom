use super::{MAX_EDGE, process};
use ffmpeg_sidecar::command::FfmpegCommand;
use std::{
    fs::{File, metadata, read, remove_file},
    io::Write,
    os::{fd::OwnedFd, unix::net::UnixStream},
    path::{Path, PathBuf},
    process::{Child, Stdio},
    sync::{Arc, Mutex, MutexGuard, PoisonError, mpsc::channel},
    thread,
    time::{Duration, Instant},
};

const SECOND: u64 = 1_000_000_000;
const LONGEST_PICTURE: u64 = 1_800 * SECOND;
const FINEST_SCALE: i32 = 1_000_000;
const STALL: Duration = Duration::from_secs(15);
const FINISH: Duration = Duration::from_secs(120);
const TRIAL: Duration = Duration::from_secs(10);
const COLORS: &str = "scale=out_color_matrix=bt709:out_range=tv:flags=accurate_rnd+full_chroma_inp,format=yuv420p,setparams=range=tv:color_primaries=bt709:color_trc=bt709:colorspace=bt709";

#[derive(Clone, Copy)]
pub struct VideoFormat {
    pub width: u32,
    pub height: u32,
    pub bit_rate: u32,
    pub key_interval: u32,
    pub hevc: bool,
}

#[derive(Clone, Copy)]
pub struct VideoTime {
    pub ticks: i64,
    pub scale: i32,
}

impl VideoTime {
    fn nanoseconds(self) -> Option<u64> {
        let ticks = u128::from(u64::try_from(self.ticks).ok()?);
        let scale = u128::from(u32::try_from(self.scale).ok().filter(|scale| *scale > 0)?);
        u64::try_from((ticks * u128::from(SECOND) + scale / 2) / scale).ok()
    }
}

struct Picture {
    time: u64,
    rgba: Vec<u8>,
}

#[derive(Default)]
struct Feed {
    input: Option<UnixStream>,
    scale: i32,
    held: Option<Picture>,
}

enum Stage {
    Waiting,
    Running(Child),
    Ended,
}

pub struct VideoWriter {
    path: PathBuf,
    format: VideoFormat,
    encoder: &'static str,
    feed: Mutex<Feed>,
    stage: Mutex<Stage>,
}

fn lock<T>(value: &Mutex<T>) -> MutexGuard<'_, T> {
    value.lock().unwrap_or_else(PoisonError::into_inner)
}

impl VideoWriter {
    pub fn open(path: &Path, format: VideoFormat) -> Option<Self> {
        let fits = |edge: u32| edge.is_multiple_of(2) && (2..=MAX_EDGE).contains(&edge);
        if !fits(format.width) || !fits(format.height) {
            return None;
        }
        let encoders: &[_] = if format.hevc { &["libx265"] } else { &["libx264", "libopenh264"] };
        let limit = Instant::now() + TRIAL;
        let mut encoders = encoders.iter().take_while(|_| Instant::now() < limit);
        let encoder = encoders.find(|encoder| Self::works(format, encoder, limit))?;
        Some(Self::new(path, format, encoder))
    }

    fn new(path: &Path, format: VideoFormat, encoder: &'static str) -> Self {
        Self { path: path.into(), format, encoder, feed: Mutex::default(), stage: Mutex::new(Stage::Waiting) }
    }

    fn works(format: VideoFormat, encoder: &'static str, limit: Instant) -> bool {
        let Ok(folder) = tempfile::tempdir() else { return false };
        let path = folder.path().join("trial.mp4");
        let trial = Arc::new(Self::new(&path, format, encoder));
        let (send, answer) = channel();
        let writer = Arc::clone(&trial);
        let write = move || {
            let at = |ticks| VideoTime { ticks, scale: 1 };
            let added = [0, 1].into_iter().all(|time| writer.add(vec![0; format.bytes()], at(time)));
            let _ = send.send(added && writer.finish(at(3)));
        };
        let _ = thread::Builder::new().spawn(write);
        let written = answer.recv_timeout(limit.saturating_duration_since(Instant::now())) == Ok(true);
        trial.cancel();
        written && seconds(&path) == Some(3)
    }

    pub fn add(&self, rgba: Vec<u8>, time: VideoTime) -> bool {
        let mut feed = lock(&self.feed);
        let added = (rgba.len() == self.format.bytes()).then_some(()).and_then(|()| {
            let start = time.nanoseconds()?;
            self.send_held(&mut feed, start)?;
            if feed.scale == 0 {
                feed.scale = track_scale(time.scale);
            }
            feed.held = Some(Picture { time: start, rgba });
            Some(())
        });
        added.is_some() || self.fail()
    }

    pub fn finish(&self, end: VideoTime) -> bool {
        let mut feed = lock(&self.feed);
        let sent = end.nanoseconds().and_then(|end| self.send_held(&mut feed, end));
        let written = sent.and(feed.input.take()).is_some();
        written && self.completes() || self.fail()
    }

    pub fn cancel(&self) {
        let mut stage = lock(&self.stage);
        if let Stage::Running(child) = &mut *stage {
            let _ = child.kill();
            let _ = child.wait();
            let _ = remove_file(&self.path);
        }
        *stage = Stage::Ended;
    }

    fn fail(&self) -> bool {
        self.cancel();
        false
    }

    fn send_held(&self, feed: &mut Feed, end: u64) -> Option<()> {
        if matches!(*lock(&self.stage), Stage::Ended) {
            return None;
        }
        let Some(picture) = feed.held.take() else { return Some(()) };
        let length = end.checked_sub(picture.time).filter(|length| (1..=LONGEST_PICTURE).contains(length))?;
        if feed.input.is_none() {
            let mut input = self.start(feed.scale)?;
            input.write_all(&header(self.format, length)).ok()?;
            feed.input = Some(input);
        }
        let input = feed.input.as_mut()?;
        input.write_all(&block(picture.time, length, picture.rgba.len())).ok()?;
        input.write_all(&picture.rgba).ok()
    }

    fn start(&self, scale: i32) -> Option<UnixStream> {
        let mut stage = lock(&self.stage);
        if !matches!(*stage, Stage::Waiting) {
            return None;
        }
        let (input, output) = UnixStream::pair().ok()?;
        input.set_write_timeout(Some(STALL)).ok()?;
        File::create_new(&self.path).ok()?;
        let mut command = self.command(scale);
        let command = command.as_inner_mut().stdin(OwnedFd::from(output));
        let Ok(child) = command.stdout(Stdio::null()).stderr(Stdio::null()).spawn() else {
            let _ = remove_file(&self.path);
            return None;
        };
        *stage = Stage::Running(child);
        Some(input)
    }

    fn command(&self, scale: i32) -> FfmpegCommand {
        let mut command = process::command();
        command
            .args(["-protocol_whitelist", "pipe", "-codec_whitelist", "rawvideo", "-copyts"])
            .args(["-f", "matroska", "-i", "pipe:0", "-map", "0:v:0", "-vf", COLORS])
            .args(["-c:v", self.encoder, "-b:v", &self.format.bit_rate.to_string()])
            .args(["-g", &self.format.key_interval.to_string(), "-bf", "0"])
            .args(["-fps_mode", "passthrough", "-enc_time_base", &format!("1/{scale}")])
            .args(["-tag:v", if self.format.hevc { "hvc1" } else { "avc1" }])
            .args(["-f", "mp4", "-y"])
            .arg(&self.path);
        command
    }

    fn completes(&self) -> bool {
        let deadline = Instant::now() + FINISH;
        while Instant::now() < deadline {
            let mut stage = lock(&self.stage);
            let Stage::Running(child) = &mut *stage else { return false };
            match child.try_wait() {
                Ok(Some(status)) if status.success() && self.has_content() => {
                    *stage = Stage::Ended;
                    return true;
                }
                Ok(None) => {}
                _ => return false,
            }
            drop(stage);
            thread::sleep(Duration::from_millis(2));
        }
        false
    }

    fn has_content(&self) -> bool {
        metadata(&self.path).is_ok_and(|file| file.len() > 0)
    }
}

impl Drop for VideoWriter {
    fn drop(&mut self) {
        self.cancel();
    }
}

impl VideoFormat {
    fn bytes(self) -> usize {
        self.width as usize * self.height as usize * 4
    }
}

fn seconds(path: &Path) -> Option<u32> {
    let file = read(path).ok()?;
    let start = file.windows(4).position(|name| name == b"mvhd")?;
    let field = |at| Some(u32::from_be_bytes(*file.get(start + at..)?.first_chunk()?));
    field(20)?.checked_div(field(16)?)
}

fn track_scale(scale: i32) -> i32 {
    match scale {
        1..90_000 => scale * ((89_999 + scale) / scale),
        _ => scale.clamp(1, FINEST_SCALE),
    }
}

fn element(id: u32, body: &[u8], after: usize) -> Vec<u8> {
    let id = id.to_be_bytes();
    let size = (1 << 56) | (body.len() + after) as u64;
    let start = id.iter().position(|byte| *byte != 0).unwrap_or(0);
    [&id[start..], &size.to_be_bytes(), body].concat()
}

fn number(id: u32, value: u64) -> Vec<u8> {
    element(id, &value.to_be_bytes(), 0)
}

fn header(format: VideoFormat, step: u64) -> Vec<u8> {
    let kind = [element(0x4282, b"matroska", 0), number(0x4287, 4), number(0x4285, 2)].concat();
    let clock = number(0x2a_d7b1, 1);
    let size = [number(0xb0, format.width.into()), number(0xba, format.height.into()), element(0x2e_b524, b"RGBA", 0)].concat();
    let track = [
        number(0xd7, 1),
        number(0x73c5, 1),
        number(0x83, 1),
        number(0x23_e383, step),
        element(0x86, b"V_UNCOMPRESSED", 0),
        element(0xe0, &size, 0),
    ];
    let endless = [0x18, 0x53, 0x80, 0x67, 0x01, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff];
    [
        element(0x1a45_dfa3, &kind, 0),
        endless.to_vec(),
        element(0x1549_a966, &clock, 0),
        element(0x1654_ae6b, &element(0xae, &track.concat(), 0), 0),
    ]
    .concat()
}

fn block(time: u64, length: u64, bytes: usize) -> Vec<u8> {
    let picture = element(0xa1, &[0x81, 0, 0, 0], bytes);
    let group = element(0xa0, &[number(0x9b, length), picture].concat(), bytes);
    element(0x1f43_b675, &[number(0xe7, time), group].concat(), bytes)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{
        loom_media_close, loom_media_duration, loom_media_frame_at, loom_media_frame_count,
        loom_media_frame_start, loom_media_height, loom_media_open_path, loom_media_width,
    };

    const PAINTS: [[u8; 4]; 3] = [[220, 40, 40, 255], [40, 40, 220, 255], [240, 200, 20, 255]];
    const SMALL: VideoFormat =
        VideoFormat { width: 96, height: 64, bit_rate: 4_000_000, key_interval: 3, hevc: false };

    fn picture(format: VideoFormat, index: usize) -> Vec<u8> {
        let half = format.bytes() / 8;
        let paint = |shift: usize| PAINTS[(index + shift) % 3].repeat(half);
        [paint(0), paint(1)].concat()
    }

    fn at(ticks: i64, scale: i32) -> VideoTime {
        VideoTime { ticks, scale }
    }

    fn write(path: &Path, format: VideoFormat, times: &[VideoTime]) -> bool {
        let (end, starts) = times.split_last().unwrap();
        let writer = VideoWriter::open(path, format).unwrap();
        let add = |(index, time): (usize, &VideoTime)| writer.add(picture(format, index), *time);
        starts.iter().enumerate().all(add) && writer.finish(*end)
    }

    fn matches(found: f64, time: VideoTime) -> bool {
        (found - time.ticks as f64 / f64::from(time.scale)).abs() < 2e-5
    }

    #[test]
    fn every_picture_keeps_its_time_and_colors() {
        let folder = tempfile::tempdir().unwrap();
        let film: Vec<_> = (0..=30).map(|index| at(index * 1_001, 30_000)).collect();
        let uneven = [at(0, 1), at(1, 10), at(3, 20), at(400, 1_000), at(41, 100), at(141, 100)];
        let fine = [0, 16_666_667, 50_000_000, 1_000_000_000].map(|time| at(time, 1_000_000_000));
        for (index, times) in [&uneven, &film[..], &uneven[..2], &fine].into_iter().enumerate() {
            let path = folder.path().join(format!("{index} : видео.mp4"));
            assert!(write(&path, SMALL, times));
            let movie = loom_media_open_path(path.to_str().unwrap().as_bytes().into());
            assert_eq!((loom_media_width(movie), loom_media_height(movie)), (96, 64));
            assert_eq!(loom_media_frame_count(movie) as usize, times.len() - 1);
            for (frame, time) in times[..times.len() - 1].iter().enumerate() {
                let start = loom_media_frame_start(movie, frame as u32);
                assert!(matches(start, *time), "{index}: {frame} at {start}");
                let mut shown = vec![0; SMALL.bytes()];
                assert!(loom_media_frame_at(movie, start + 1e-4, shown.as_mut_slice().into()));
                let expected = picture(SMALL, frame);
                for pixel in [8 * 96 + 48, 56 * 96 + 48].map(|pixel| pixel * 4) {
                    let bytes = pixel..pixel + 4;
                    let far = bytes.map(|byte| shown[byte].abs_diff(expected[byte])).max();
                    assert!(far < Some(12), "{index}: {frame} differs by {far:?}");
                }
            }
            let duration = loom_media_duration(movie);
            assert!(matches(duration, times[times.len() - 1]), "{index}: ends at {duration}");
            loom_media_close(movie);
        }
    }

    #[test]
    fn a_refused_picture_ends_the_video_and_removes_it() {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("video.mp4");
        for bad in [at(1, 10), at(0, 10), at(-1, 10), at(3, 0), at(20_000, 10)] {
            let writer = VideoWriter::open(&path, SMALL).unwrap();
            assert!(writer.add(picture(SMALL, 0), at(0, 10)));
            assert!(writer.add(picture(SMALL, 1), at(1, 10)));
            assert!(path.exists());
            assert!(!writer.add(picture(SMALL, 2), bad));
            assert!(!path.exists());
            assert!(!writer.add(picture(SMALL, 2), at(2, 10)) && !writer.finish(at(3, 10)));
        }
        let writer = VideoWriter::open(&path, SMALL).unwrap();
        assert!(!writer.finish(at(1, 10)));
        let writer = VideoWriter::open(&path, SMALL).unwrap();
        assert!(writer.add(picture(SMALL, 0), at(0, 10)) && !writer.add(vec![0; 8], at(1, 10)));
        assert!(!path.exists());
        assert!(VideoWriter::open(&path, VideoFormat { width: 95, ..SMALL }).is_none());
    }

    #[test]
    fn a_file_that_is_there_stays() {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("video.mp4");
        std::fs::write(&path, "kept").unwrap();
        assert!(!write(&path, SMALL, &[at(0, 10), at(1, 10)]));
        assert_eq!(std::fs::read(&path).unwrap(), b"kept");
        assert!(!write(&folder.path().join("missing/video.mp4"), SMALL, &[at(0, 10), at(1, 10)]));
    }

    #[test]
    fn cancelling_from_another_thread_frees_a_blocked_writer() {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("video.mp4");
        let large = VideoFormat { width: 1_920, height: 1_080, ..SMALL };
        let writer = VideoWriter::open(&path, large).unwrap();
        thread::scope(|scope| {
            let add = |index: &i64| writer.add(picture(large, *index as usize), at(*index, 60));
            let feeding = scope.spawn(move || (0..100_000).take_while(add).count());
            while !path.exists() {
                thread::sleep(Duration::from_millis(1));
            }
            let started = Instant::now();
            writer.cancel();
            assert!(!path.exists());
            assert!(feeding.join().unwrap() < 100_000);
            assert!(started.elapsed() < Duration::from_secs(5));
        });
        drop(writer);
        assert!(!path.exists());
    }
}
