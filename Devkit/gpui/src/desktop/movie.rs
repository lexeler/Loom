use super::video::to_new_file;
use safer_ffi::prelude::*;
use std::{
    collections::{HashMap, VecDeque},
    sync::{LazyLock, Mutex, MutexGuard, PoisonError},
    thread,
};
use windows::{
    Foundation::{PropertyValue, TimeSpan, TypedEventHandler},
    Media::{
        Core::{
            AudioStreamDescriptor, MediaStreamSample, MediaStreamSource, MediaStreamSourceErrorStatus,
            MediaStreamSourceSampleRequest, MediaStreamSourceSampleRequestDeferral,
            MediaStreamSourceSampleRequestedEventArgs, MediaStreamSourceStartingEventArgs, VideoStreamDescriptor,
        },
        MediaProperties::{
            AudioEncodingProperties, MediaEncodingProfile, MediaEncodingSubtypes, MediaPropertySet,
            VideoEncodingProperties, VideoEncodingQuality,
        },
        Transcoding::{MediaTranscoder, PrepareTranscodeResult},
    },
    Storage::Streams::{DataWriter, IRandomAccessStream},
    Win32::{
        Foundation::{E_ABORT, E_FAIL},
        Media::MediaFoundation::{
            CODECAPI_AVEncMPVDefaultBPictureCount, CODECAPI_AVEncMPVGOPSize, MF_MT_TRANSFER_FUNCTION,
            MF_MT_VIDEO_NOMINAL_RANGE, MF_MT_VIDEO_PRIMARIES, MF_MT_YUV_MATRIX, MFNominalRange_0_255,
            MFNominalRange_16_235, MFVideoPrimaries_BT709, MFVideoPrimaries_SMPTE170M, MFVideoTransFunc_709, MFVideoTransferMatrix_BT601,
            MFVideoTransferMatrix_BT709,
        },
    },
    core::{Interface, Ref, Result},
};

const WRITTEN: u32 = 0;
const SKIPPED: u32 = 1;
const FAILED: u32 = 2;
const SECOND: i64 = 10_000_000;
const RATE: u32 = 30;
const LARGEST_QUEUE: usize = 128 << 20;
const SOUND_RATE: u32 = 48_000;
const SOUND_BITS: u32 = 96_000;

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct LoomMovieFormat {
    width: u32,
    height: u32,
    turn: u32,
    sound_rate: u32,
    bit_rate: u32,
    bt601: bool,
    full_range: bool,
}

struct Waiting {
    request: MediaStreamSourceSampleRequest,
    deferral: MediaStreamSourceSampleRequestDeferral,
}

struct Answer(Waiting, Option<MediaStreamSample>);

#[derive(Default)]
struct Track {
    samples: VecDeque<MediaStreamSample>,
    waiting: Option<Waiting>,
}

struct Movie {
    format: LoomMovieFormat,
    source: Option<MediaStreamSource>,
    newest: Option<(Vec<u8>, i64)>,
    heard: i64,
    pictures: Track,
    sounds: Track,
    is_over: bool,
    is_cancelled: bool,
}

static MOVIES: LazyLock<Mutex<HashMap<u32, Movie>>> = LazyLock::new(Mutex::default);

fn movies() -> MutexGuard<'static, HashMap<u32, Movie>> {
    MOVIES.lock().unwrap_or_else(PoisonError::into_inner)
}

fn with_open<T>(id: u32, work: impl FnOnce(&mut Movie) -> T) -> Option<T> {
    movies()
        .get_mut(&id)
        .filter(|movie| !movie.is_over && !movie.is_cancelled)
        .map(work)
}

impl LoomMovieFormat {
    fn is_valid(self) -> bool {
        let edge = |side: u32| (2..=4096).contains(&side) && side.is_multiple_of(2);
        edge(self.width) && edge(self.height) && self.turn < 4 && self.sound_rate <= 192_000
    }

    fn shown(self) -> (u32, u32) {
        if self.turn.is_multiple_of(2) { (self.width, self.height) } else { (self.height, self.width) }
    }

    fn byte_count(self) -> usize {
        self.width as usize * self.height as usize / 2 * 3
    }

    fn bit_rate(self) -> u32 {
        if self.bit_rate > 0 {
            return self.bit_rate.clamp(100_000, 50_000_000);
        }
        (self.width * self.height / 20 * 3).saturating_mul(RATE).clamp(500_000, 12_000_000)
    }

