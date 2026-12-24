use super::{
    MAX_DURATION, MAX_FRAMES, MAX_INFO, MAX_PIXELS, Media, SECOND, Size, Source, frames::Frames,
    premultiply, process, read_bounded,
};
use ffmpeg_sidecar::command::FfmpegCommand;
use std::{
    io::{BufRead, BufReader, Read, Write},
    process::{ChildStderr, ChildStdout},
    sync::{
        Arc, LazyLock, Mutex, OnceLock, Weak,
        mpsc::{Sender, channel},
    },
    thread,
    time::{Duration, Instant},
};
use tempfile::NamedTempFile;

const MAX_CLIP_FRAMES: usize = 18_000;
const MAX_TIMELINE: usize = 2 << 20;
const MAX_SKIP: usize = 60;
const MIN_SHOWN: usize = 16;
const MAX_REORDERED: usize = 16;
const DISCARDED: u32 = 4;
const IDLE: Duration = Duration::from_secs(2);
const SCALED: &str = "scale=round(iw*sar):ih";
const EDGES: [&str; 4] = ["-map", "[row]", "-map", "[column]"];

struct Input {
    file: NamedTempFile,
    demuxer: &'static str,
    decoder: &'static str,
    is_fragmented: bool,
    seems_short: bool,
    is_plain_hd: bool,
}

fn after_box(data: &[u8]) -> Option<&[u8]> {
    let size = match u32::from_be_bytes(*data.first_chunk()?) {
        1 => u64::from_be_bytes(*data.get(8..)?.first_chunk()?),
        size => size.into(),
    };
    data.get(usize::try_from(size).ok().filter(|size| *size >= 8)?..)
}

fn boxes(mut data: &[u8]) -> impl Iterator<Item = (&[u8], &[u8])> {
    std::iter::from_fn(move || {
        let (kind, rest) = (data.get(4..8)?, data);
        let (head, size) = match u32::from_be_bytes(*data.first_chunk()?) {
            0 => (8, data.len()),
            1 => {
                let long = u64::from_be_bytes(*data.get(8..)?.first_chunk()?);
                (16, usize::try_from(long).ok()?)
            }
            size => (8, size as usize),
        };
        let body = rest.get(head..size.min(rest.len()))?;
        data = rest.get(size..).unwrap_or_default();
        Some((kind, body))
    })
}

fn has_fragments(data: &[u8]) -> bool {
    boxes(data).any(|(kind, _)| kind == b"moof")
}

fn inside<'a>(data: &'a [u8], name: &'static [u8]) -> impl Iterator<Item = &'a [u8]> {
    boxes(data).filter_map(move |(kind, body)| (kind == name).then_some(body))
}

fn is_plain_hd(data: &[u8]) -> bool {
    let entry = inside(data, b"moov")
        .flat_map(|body| inside(body, b"trak"))
        .flat_map(|body| inside(body, b"mdia"))
        .flat_map(|body| inside(body, b"minf"))
        .flat_map(|body| inside(body, b"stbl"))
        .flat_map(|body| inside(body, b"stsd"))
        .flat_map(|body| boxes(body.get(8..).unwrap_or_default()))
        .find_map(|(kind, body)| matches!(kind, b"avc1" | b"avc3").then_some(body))
        .unwrap_or_default();
    let Some(&[a, b, c, d]) = entry.get(24..).and_then(|size| size.first_chunk()) else {
        return false;
    };
    let (width, height) = (u16::from_be_bytes([a, b]), u16::from_be_bytes([c, d]));
    let mut details = boxes(entry.get(78..).unwrap_or_default());
    (width >= 1280 || height > 576)
        && !details.any(|(kind, body)| kind == b"colr" && names_matrix(body))
}

fn names_matrix(color: &[u8]) -> bool {
    matches!(color, [b'n', b'c', b'l', b'c' | b'x', _, _, _, _, a, b, ..] if [*a, *b] != [0, 2])
}

struct Contents {
    frames: usize,
    width: u64,
    height: u64,
}

fn mov_contents(mut data: &[u8]) -> Option<Contents> {
    let (mut frames, mut is_sound, mut sizes) = (0, false, [0; 4]);
    while let Some(kind) = data.get(4..8) {
        let number = |at: usize| Some(u32::from_be_bytes(*data.get(at..)?.first_chunk()?));
        match kind {
            b"trak" => is_sound = false,
            b"smhd" => is_sound = true,
            b"stsd" if !is_sound => sizes = *data.get(48..)?.first_chunk()?,
            b"stsz" if !is_sound => frames += number(16)? as usize,
            b"trun" => frames += number(12)? as usize,
            _ => {}
        }
        data = match kind {
            b"moov" | b"trak" | b"mdia" | b"minf" | b"stbl" | b"moof" | b"traf" => &data[8..],
            _ => after_box(data)?,
        };
    }
    let [a, b, c, d] = sizes;
    let [width, height] = [[a, b], [c, d]].map(|edge| u16::from_be_bytes(edge).into());
    Some(Contents {
        frames,
        width,
        height,
    })
}

