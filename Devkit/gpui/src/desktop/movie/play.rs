use loom_win32_shell::hello::ensure_apartment;
use safer_ffi::prelude::*;
use std::{
    collections::HashMap,
    sync::{
        Arc, LazyLock, Mutex, MutexGuard, PoisonError,
        atomic::{AtomicBool, Ordering},
        mpsc::{Receiver, RecvTimeoutError, Sender, channel},
    },
    thread,
    time::Duration,
};
use windows::{
    Foundation::{TimeSpan, TypedEventHandler},
    Graphics::{DirectX::DirectXPixelFormat, Imaging::SoftwareBitmap},
    Media::{
        Core::MediaSource,
        Playback::{MediaPlaybackSession, MediaPlaybackState, MediaPlayer},
        VideoFrame,
    },
    Storage::{StorageFile, Streams::{Buffer, DataReader}},
    core::{HSTRING, Result},
};

const READY: u32 = 0;
const ENDED: u32 = 1;
const FAILED: u32 = 2;
const SOUGHT: u32 = 3;
const LARGEST_SIDE: f64 = 1280.;
const FRAME_AFTER_SEEK: Duration = Duration::from_millis(100);
const STEPS: u32 = 3;

enum Step {
    Opened,
    Frame,
    Sought,
    Play,
    Pause,
    Seek(i64),
    Volume(f32),
    Event(u32),
    Close,
}

struct Film {
    steps: Sender<Step>,
    session: Option<MediaPlaybackSession>,
    planes: Vec<u8>,
}

type Picture = extern "C" fn(u32, u32, u32);
type Event = extern "C" fn(u32, u32, i64);

static FILMS: LazyLock<Mutex<HashMap<u32, Film>>> = LazyLock::new(Mutex::default);

fn films() -> MutexGuard<'static, HashMap<u32, Film>> {
    FILMS.lock().unwrap_or_else(PoisonError::into_inner)
}

struct Screen {
    frame: VideoFrame,
    size: [usize; 2],
    bytes: Vec<u8>,
    planes: Vec<u8>,
}

fn fitting(width: u32, height: u32) -> [usize; 2] {
    let scale = (LARGEST_SIDE / f64::from(width.max(height)).max(1.)).min(1.);
    [width, height].map(|side| ((f64::from(side) * scale / 2.).round() as usize * 2).max(2))
}

impl Screen {
    fn new(session: &MediaPlaybackSession) -> Result<Option<Self>> {
        let (width, height) = (session.NaturalVideoWidth()?, session.NaturalVideoHeight()?);
        if width == 0 || height == 0 {
            return Ok(None);
        }
        let size = fitting(width, height);
        let frame = VideoFrame::CreateAsDirect3D11SurfaceBacked(DirectXPixelFormat::B8G8R8A8UIntNormalized, size[0] as i32, size[1] as i32)?;
        Ok(Some(Self { frame, size, bytes: vec![0; size[0] * size[1] * 4], planes: vec![0; size[0] * size[1] * 3 / 2] }))
    }

    fn read(&mut self, player: &MediaPlayer) -> Result<()> {
        let surface = self.frame.Direct3DSurface()?;
        player.CopyFrameToVideoSurface(&surface)?;
        let bitmap = SoftwareBitmap::CreateCopyFromSurfaceAsync(&surface)?.join()?;
        let buffer = Buffer::Create(self.bytes.len() as u32)?;
        bitmap.CopyToBuffer(&buffer)?;
        DataReader::FromBuffer(&buffer)?.ReadBytes(&mut self.bytes)?;
        bitmap.Close()?;
        to_planes(&self.bytes, self.size, &mut self.planes);
        Ok(())
    }
}

fn to_planes(bgra: &[u8], [width, height]: [usize; 2], planes: &mut [u8]) {
    let (luma, chroma) = planes.split_at_mut(width * height);
    let (blue, red) = chroma.split_at_mut(width * height / 4);
    let pixels = bgra.as_chunks::<4>().0;
    for (y, &[b, g, r, _]) in luma.iter_mut().zip(pixels) {
        *y = ((11_966 * i32::from(r) + 40_254 * i32::from(g) + 4_064 * i32::from(b) + (16 << 16) + 32_768) >> 16) as u8;
    }
    for row in 0..height / 2 {
        let (above, below) = pixels[2 * row * width..][..2 * width].split_at(width);
        for column in 0..width / 2 {
            let sum = |channel: usize| [above, below].iter().flat_map(|line| &line[2 * column..][..2]).map(|pixel| i32::from(pixel[channel])).sum::<i32>();
            let [b, g, r] = [0, 1, 2].map(sum);
            let at = row * (width / 2) + column;
            blue[at] = ((-6_596 * r - 22_189 * g + 28_784 * b + (128 << 18) + 131_072) >> 18).clamp(0, 255) as u8;
            red[at] = ((28_784 * r - 26_145 * g - 2_639 * b + (128 << 18) + 131_072) >> 18).clamp(0, 255) as u8;
        }
    }
}