    fn color(self, properties: &MediaPropertySet) -> Result<()> {
        let (primaries, matrix) = if self.bt601 {
            (MFVideoPrimaries_SMPTE170M, MFVideoTransferMatrix_BT601)
        } else {
            (MFVideoPrimaries_BT709, MFVideoTransferMatrix_BT709)
        };
        let range = if self.full_range { MFNominalRange_0_255 } else { MFNominalRange_16_235 };
        for (key, value) in [
            (MF_MT_VIDEO_PRIMARIES, primaries.0),
            (MF_MT_TRANSFER_FUNCTION, MFVideoTransFunc_709.0),
            (MF_MT_YUV_MATRIX, matrix.0),
            (MF_MT_VIDEO_NOMINAL_RANGE, range.0),
        ] {
            properties.Insert(key, &PropertyValue::CreateUInt32(value.cast_unsigned())?)?;
        }
        Ok(())
    }

    fn video(self) -> Result<VideoEncodingProperties> {
        let (width, height) = self.shown();
        let video = VideoEncodingProperties::CreateUncompressed(&MediaEncodingSubtypes::Nv12()?, width, height)?;
        video.FrameRate()?.SetNumerator(RATE)?;
        video.FrameRate()?.SetDenominator(1)?;
        self.color(&video.Properties()?)?;
        Ok(video)
    }

    fn profile(self) -> Result<MediaEncodingProfile> {
        let profile = MediaEncodingProfile::CreateMp4(VideoEncodingQuality::HD720p)?;
        let sound = (self.sound_rate > 0).then(|| AudioEncodingProperties::CreateAac(SOUND_RATE, 1, SOUND_BITS));
        profile.SetAudio(sound.transpose()?.as_ref())?;
        let video = profile.Video()?;
        let (width, height) = self.shown();
        video.SetWidth(width)?;
        video.SetHeight(height)?;
        video.SetBitrate(self.bit_rate())?;
        video.FrameRate()?.SetNumerator(RATE)?;
        video.FrameRate()?.SetDenominator(1)?;
        let properties = video.Properties()?;
        self.color(&properties)?;
        for (key, value) in [(CODECAPI_AVEncMPVGOPSize, 2 * RATE), (CODECAPI_AVEncMPVDefaultBPictureCount, 0)] {
            properties.Insert(key, &PropertyValue::CreateUInt32(value)?)?;
        }
        Ok(profile)
    }
}

impl Answer {
    fn send(self) -> Result<()> {
        let Self(waiting, sample) = self;
        let sent = sample.map_or(Ok(()), |sample| waiting.request.SetSample(&sample));
        sent.and(waiting.deferral.Complete())
    }
}

impl Track {
    fn answer(&mut self, is_over: bool) -> Option<Answer> {
        if self.samples.is_empty() && !is_over {
            return None;
        }
        self.waiting.take().map(|waiting| Answer(waiting, self.samples.pop_front()))
    }
}

fn stream_source(id: u32, format: LoomMovieFormat) -> Result<MediaStreamSource> {
    let pictures = VideoStreamDescriptor::Create(&format.video()?)?;
    let source = if format.sound_rate > 0 {
        let sound = AudioStreamDescriptor::Create(&AudioEncodingProperties::CreatePcm(format.sound_rate, 1, 16)?)?;
        MediaStreamSource::CreateFromDescriptors(&pictures, &sound)?
    } else {
        MediaStreamSource::CreateFromDescriptor(&pictures)?
    };
    source.SetBufferTime(TimeSpan::default())?;
    source.Starting(&TypedEventHandler::new(|_, event: Ref<MediaStreamSourceStartingEventArgs>| {
        event.ok()?.Request()?.SetActualStartPosition(TimeSpan::default())
    }))?;
    source.SampleRequested(&TypedEventHandler::new(move |_, event: Ref<MediaStreamSourceSampleRequestedEventArgs>| {
        let request = event.ok()?.Request()?;
        let is_sound = request.StreamDescriptor()?.cast::<AudioStreamDescriptor>().is_ok();
        let waiting = Waiting { deferral: request.GetDeferral()?, request };
        let answer = match movies().get_mut(&id) {
            Some(movie) if !movie.is_cancelled => {
                let track = if is_sound { &mut movie.sounds } else { &mut movie.pictures };
                track.waiting = Some(waiting);
                track.answer(movie.is_over)
            }
            _ => Some(Answer(waiting, None)),
        };
        answer.map_or(Ok(()), Answer::send)
    }))?;
    Ok(source)
}