fn matroska_number(data: &[u8]) -> Option<(u64, &[u8])> {
    let length = data.first()?.leading_zeros() as usize + 1;
    let (number, rest) = data.split_at_checked(length).filter(|_| length <= 8)?;
    let number = number
        .iter()
        .fold(0, |all, &byte| all << 8 | u64::from(byte));
    Some((number, rest))
}

fn matroska_contents(mut data: &[u8]) -> Option<Contents> {
    let (mut frames, mut width, mut height) = (0, 0, 0);
    while !data.is_empty() {
        let (kind, rest) = matroska_number(data)?;
        let (size, body) = matroska_number(rest)?;
        let mark = 1 << (7 * (rest.len() - body.len()));
        let inside = usize::try_from(size ^ mark).ok();
        let number = || {
            let bytes = body.get(..inside?).filter(|bytes| bytes.len() <= 4)?;
            Some(
                bytes
                    .iter()
                    .fold(0, |all, &byte| all << 8 | u64::from(byte)),
            )
        };
        match kind {
            0xa0 | 0xa3 => frames += 1,
            0xb0 => width = number()?,
            0xba => height = number()?,
            _ => {}
        }
        data = match kind {
            0x1853_8067 | 0x1654_ae6b | 0xae | 0xe0 | 0x1f43_b675 => body,
            _ => body.get(inside?..)?,
        };
    }
    Some(Contents {
        frames,
        width,
        height,
    })
}

fn seems_short(data: &[u8], demuxer: &str) -> bool {
    let contents = match demuxer {
        "mov" => mov_contents(data),
        _ => matroska_contents(data),
    };
    contents.is_some_and(|contents| {
        let edges = u32::try_from(contents.width)
            .ok()
            .zip(u32::try_from(contents.height).ok());
        contents.frames > 0
            && edges
                .and_then(|(width, height)| Size::new(width, height))
                .is_some_and(|size| Frames::new(size).fits(contents.frames))
    })
}

impl Input {
    fn new(data: &[u8], demuxer: &'static str, decoder: &'static str) -> Option<Self> {
        let mut file = NamedTempFile::new().ok()?;
        file.write_all(data).ok()?;
        Some(Self {
            file,
            demuxer,
            decoder,
            is_fragmented: demuxer == "mov" && has_fragments(data),
            seems_short: seems_short(data, demuxer),
            is_plain_hd: demuxer == "mov" && is_plain_hd(data),
        })
    }

    fn input(&self, from: Option<i64>) -> FfmpegCommand {
        let mut command = process::command();
        command
            .args(["-max_pixels", &MAX_PIXELS.to_string()])
            .args(["-codec_whitelist", self.decoder, "-threads", "1"])
            .args(["-f", self.demuxer, "-c:v", self.decoder]);
        if self.is_plain_hd {
            command.args(["-colorspace", "bt709"]);
        }
        if let Some(from) = from {
            command.args(["-ss", &format!("{from}us")]);
        }
        command.arg("-i").arg(self.file.path());
        command
    }

    fn command(&self, from: Option<i64>, frames: usize) -> FfmpegCommand {
        let mut command = self.input(from);
        pictures(command.args(["-map", "0:v:0", "-vf", SCALED]), frames);
        command
    }

    fn edges(&self, pictures: &str) -> FfmpegCommand {
        let mut command = self.input(None);
        let copies = if pictures.is_empty() { 2 } else { 3 };
        command.args([
            "-filter_complex",
            &format!(
                "[0:v:0]{SCALED},split={copies}[wide][tall]{pictures};\
                 [wide]crop=iw:1:0:0:exact=1[row];[tall]crop=1:ih:0:0:exact=1[column]"
            ),
        ]);
        command
    }

    fn open(self) -> Option<Media> {
        let count = Arc::new(OnceLock::new());
        let (whole, packets) = thread::scope(|scope| {
            let packets = scope.spawn(|| {
                if self.seems_short {
                    return None;
                }
                let times = packet_times(&self.packets()?)?;
                let _ = count.set(times.len());
                Some(times)
            });
            let whole = self.whole(Arc::clone(&count));
            (whole, packets.join().ok().flatten())
        });
        let (frames, info) = whole?;
        if let Some(frames) = frames {
            return from_streams(&info, frames);
        }
        let shown = timeline(info.get(..=info.rfind('\n')?)?, MAX_CLIP_FRAMES)?;
        let timeline = self.timeline(packets, &shown)?;
        self.streamed(timeline)
    }

    fn timeline(&self, packets: Option<Vec<(i64, u64)>>, shown: &Timeline) -> Option<Timeline> {
        packets
            .or_else(|| packet_times(&self.packets()?))
            .and_then(|times| packet_timeline(&times, shown))
            .or_else(|| timeline(&self.decoded()?, MAX_CLIP_FRAMES))
    }