fn open(path: &str, steps: &Sender<Step>, waits: &Arc<AtomicBool>) -> Result<MediaPlayer> {
    let file = StorageFile::GetFileFromPathAsync(&HSTRING::from(path))?.join()?;
    let player = MediaPlayer::new()?;
    player.CommandManager()?.SetIsEnabled(false)?;
    player.SetAutoPlay(false)?;
    player.SetIsVideoFrameServerEnabled(true)?;
    let tell = |step: fn() -> Step| {
        let steps = steps.clone();
        TypedEventHandler::new(move |_, _| {
            let _ = steps.send(step());
            Ok(())
        })
    };
    player.MediaOpened(&tell(|| Step::Opened))?;
    player.MediaEnded(&tell(|| Step::Event(ENDED)))?;
    player.VideoFrameAvailable(&TypedEventHandler::new({
        let (steps, waits) = (steps.clone(), Arc::clone(waits));
        move |_, _| {
            if !waits.swap(true, Ordering::AcqRel) {
                let _ = steps.send(Step::Frame);
            }
            Ok(())
        }
    }))?;
    let failed = steps.clone();
    player.MediaFailed(&TypedEventHandler::new(move |_, _| {
        let _ = failed.send(Step::Event(FAILED));
        Ok(())
    }))?;
    player.PlaybackSession()?.SeekCompleted(&TypedEventHandler::new({
        let steps = steps.clone();
        move |_, _| {
            let _ = steps.send(Step::Sought);
            Ok(())
        }
    }))?;
    player.SetSource(&MediaSource::CreateFromStorageFile(&file)?)?;
    Ok(player)
}

fn follow(id: u32, player: &MediaPlayer, steps: &Receiver<Step>, waits: &AtomicBool, picture: Picture, event: Event) -> Result<()> {
    let session = player.PlaybackSession()?;
    let mut screen = None;
    let mut frameless = false;
    let mut steps_left: Option<u32> = None;
    let sought = || -> Result<()> {
        event(id, SOUGHT, session.Position()?.Duration);
        Ok(())
    };
    loop {
        let step = match if steps_left.is_some() { steps.recv_timeout(FRAME_AFTER_SEEK) } else { steps.recv().map_err(RecvTimeoutError::from) } {
            Ok(step) => step,
            Err(RecvTimeoutError::Timeout) => {
                steps_left = steps_left.and_then(|left| left.checked_sub(1));
                if steps_left.is_none() || session.PlaybackState()? != MediaPlaybackState::Paused {
                    steps_left = None;
                    sought()?;
                } else {
                    player.StepForwardOneFrame()?;
                }
                continue;
            }
            Err(RecvTimeoutError::Disconnected) => break,
        };
        match step {
            Step::Opened => {
                screen = Screen::new(&session)?;
                if let Some(film) = films().get_mut(&id) {
                    film.session = Some(session.clone());
                }
                event(id, READY, session.NaturalDuration()?.Duration);
            }
            Step::Frame => {
                waits.store(false, Ordering::Release);
                frameless = false;
                if let Some(screen) = &mut screen && screen.read(player).is_ok() && films().get_mut(&id).map(|film| film.planes.clone_from(&screen.planes)).is_some() {
                    picture(id, screen.size[0] as u32, screen.size[1] as u32);
                }
                if steps_left.take().is_some() {
                    sought()?;
                }
            }
            Step::Sought if frameless && screen.is_some() && session.PlaybackState()? == MediaPlaybackState::Paused => steps_left = Some(STEPS),
            Step::Sought => sought()?,
            Step::Play => player.Play()?,
            Step::Pause => player.Pause()?,
            Step::Seek(time) => {
                (frameless, steps_left) = (true, None);
                session.SetPosition(TimeSpan { Duration: time })?;
            }
            Step::Volume(volume) => {
                player.SetIsMuted(volume <= 0.)?;
                player.SetVolume(f64::from(volume))?;
            }
            Step::Event(kind) => event(id, kind, 0),
            Step::Close => break,
        }
    }
    Ok(())
}

#[ffi_export]
pub fn loom_film_open(id: u32, path: char_p::Ref<'_>, picture: Picture, event: Event) -> bool {
    let path = path.to_string();
    let (steps, received) = channel();
    films().insert(id, Film { steps: steps.clone(), session: None, planes: Vec::new() });
    let started = thread::Builder::new()
        .name("loom-film".into())
        .spawn(move || {
            ensure_apartment();
            let waits = Arc::default();
            let result = open(&path, &steps, &waits).and_then(|player| {
                let result = follow(id, &player, &received, &waits, picture, event);
                player.Close().and(result)
            });
            if result.is_err() && films().contains_key(&id) {
                event(id, FAILED, 0);
            }
        })
        .is_ok();
    if !started {
        films().remove(&id);
    }
    started
}

fn send(id: u32, step: Step) {
    if let Some(film) = films().get(&id) {
        let _ = film.steps.send(step);
    }
}

#[ffi_export]
pub fn loom_film_play(id: u32) {
    send(id, Step::Play);
}

#[ffi_export]
pub fn loom_film_pause(id: u32) {
    send(id, Step::Pause);
}

#[ffi_export]
pub fn loom_film_seek(id: u32, time: i64) {
    send(id, Step::Seek(time));
}

#[ffi_export]
pub fn loom_film_volume(id: u32, volume: f32) {
    send(id, Step::Volume(volume));
}

#[ffi_export]
pub fn loom_film_time(id: u32) -> i64 {
    let session = films().get(&id).and_then(|film| film.session.clone());
    session.and_then(|session| session.Position().ok()).map_or(0, |time| time.Duration)
}

#[ffi_export]
pub fn loom_film_read(id: u32, mut planes: c_slice::Mut<'_, u8>) -> bool {
    let films = films();
    let Some(film) = films.get(&id).filter(|film| film.planes.len() == planes.len()) else { return false };
    planes.copy_from_slice(&film.planes);
    true
}

#[ffi_export]
pub fn loom_film_close(id: u32) {
    if let Some(film) = films().remove(&id) {
        let _ = film.steps.send(Step::Close);
    }
}