fn prepare(id: u32, stream: &IRandomAccessStream, format: LoomMovieFormat, hardware: bool) -> Result<PrepareTranscodeResult> {
    let source = stream_source(id, format)?;
    match movies().get_mut(&id) {
        Some(movie) if !movie.is_cancelled => movie.source = Some(source.clone()),
        _ => return Err(E_ABORT.into()),
    }
    let transcoder = MediaTranscoder::new()?;
    transcoder.SetHardwareAccelerationEnabled(hardware)?;
    let prepared = transcoder.PrepareMediaStreamSourceTranscodeAsync(&source, stream, &format.profile()?)?.join()?;
    if prepared.CanTranscode()? { Ok(prepared) } else { Err(E_FAIL.into()) }
}

fn record(id: u32, stream: &IRandomAccessStream, format: LoomMovieFormat) -> Result<()> {
    prepare(id, stream, format, true).or_else(|_| prepare(id, stream, format, false))?.TranscodeAsync()?.join()?;
    if movies().get(&id).is_none_or(|movie| movie.is_cancelled) { Err(E_ABORT.into()) } else { Ok(()) }
}

fn sample(bytes: &[u8], time: i64, duration: i64) -> Result<MediaStreamSample> {
    let writer = DataWriter::new()?;
    writer.WriteBytes(bytes)?;
    let sample = MediaStreamSample::CreateFromBuffer(&writer.DetachBuffer()?, TimeSpan { Duration: time })?;
    sample.SetDuration(TimeSpan { Duration: duration })?;
    Ok(sample)
}

fn upright<const N: usize>(pixels: &[[u8; N]], width: usize, turn: u32) -> Vec<u8> {
    let height = pixels.len() / width;
    let column = |x: usize| (0..height).map(move |y| pixels[y * width + x]);
    match turn {
        1 => (0..width).flat_map(|x| column(x).rev()).flatten().collect(),
        2 => pixels.iter().rev().flatten().copied().collect(),
        3 => (0..width).rev().flat_map(column).flatten().collect(),
        _ => pixels.as_flattened().to_vec(),
    }
}

fn nv12(planes: &[u8], format: LoomMovieFormat) -> Vec<u8> {
    let (width, height) = (format.width as usize, format.height as usize);
    let (luma, chroma) = planes.split_at(width * height);
    let (blue, red) = chroma.split_at(chroma.len() / 2);
    let pairs: Vec<[u8; 2]> = blue.iter().zip(red).map(|(blue, red)| [*blue, *red]).collect();
    let mut picture = upright(luma.as_chunks::<1>().0, width, format.turn);
    picture.extend(upright(&pairs, width / 2, format.turn));
    picture
}

fn rgba(planes: &[u8], format: LoomMovieFormat) -> Vec<u8> {
    let (width, height) = (format.width as usize, format.height as usize);
    let (luma, chroma) = planes.split_at(width * height);
    let (blue, red) = chroma.split_at(chroma.len() / 2);
    let (base, luma_scale, chroma_scale) = if format.full_range { (0., 1., 1.) } else { (16., 255. / 219., 255. / 224.) };
    let (red_part, blue_part) = if format.bt601 { (0.299, 0.114) } else { (0.2126, 0.0722) };
    let green_part = 1. - red_part - blue_part;
    let (from_red, from_blue) = ((2. - 2. * red_part) * chroma_scale, (2. - 2. * blue_part) * chroma_scale);
    let fixed = |value: f32| (value * 65_536.) as i32;
    let (scale, r_v, b_u) = (fixed(luma_scale), fixed(from_red), fixed(from_blue));
    let (g_v, g_u) = (fixed(from_red * red_part / green_part), fixed(from_blue * blue_part / green_part));
    let base = fixed(base * luma_scale) - 32_768;
    let whole = |value: i32| (value >> 16).clamp(0, 255) as u8;
    let mut pixels = Vec::with_capacity(width * height);
    for (y, row) in luma.chunks_exact(width).enumerate() {
        let start = y / 2 * (width / 2);
        let chroma = blue[start..start + width / 2].iter().zip(&red[start..start + width / 2]);
        for (pair, (u, v)) in row.as_chunks::<2>().0.iter().zip(chroma) {
            let (u, v) = (i32::from(*u) - 128, i32::from(*v) - 128);
            pixels.extend(pair.map(|luma| {
                let light = i32::from(luma) * scale - base;
                [whole(light + r_v * v), whole(light - g_u * u - g_v * v), whole(light + b_u * u), 255]
            }));
        }
    }
    upright(&pixels, width, format.turn)
}