    fn whole(&self, count: Arc<OnceLock<usize>>) -> Option<(Option<Frames>, String)> {
        let mut command = self.edges("[whole]");
        pictures(command.args(EDGES), MAX_FRAMES + 1);
        command.args(["-flush_packets", "1", "-f", "framecrc", "pipe:2"]);
        pictures(command.args(["-map", "[whole]"]), MAX_FRAMES + 1);
        command.args(["-f", "rawvideo", "pipe:1"]);
        let (send, size) = channel();
        let (frames, info) = process::run(
            command,
            move |output| read_frames(output, Frames::new(size.recv().ok()?), &count),
            |info| read_info(info, send),
        )?;
        Some((frames, String::from_utf8(info).ok()?))
    }

    fn packets(&self) -> Option<String> {
        let mut command = self.input(None);
        limited(command.args(["-map", "0:v:0"]), MAX_CLIP_FRAMES + 1).args(["-c:v", "copy"]);
        listed(command)
    }

    fn decoded(&self) -> Option<String> {
        let mut command = self.edges("");
        pictures(command.args(EDGES), MAX_CLIP_FRAMES + 1);
        listed(command)
    }

    fn streamed(self, timeline: Timeline) -> Option<Media> {
        let Timeline {
            size,
            first,
            starts,
            duration,
        } = timeline;
        (duration <= MAX_DURATION).then(|| Media {
            size,
            starts,
            duration,
            source: Source::Clip(Clip {
                input: self,
                first,
                player: Arc::default(),
            }),
        })
    }
}

fn limited(command: &mut FfmpegCommand, frames: usize) -> &mut FfmpegCommand {
    command
        .args(["-map_metadata", "-1", "-threads", "1"])
        .args(["-frames:v", &frames.to_string()])
}

fn pictures(command: &mut FfmpegCommand, frames: usize) {
    limited(command, frames)
        .args(["-fps_mode", "passthrough", "-enc_time_base", "1:1000000"])
        .args(["-pix_fmt", "rgba", "-c:v", "rawvideo"]);
}

fn listed(mut command: FfmpegCommand) -> Option<String> {
    command.args(["-f", "framecrc", "pipe:1"]);
    let (info, _) = process::run(
        command,
        |output| read_bounded(output, MAX_TIMELINE),
        |info| read_bounded(info, MAX_INFO),
    )?;
    String::from_utf8(info?).ok()
}

pub(super) fn decode(data: &[u8], demuxer: &'static str, decoder: &'static str) -> Option<Media> {
    Input::new(data, demuxer, decoder)?.open()
}

struct Player {
    frames: process::Frames,
    next: usize,
    pixels: Vec<u8>,
    used: Instant,
}

type Seat = Mutex<Option<Player>>;

static SEATS: LazyLock<Mutex<Vec<Weak<Seat>>>> = LazyLock::new(Default::default);

pub(super) struct Clip {
    input: Input,
    first: i64,
    player: Arc<Seat>,
}

impl Clip {
    pub(super) fn render(&self, index: usize, starts: &[u64], out: &mut [u8]) -> Option<()> {
        self.show(index, starts, out.len(), |pixels| {
            out.copy_from_slice(pixels);
        })
    }

    pub(super) fn take(&self, index: usize, starts: &[u64], bytes: usize) -> Option<Vec<u8>> {
        self.show(index, starts, bytes, std::mem::take)
    }

    fn show<T>(
        &self,
        index: usize,
        starts: &[u64],
        bytes: usize,
        hand: impl FnOnce(&mut Vec<u8>) -> T,
    ) -> Option<T> {
        let mut seat = self.player.lock().ok()?;
        let near = seat.as_ref().is_some_and(|player| {
            let first = player.next + usize::from(player.pixels.is_empty());
            (first..=player.next + MAX_SKIP).contains(&(index + 1))
        });
        let mut player = match seat.take() {
            Some(player) if near => player,
            _ => self.start(index, starts, bytes)?,
        };
        while player.next <= index {
            player.pixels = player.frames.next()?;
            player.next += 1;
            if player.next > index && self.input.decoder != "h264" {
                premultiply(&mut player.pixels);
            }
        }
        let shown = hand(&mut player.pixels);
        player.used = Instant::now();
        *seat = Some(player);
        Some(shown)
    }

    fn start(&self, index: usize, starts: &[u64], bytes: usize) -> Option<Player> {
        let mut seats = SEATS.lock().ok()?;
        seats.retain(|seat| {
            let Some(seat) = seat.upgrade() else {
                return false;
            };
            if Arc::ptr_eq(&seat, &self.player) {
                return false;
            }
            let Ok(mut player) = seat.try_lock() else {
                return true;
            };
            player.take_if(|player| player.used.elapsed() > IDLE);
            player.is_some()
        });
        seats.push(Arc::downgrade(&self.player));
        drop(seats);
        let shown = index
            .checked_sub(1)
            .map(|before| starts[before].midpoint(starts[index]));
        let earlier = shown
            .filter(|_| self.input.is_fragmented)
            .map(|_| starts[index.saturating_sub(MAX_REORDERED)]);
        let from = earlier.or(shown).map(|from| self.first + from as i64);
        let mut command = self.input.command(from, starts.len() - index);
        if let Some((from, shown)) = earlier.zip(shown) {
            command.args(["-ss", &format!("{}us", shown - from)]);
        }
        command.args(["-f", "rawvideo", "pipe:1"]);
        Some(Player {
            frames: process::Frames::start(command, bytes)?,
            next: index,
            pixels: Vec::new(),
            used: Instant::now(),
        })
    }
}