fn add_picture(id: u32, (picture, start): (Vec<u8>, i64), end: i64) -> bool {
    let Ok(sample) = sample(&picture, start, end - start) else { return false };
    let answer = with_open(id, |movie| {
        movie.pictures.samples.push_back(sample);
        movie.pictures.answer(false)
    });
    answer.is_some_and(|answer| answer.is_none_or(|answer| answer.send().is_ok()))
}

fn result(done: bool) -> u32 {
    if done { WRITTEN } else { FAILED }
}

#[ffi_export]
pub fn loom_movie_pixels(planes: c_slice::Ref<'_, u8>, format: LoomMovieFormat, mut output: c_slice::Mut<'_, u8>) -> bool {
    let is_whole = format.is_valid() && planes.len() == format.byte_count() && output.len() == planes.len() / 3 * 8;
    if is_whole {
        output.copy_from_slice(&rgba(&planes, format));
    }
    is_whole
}

#[ffi_export]
pub fn loom_movie_start(id: u32, path: char_p::Ref<'_>, format: LoomMovieFormat, finished: extern "C" fn(u32, bool)) -> bool {
    if !format.is_valid() {
        return false;
    }
    let movie = Movie {
        format,
        source: None,
        newest: None,
        heard: 0,
        pictures: Track::default(),
        sounds: Track::default(),
        is_over: false,
        is_cancelled: false,
    };
    movies().insert(id, movie);
    let path = path.to_string();
    let started = thread::Builder::new()
        .name("loom-movie".into())
        .spawn(move || {
            let result = to_new_file(&path, |stream| record(id, stream, format));
            movies().remove(&id);
            finished(id, result.is_ok());
        })
        .is_ok();
    if !started {
        movies().remove(&id);
    }
    started
}

#[ffi_export]
pub fn loom_movie_frame(id: u32, planes: c_slice::Ref<'_, u8>, time: i64) -> u32 {
    let Some((format, last, queue)) = with_open(id, |movie| {
        (movie.format, movie.newest.as_ref().map_or(-1, |(_, time)| *time), movie.pictures.samples.len())
    }) else {
        return FAILED;
    };
    if planes.len() != format.byte_count() || time <= last {
        return FAILED;
    }
    if (queue + 2) * planes.len() > LARGEST_QUEUE {
        return SKIPPED;
    }
    let picture = nv12(&planes, format);
    match with_open(id, |movie| movie.newest.replace((picture, time))) {
        Some(Some(previous)) => result(add_picture(id, previous, time)),
        Some(None) => WRITTEN,
        None => FAILED,
    }
}

#[ffi_export]
pub fn loom_movie_sound(id: u32, bytes: c_slice::Ref<'_, u8>) -> u32 {
    let count = bytes.len() as i64 / 2;
    let Some(Some((start, end))) = with_open(id, |movie| {
        let rate = i64::from(movie.format.sound_rate);
        (rate > 0 && count > 0).then(|| {
            let start = movie.heard;
            movie.heard += count;
            (start * SECOND / rate, movie.heard * SECOND / rate)
        })
    }) else {
        return FAILED;
    };
    let Ok(sample) = sample(&bytes[..count as usize * 2], start, end - start) else { return FAILED };
    let answer = with_open(id, |movie| {
        movie.sounds.samples.push_back(sample);
        movie.sounds.answer(false)
    });
    result(answer.is_some_and(|answer| answer.is_none_or(|answer| answer.send().is_ok())))
}

#[ffi_export]
pub fn loom_movie_finish(id: u32, end: i64) {
    let newest = with_open(id, |movie| movie.newest.take()).flatten();
    if let Some(newest) = newest {
        let end = end.max(newest.1 + 1);
        add_picture(id, newest, end);
    }
    let answers = with_open(id, |movie| {
        movie.is_over = true;
        [movie.pictures.answer(true), movie.sounds.answer(true)]
    });
    for answer in answers.into_iter().flatten().flatten() {
        let _ = answer.send();
    }
}

#[ffi_export]
pub fn loom_movie_cancel(id: u32) {
    let Some((source, waiting)) = movies().get_mut(&id).map(|movie| {
        movie.is_cancelled = true;
        (movie.source.take(), [movie.pictures.waiting.take(), movie.sounds.waiting.take()])
    }) else {
        return;
    };
    if let Some(source) = source {
        let _ = source.NotifyError(MediaStreamSourceErrorStatus::Other);
    }
    for waiting in waiting.into_iter().flatten() {
        let _ = waiting.deferral.Complete();
    }
}

mod join;
mod play;

#[cfg(test)]
mod tests;