struct Timeline {
    size: Size,
    first: i64,
    starts: Vec<u64>,
    duration: u64,
}

impl Timeline {
    fn new(size: Size, times: &[(i64, u64)]) -> Option<Self> {
        let &(first, _) = times.first()?;
        let mut starts = Vec::with_capacity(times.len());
        for (time, _) in times {
            let start = u64::try_from(time.checked_sub(first)?).ok()?;
            if starts.last().is_some_and(|&previous| start <= previous) {
                return None;
            }
            starts.push(start);
        }
        let (&last, &(_, mut delay)) = (starts.last()?, times.last()?);
        if delay <= 1 {
            delay = starts
                .iter()
                .rev()
                .nth(1)
                .map_or(SECOND / 30, |&prev| last - prev);
        }
        Some(Self {
            size,
            first,
            starts,
            duration: last.checked_add(delay)?,
        })
    }
}

fn read_info(info: ChildStderr, size: Sender<Size>) -> Option<Vec<u8>> {
    let mut info = BufReader::new(info);
    let mut header = Vec::new();
    loop {
        let mut line = info.by_ref().take((MAX_INFO - header.len()) as u64);
        if line.read_until(b'\n', &mut header).ok()? == 0 {
            break;
        }
        if let Some(found) = dimensions(std::str::from_utf8(&header).ok()?) {
            size.send(found).ok()?;
            break;
        }
    }
    drop(size);
    read_bounded(header.as_slice().chain(info), MAX_INFO)
}

fn read_frames(
    mut output: ChildStdout,
    mut frames: Frames,
    count: &OnceLock<usize>,
) -> Option<Frames> {
    let mut frame = Vec::new();
    for shown in 0.. {
        frame.clear();
        let mut input = output.by_ref().take(frames.size.bytes as u64);
        let read = input.read_to_end(&mut frame).ok()?;
        if count.get().is_some_and(|&count| !frames.fits(count)) {
            if read == 0 || shown >= MIN_SHOWN {
                return None;
            }
            continue;
        }
        if read == 0 {
            return Some(frames);
        }
        frame = frames.push(frame)?;
    }
    None
}

fn dimensions(info: &str) -> Option<Size> {
    let edge = |name| info.lines().find_map(|line: &str| line.strip_prefix(name));
    let w = edge("#dimensions 0: ")?.strip_suffix("x1")?;
    let h = edge("#dimensions 1: ")?.strip_prefix("1x")?;
    Size::new(w.parse().ok()?, h.parse().ok()?)
}

fn from_streams(info: &str, frames: Frames) -> Option<Media> {
    let timeline = timeline(info, MAX_FRAMES)?;
    Media::animation(timeline.starts, timeline.duration, frames)
}

fn timeline(info: &str, limit: usize) -> Option<Timeline> {
    let size = dimensions(info)?;
    if !info.lines().any(|line| line == "#tb 0: 1/1000000") {
        return None;
    }
    let mut times = Vec::new();
    for line in info.lines().filter(|s| !s.starts_with('#')) {
        let mut fields = line.split(',').map(str::trim);
        let is_row = fields.next()? == "0";
        let start = fields.nth(1)?.parse().ok()?;
        let delay = fields.next()?.parse().ok()?;
        let edge = if is_row { size.width } else { size.height };
        if fields.next()?.parse::<usize>().ok()? != edge as usize * 4 {
            return None;
        }
        if is_row {
            if times.len() >= limit {
                return None;
            }
            times.push((start, delay));
        }
    }
    Timeline::new(size, &times)
}

fn packet_times(info: &str) -> Option<Vec<(i64, u64)>> {
    let (seconds, ticks) = info
        .lines()
        .find_map(|line| line.strip_prefix("#tb 0: "))?
        .split_once('/')?;
    let (seconds, ticks): (u32, u32) = (seconds.parse().ok()?, ticks.parse().ok()?);
    let scale = i128::from(seconds) * i128::from(SECOND);
    let ticks = i128::from(ticks);
    let micros = |time: i64| {
        let scaled = i128::from(time) * scale;
        let half = ticks / 2 * scaled.signum();
        i64::try_from((scaled + half).checked_div(ticks)?).ok()
    };
    let mut times = Vec::new();
    for line in info.lines().filter(|s| !s.starts_with('#')) {
        let fields: Vec<_> = line.split(',').map(str::trim).collect();
        let flags = fields.iter().find_map(|field| field.strip_prefix("F=0x"));
        if fields[0] != "0" || times.len() >= MAX_CLIP_FRAMES {
            return None;
        }
        if u32::from_str_radix(flags.unwrap_or("0"), 16).ok()? & DISCARDED != 0 {
            continue;
        }
        let start = micros(fields.get(2)?.parse().ok()?)?;
        let delay = u64::try_from(micros(fields.get(3)?.parse().ok()?)?).ok()?;
        times.push((start, delay));
    }
    times.sort_unstable();
    Some(times)
}

fn packet_timeline(times: &[(i64, u64)], shown: &Timeline) -> Option<Timeline> {
    let timeline = Timeline::new(shown.size, times)?;
    (timeline.first == shown.first && timeline.starts.starts_with(&shown.starts))
        .then_some(timeline)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::MAX_OUTPUT;

    fn black(count: usize) -> Frames {
        let mut frames = Frames::new(Size::new(1, 1).unwrap());
        for _ in 0..count {
            frames.push(vec![0; 4]).unwrap();
        }
        frames
    }

    #[test]
    fn variable_pts_and_malformed_output() {
        let header = "#tb 0: 1/1000000\n#dimensions 0: 1x1\n#dimensions 1: 1x1\n";
        let valid = format!("{header}0,0,90,10,4,0\n1,0,90,10,4,0\n0,0,100,35,4,0\n0,0,135,25,4,0");
        let media = from_streams(&valid, black(3)).unwrap();
        assert_eq!(media.starts, [0, 10, 45]);
        assert_eq!(media.duration, 70);
        assert!(from_streams(&valid, black(2)).is_none());
        for bad in [
            "",
            "0,0,0,10,4,0\n0,0,-1,10,4,0",
            "0,0,0,10,7,0",
            "0,0,0,10,4,0\n1,0,0,10,8,0\n0,0,10,10,4,0",
            "0,0,-1,10,4,0\n0,0,9223372036854775807,10,4,0",
            "0,0,0,10,4,0\n0,0,5,18446744073709551615,4,0",
        ] {
            assert!(from_streams(&format!("{header}{bad}"), black(2)).is_none());
        }
    }

    #[test]
    fn a_row_and_a_column_give_the_size() {
        let size = |info| dimensions(info).map(|size| (size.width, size.height));
        assert_eq!(
            size("#dimensions 0: 512x1\n#dimensions 1: 1x100\n"),
            Some((512, 100))
        );
        for bad in [
            "#dimensions 0: 512x1\n",
            "#dimensions 0: 512x100\n#dimensions 1: 1x100\n",
            "#dimensions 0: 0x1\n#dimensions 1: 1x9\n",
        ] {
            assert_eq!(size(bad), None, "{bad}");
        }
    }

    #[test]
    #[cfg(unix)]
    fn a_partial_last_frame_is_refused() {
        for (bytes, count) in [("12345678", Some(2)), ("1234567", None)] {
            let mut child = std::process::Command::new("printf")
                .arg(bytes)
                .stdout(std::process::Stdio::piped())
                .spawn()
                .unwrap();
            let empty = Frames::new(Size::new(1, 1).unwrap());
            let frames = read_frames(child.stdout.take().unwrap(), empty, &OnceLock::new());
            assert_eq!(frames.map(|frames| frames.len()), count);
            child.wait().unwrap();
        }
    }

    fn decoded_timeline(input: &Input) -> Option<Timeline> {
        timeline(&input.decoded()?, MAX_CLIP_FRAMES)
    }

    fn streamed(input: Input) -> Option<Media> {
        let timeline = decoded_timeline(&input)?;
        input.streamed(timeline)
    }

    #[test]
    #[cfg(unix)]
    fn a_clip_known_to_be_long_is_not_kept() {
        for (packets, count) in [(5, Some(5)), (MAX_FRAMES, Some(5)), (MAX_FRAMES + 1, None)] {
            let mut child = std::process::Command::new("printf")
                .arg("12345678901234567890")
                .stdout(std::process::Stdio::piped())
                .spawn()
                .unwrap();
            let empty = Frames::new(Size::new(1, 1).unwrap());
            let known = OnceLock::from(packets);
            let frames = read_frames(child.stdout.take().unwrap(), empty, &known);
            assert_eq!(frames.map(|frames| frames.len()), count);
            child.wait().unwrap();
        }
    }

    fn trimmed(ticks: u32) -> Vec<u8> {
        let mut data = include_bytes!("../fixtures/long.mp4").to_vec();
        let edit = data.windows(4).position(|name| name == b"elst").unwrap() + 16;
        let start = u32::from_be_bytes(data[edit..edit + 4].try_into().unwrap()) + ticks;
        data[edit..edit + 4].copy_from_slice(&start.to_be_bytes());
        data
    }

    #[test]
    fn packets_give_the_times_of_the_decoded_frames() {
        let long = include_bytes!("../fixtures/long.mp4").to_vec();
        let (cut, uneven) = (trimmed(512 * 7), trimmed(512 * 130 + 100));
        let short = include_bytes!("../fixtures/sample.mp4").to_vec();
        let webm = include_bytes!("../fixtures/sample.webm").to_vec();
        for (data, demuxer, decoder, count) in [
            (long, "mov", "h264", 660),
            (cut, "mov", "h264", 653),
            (uneven, "mov", "h264", 529),
            (short, "mov", "h264", 5),
            (webm, "matroska", "libvpx-vp9", 5),
        ] {
            let input = Input::new(&data, demuxer, decoder).unwrap();
            let decoded = decoded_timeline(&input).unwrap();
            let packets = input
                .packets()
                .and_then(|info| packet_timeline(&packet_times(&info)?, &decoded))
                .unwrap();
            assert_eq!(packets.starts.len(), count);
            assert_eq!(packets.starts, decoded.starts);
            assert_eq!(packets.first, decoded.first);
            assert_eq!(packets.duration, decoded.duration);
        }
    }

    #[test]
    fn packets_are_sorted_rounded_and_checked_against_the_shown_frames() {
        let shown = |first, starts: &[u64]| Timeline {
            size: Size::new(1, 1).unwrap(),
            first,
            starts: starts.to_vec(),
            duration: 0,
        };
        let packets = "#tb 0: 1/90000\n#dimensions 0: 9x9\n0,-2,-3,1,70,0,F=0x5\n0,-1,0,1,9,0\n0,0,4,1,9,0,F=0x0\n0,1,1,2,9,0,F=0x0";
        let read = |shown| packet_timeline(&packet_times(packets)?, &shown);
        let timeline = read(shown(0, &[0, 11])).unwrap();
        assert_eq!(timeline.starts, [0, 11, 44]);
        assert_eq!((timeline.first, timeline.duration), (0, 55));
        assert_eq!(timeline.size.bytes, 4);
        assert!(read(shown(0, &[0, 12])).is_none());
        assert!(read(shown(0, &[0, 11, 44, 55])).is_none());
        assert!(read(shown(11, &[0, 11])).is_none());
        for (from, to) in [
            ("1/90000", "1/0"),
            ("0,1,1,", "0,1,4,"),
            ("0,1,1,", "0,1,NOPTS,"),
            ("0,1,1,", "1,1,1,"),
            ("0,1,1,2,", "0,1,1,-2,"),
            ("F=0x0\n", "F=0xyz\n"),
        ] {
            assert!(packets.contains(from));
            let times = packet_times(&packets.replacen(from, to, 1));
            assert!(
                times
                    .and_then(|times| packet_timeline(&times, &shown(0, &[0])))
                    .is_none()
            );
        }
    }

    #[test]
    fn a_long_clip_with_a_cut_start_opens_and_plays_from_the_cut() {
        let (whole, cut) = (include_bytes!("../fixtures/long.mp4"), trimmed(512 * 7));
        let (whole, cut) = (Media::open(whole).unwrap(), Media::open(&cut).unwrap());
        assert!(matches!(cut.source, Source::Clip(_)));
        assert_eq!(cut.starts.len(), 653);
        let (mut expected, mut out) = (vec![0; whole.size.bytes], vec![0; cut.size.bytes]);
        for index in [0, 1, 300, 652, 5] {
            whole
                .render(
                    whole.starts[index + 7] as f64 / SECOND as f64,
                    &mut expected,
                )
                .unwrap();
            cut.render(cut.starts[index] as f64 / SECOND as f64, &mut out)
                .unwrap();
            assert!(out == expected, "{index}");
        }
    }

    #[test]
    fn only_packets_that_miss_the_shown_frames_are_decoded_again() {
        let data = include_bytes!("../fixtures/long.mp4");
        let input = Input::new(data, "mov", "h264").unwrap();
        let decoded = decoded_timeline(&input).unwrap();
        let shown = || {
            let times: Vec<_> = decoded.starts[..16]
                .iter()
                .map(|&at| (at as i64, 1))
                .collect();
            Timeline::new(decoded.size, &times).unwrap()
        };
        let mut times = packet_times(&input.packets().unwrap()).unwrap();
        times.pop();
        let trusted = input.timeline(Some(times.clone()), &shown()).unwrap();
        assert_eq!(trusted.starts, decoded.starts[..659]);
        times.remove(3);
        for packets in [Some(times), None] {
            let checked = input.timeline(packets, &shown()).unwrap();
            assert_eq!(checked.starts, decoded.starts);
            assert_eq!(checked.duration, decoded.duration);
        }
    }

    fn assert_streams_like_whole(
        name: &str,
        demuxer: &'static str,
        decoder: &'static str,
        order: &[usize],
    ) {
        let data = std::fs::read(format!("fixtures/{name}")).unwrap();
        let input = Input::new(&data, demuxer, decoder).unwrap();
        let mut command = input.command(None, MAX_CLIP_FRAMES);
        command.args(["-f", "rawvideo", "pipe:1"]);
        let mut whole = process::run(
            command,
            |output| read_bounded(output, MAX_OUTPUT),
            |info| read_bounded(info, MAX_INFO),
        )
        .unwrap()
        .0
        .unwrap();
        premultiply(&mut whole);
        let clip = streamed(input).unwrap();
        let bytes = clip.size.bytes;
        assert_eq!(whole.len(), bytes * clip.starts.len());
        let mut out = vec![0; bytes];
        for index in (0..clip.starts.len()).chain(order.iter().copied()) {
            clip.render(clip.starts[index] as f64 / SECOND as f64, &mut out)
                .unwrap_or_else(|| panic!("{name} {index}"));
            assert!(
                out == whole[index * bytes..(index + 1) * bytes],
                "{name} {index}"
            );
        }
    }

    #[test]
    fn opening_keeps_the_pictures_and_times_of_a_single_output() {
        for (name, demuxer, decoder) in [
            ("sample.mp4", "mov", "h264"),
            ("sample.webm", "matroska", "libvpx-vp9"),
            ("resized.webm", "matroska", "libvpx-vp9"),
        ] {
            let data = std::fs::read(format!("fixtures/{name}")).unwrap();
            let input = Input::new(&data, demuxer, decoder).unwrap();
            let mut command = input.command(None, MAX_FRAMES);
            command.args(["-f", "tee", "[f=framecrc]pipe:2|[f=rawvideo]pipe:1"]);
            let (pixels, info) = process::run(
                command,
                |output| read_bounded(output, MAX_OUTPUT),
                |info| read_bounded(info, MAX_INFO),
            )
            .unwrap();
            let mut pixels = pixels.unwrap();
            premultiply(&mut pixels);
            let info = String::from_utf8(info).unwrap();
            let times: Vec<u64> = info
                .lines()
                .filter(|line| !line.starts_with('#'))
                .map(|line| line.split(',').nth(2).unwrap().trim().parse().unwrap())
                .collect();
            let media = input.open().unwrap();
            let size = format!("#dimensions 0: {}x{}", media.size.width, media.size.height);
            assert!(info.lines().any(|line| line == size), "{name}");
            assert_eq!(media.starts, times, "{name}");
            assert_eq!(pixels.len(), times.len() * media.size.bytes, "{name}");
            let mut out = vec![0; media.size.bytes];
            for (&start, expected) in times.iter().zip(pixels.chunks(media.size.bytes)) {
                media
                    .render(start as f64 / SECOND as f64, &mut out)
                    .unwrap();
                assert!(out == expected, "{name} {start}");
            }
        }
    }

    #[test]
    fn a_clip_plays_the_same_frames_in_any_order() {
        assert_streams_like_whole(
            "long.mp4",
            "mov",
            "h264",
            &[0, 0, 1, 59, 400, 399, 120, 119, 658, 659, 2],
        );
        assert_streams_like_whole("sample.mp4", "mov", "h264", &[3, 1, 4, 0]);
        assert_streams_like_whole("sample.webm", "matroska", "libvpx-vp9", &[3, 1, 4, 0]);
    }

    #[test]
    fn a_taken_frame_is_the_rendered_one_and_can_be_shown_again() {
        let open = || Media::open(include_bytes!("../fixtures/long.mp4")).unwrap();
        let (taken, rendered) = (open(), open());
        let mut out = vec![0; rendered.size.bytes];
        for index in [0, 1, 2, 2, 40, 41, 300, 299, 659, 659, 0] {
            let seconds = rendered.starts[index] as f64 / SECOND as f64;
            rendered.render(seconds, &mut out).unwrap();
            let (_, _, pixels) = taken.take(seconds, 8).unwrap();
            assert!(pixels == out, "{index}");
            assert_eq!(pixels.capacity(), out.len());
            let Source::Clip(clip) = &taken.source else {
                unreachable!()
            };
            assert!(
                clip.player
                    .lock()
                    .unwrap()
                    .as_ref()
                    .unwrap()
                    .pixels
                    .is_empty()
            );
            if index % 2 == 0 {
                taken.render(seconds, &mut out).unwrap();
                assert!(pixels == out, "{index}");
            }
        }
        assert!(taken.take(f64::NAN, u32::MAX).is_none());
    }

    #[test]
    fn a_fragmented_clip_starts_before_a_key_frame_at_the_asked_frame() {
        let mut command = process::command();
        command
            .args(["-i", "fixtures/long.mp4", "-c", "copy"])
            .args(["-movflags", "frag_keyframe+empty_moov", "-f", "mp4", "pipe:1"]);
        let (data, _) = process::run(
            command,
            |output| read_bounded(output, MAX_OUTPUT),
            |info| read_bounded(info, MAX_INFO),
        )
        .unwrap();
        let whole = Media::open(include_bytes!("../fixtures/long.mp4")).unwrap();
        let fragmented = Media::open(&data.unwrap()).unwrap();
        assert_eq!(fragmented.starts, whole.starts);
        assert_eq!(
            [&whole, &fragmented].map(|media| matches!(&media.source, Source::Clip(clip) if clip.input.is_fragmented)),
            [false, true]
        );
        let (mut expected, mut out) = (vec![0; whole.size.bytes], vec![0; whole.size.bytes]);
        for index in [359, 119, 239, 118, 480, 121, 658] {
            let seconds = whole.starts[index] as f64 / SECOND as f64;
            whole.render(seconds, &mut expected).unwrap();
            fragmented.render(seconds, &mut out).unwrap();
            assert!(out == expected, "{index}");
        }
    }

    #[test]
    fn frames_and_sizes_are_read_without_decoding() {
        for (name, demuxer, expected) in [
            ("sample.mp4", "mov", (5, 64, 48)),
            ("long.mp4", "mov", (660, 64, 48)),
            ("sample.webm", "matroska", (5, 64, 48)),
            ("resized.webm", "matroska", (10, 64, 48)),
        ] {
            let data = std::fs::read(format!("fixtures/{name}")).unwrap();
            let read = |data| match demuxer {
                "mov" => mov_contents(data),
                _ => matroska_contents(data),
            };
            let found = read(&data).unwrap();
            assert_eq!((found.frames, found.width, found.height), expected);
            assert_eq!(seems_short(&data, demuxer), found.frames <= MAX_FRAMES);
            for length in 0..data.len().min(4096) {
                read(&data[..length]);
            }
        }
        assert!(!seems_short(b"\0\0\0\x08moov", "mov"));
        assert!(!seems_short(b"\x1f\x43", "matroska"));
    }

    #[test]
    fn a_wrong_guess_of_the_length_changes_nothing() {
        for (name, demuxer, decoder) in [
            ("long.mp4", "mov", "h264"),
            ("sample.mp4", "mov", "h264"),
            ("sample.webm", "matroska", "libvpx-vp9"),
        ] {
            let data = std::fs::read(format!("fixtures/{name}")).unwrap();
            let open = |seems_short| {
                let input = Input::new(&data, demuxer, decoder).unwrap();
                Input {
                    seems_short,
                    ..input
                }.open().unwrap()
            };
            let expected = open(false);
            let is_clip = |media: &Media| matches!(media.source, Source::Clip(_));
            let mut frame = vec![0; expected.size.bytes];
            let mut other = frame.clone();
            let media = open(true);
            assert_eq!(media.starts, expected.starts);
            assert_eq!(media.duration, expected.duration);
            assert_eq!(is_clip(&media), is_clip(&expected));
            for index in [0, expected.starts.len() - 1] {
                let at = expected.starts[index] as f64 / SECOND as f64;
                expected.render(at, &mut frame).unwrap();
                media.render(at, &mut other).unwrap();
                assert!(frame == other, "{name} {index}");
            }
        }
    }

    #[test]
    fn fragments_are_found_only_as_whole_boxes() {
        let sized = |size: u32, kind: &[u8], body: &[u8]| [&size.to_be_bytes()[..], kind, body].concat();
        let moof = sized(8, b"moof", b"");
        let long = sized(1, b"free", &[&20u64.to_be_bytes()[..], b"moof"].concat());
        assert!(has_fragments(&[sized(12, b"ftyp", b"isom"), moof.clone()].concat()));
        assert!(has_fragments(&[long.clone(), moof.clone()].concat()));
        assert!(!has_fragments(&long));
        assert!(!has_fragments(&sized(16, b"mdat", &moof)));
        for size in [0, 7, u32::MAX] {
            assert!(!has_fragments(&[sized(size, b"free", b""), moof.clone()].concat()));
        }
        assert!(!has_fragments(b""));
    }

    #[test]
    fn a_clip_over_the_frame_limit_opens_with_its_whole_timeline() {
        let media = Media::open(include_bytes!("../fixtures/long.mp4")).unwrap();
        assert!(matches!(media.source, Source::Clip(_)));
        assert_eq!((media.starts.len(), media.duration), (660, 22 * SECOND));
    }

    #[test]
    fn an_idle_clip_gives_up_its_decoder_and_plays_on() {
        let data = include_bytes!("../fixtures/long.mp4");
        let open = || streamed(Input::new(data, "mov", "h264").unwrap()).unwrap();
        let playing = |media: &Media| matches!(&media.source, Source::Clip(clip) if clip.player.lock().unwrap().is_some());
        let (first, second, third) = (open(), open(), open());
        let (mut before, mut after) = (vec![0; first.size.bytes], vec![0; first.size.bytes]);
        first.render(9., &mut before).unwrap();
        second.render(0., &mut after).unwrap();
        assert!(playing(&first) && playing(&second));
        if let Source::Clip(clip) = &first.source {
            clip.player.lock().unwrap().as_mut().unwrap().used -= IDLE * 2;
        }
        third.render(0., &mut after).unwrap();
        assert!(!playing(&first) && playing(&second) && playing(&third));
        first.render(9., &mut after).unwrap();
        assert!(before == after);
    }
}
