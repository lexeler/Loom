use super::APARTMENT;
use std::{
    ffi::c_void,
    mem::{ManuallyDrop, transmute},
    ptr::{copy_nonoverlapping, null_mut},
    slice::from_raw_parts,
    sync::LazyLock,
};
use windows::{
    Win32::{
        Foundation::{E_FAIL, E_INVALIDARG, E_NOTIMPL},
        Media::MediaFoundation::{
            AACMFTEncoder, CMSH264EncoderMFT, CODECAPI_AVEncCommonMeanBitRate, CODECAPI_AVEncCommonRateControlMode, CODECAPI_AVEncMPVDefaultBPictureCount,
            CODECAPI_AVEncMPVGOPSize, CResamplerMediaObject, ICodecAPI, IMFMediaBuffer, IMFMediaType, IMFSample, IMFTransform, IWMResamplerProps, MF_E_TRANSFORM_NEED_MORE_INPUT,
            MF_MT_AAC_AUDIO_PROFILE_LEVEL_INDICATION, MF_MT_ALL_SAMPLES_INDEPENDENT, MF_MT_AUDIO_AVG_BYTES_PER_SECOND, MF_MT_AUDIO_BITS_PER_SAMPLE,
            MF_MT_AUDIO_BLOCK_ALIGNMENT, MF_MT_AUDIO_NUM_CHANNELS, MF_MT_AUDIO_SAMPLES_PER_SECOND, MF_MT_AVG_BITRATE, MF_MT_FRAME_RATE, MF_MT_FRAME_SIZE,
            MF_MT_INTERLACE_MODE, MF_MT_MAJOR_TYPE, MF_MT_MPEG_SEQUENCE_HEADER, MF_MT_MPEG2_PROFILE, MF_MT_PIXEL_ASPECT_RATIO, MF_MT_SUBTYPE, MF_VERSION,
            MFAudioFormat_AAC, MFAudioFormat_Float, MFAudioFormat_PCM, MFMediaType_Audio, MFMediaType_Video, MFSTARTUP_LITE, MFSampleExtension_CleanPoint,
            MFT_MESSAGE_COMMAND_DRAIN, MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, MFT_MESSAGE_NOTIFY_END_OF_STREAM, MFT_MESSAGE_NOTIFY_START_OF_STREAM,
            MFT_OUTPUT_DATA_BUFFER, MFVideoFormat_H264, MFVideoFormat_IYUV, MFVideoInterlace_Progressive, eAVEncCommonRateControlMode_CBR, eAVEncH264VProfile_High,
        },
        System::{
            Com::{CLSCTX_INPROC_SERVER, CoCreateInstance},
            LibraryLoader::{GetProcAddress, LOAD_LIBRARY_SEARCH_SYSTEM32, LoadLibraryExW},
        },
    },
    core::{Error, GUID, HRESULT, Interface, Result, Type, s, w},
};

const SECOND: u64 = 10_000_000;

type Create = unsafe extern "system" fn(*mut *mut c_void) -> HRESULT;
type CreateSized = unsafe extern "system" fn(u32, *mut *mut c_void) -> HRESULT;
type Export = unsafe extern "system" fn() -> isize;
type Start = unsafe extern "system" fn(u32, u32) -> HRESULT;

struct Library {
    media_type: Create,
    sample: Create,
    buffer: CreateSized,
}

static LIBRARY: LazyLock<Option<Library>> = LazyLock::new(|| {
    LazyLock::force(&APARTMENT);
    unsafe {
        let module = LoadLibraryExW(w!("mfplat.dll"), None, LOAD_LIBRARY_SEARCH_SYSTEM32).ok()?;
        let start = transmute::<Export, Start>(GetProcAddress(module, s!("MFStartup"))?);
        start(MF_VERSION, MFSTARTUP_LITE).ok().ok()?;
        Some(Library {
            media_type: transmute::<Export, Create>(GetProcAddress(module, s!("MFCreateMediaType"))?),
            sample: transmute::<Export, Create>(GetProcAddress(module, s!("MFCreateSample"))?),
            buffer: transmute::<Export, CreateSized>(GetProcAddress(module, s!("MFCreateMemoryBuffer"))?),
        })
    }
});

fn library() -> Result<&'static Library> {
    LIBRARY.as_ref().ok_or(Error::from(E_NOTIMPL))
}

fn create<T: Interface>(make: impl FnOnce(*mut *mut c_void) -> HRESULT) -> Result<T> {
    let mut made = null_mut();
    make(&mut made).ok()?;
    unsafe { T::from_abi(made) }
}

fn sample(size: usize) -> Result<(IMFSample, IMFMediaBuffer)> {
    let library = library()?;
    let length = u32::try_from(size).map_err(|_| E_INVALIDARG)?;
    unsafe {
        let buffer: IMFMediaBuffer = create(|made| (library.buffer)(length, made))?;
        let sample: IMFSample = create(|made| (library.sample)(made))?;
        sample.AddBuffer(&buffer)?;
        Ok((sample, buffer))
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Packet {
    pub bytes: Vec<u8>,
    pub time: i64,
    pub key: bool,
}

struct Transform(IMFTransform);

unsafe impl Send for Transform {}

impl Transform {
    fn new(class: &GUID) -> Result<Self> {
        library()?;
        unsafe { CoCreateInstance(class, None, CLSCTX_INPROC_SERVER).map(Self) }
    }

    fn begin(&self) -> Result<()> {
        unsafe {
            self.0.ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0)?;
            self.0.ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0)
        }
    }

    fn write(&self, bytes: &[u8], time: i64, duration: i64) -> Result<Vec<Packet>> {
        let (sample, buffer) = sample(bytes.len())?;
        unsafe {
            let mut target = null_mut();
            buffer.Lock(&mut target, None, None)?;
            copy_nonoverlapping(bytes.as_ptr(), target, bytes.len());
            buffer.Unlock()?;
            buffer.SetCurrentLength(bytes.len() as u32)?;
            sample.SetSampleTime(time)?;
            sample.SetSampleDuration(duration)?;
            self.0.ProcessInput(0, &sample, 0)?;
        }
        self.read()
    }

    fn finish(&self) -> Result<Vec<Packet>> {
        unsafe {
            self.0.ProcessMessage(MFT_MESSAGE_NOTIFY_END_OF_STREAM, 0)?;
            self.0.ProcessMessage(MFT_MESSAGE_COMMAND_DRAIN, 0)?;
        }
        self.read()
    }

    fn read(&self) -> Result<Vec<Packet>> {
        let mut packets = Vec::new();
        loop {
            let size = unsafe { self.0.GetOutputStreamInfo(0)? }.cbSize;
            let (target, _) = sample((size as usize).max(1 << 16))?;
            let mut output = [MFT_OUTPUT_DATA_BUFFER { pSample: ManuallyDrop::new(Some(target)), ..Default::default() }];
            let result = unsafe { self.0.ProcessOutput(0, &mut output, &mut 0) };
            let [output] = output;
            drop(ManuallyDrop::into_inner(output.pEvents));
            let sample = ManuallyDrop::into_inner(output.pSample);
            match result {
                Err(error) if error.code() == MF_E_TRANSFORM_NEED_MORE_INPUT => return Ok(packets),
                result => result?,
            }
            packets.push(packet(&sample.ok_or(E_FAIL)?)?);
        }
    }
}

fn packet(sample: &IMFSample) -> Result<Packet> {
    unsafe {
        let buffer = sample.ConvertToContiguousBuffer()?;
        let (mut source, mut length) = (null_mut(), 0);
        buffer.Lock(&mut source, None, Some(&mut length))?;
        let bytes = if length == 0 { Vec::new() } else { from_raw_parts(source, length as usize).to_vec() };
        buffer.Unlock()?;
        Ok(Packet { bytes, time: sample.GetSampleTime().unwrap_or_default(), key: sample.GetUINT32(&MFSampleExtension_CleanPoint).unwrap_or_default() != 0 })
    }
}

fn media_type(major: GUID, subtype: GUID, numbers: &[(GUID, u32)]) -> Result<IMFMediaType> {
    let library = library()?;
    unsafe {
        let kind: IMFMediaType = create(|made| (library.media_type)(made))?;
        kind.SetGUID(&MF_MT_MAJOR_TYPE, &major)?;
        kind.SetGUID(&MF_MT_SUBTYPE, &subtype)?;
        for (key, value) in numbers {
            kind.SetUINT32(key, *value)?;
        }
        Ok(kind)
    }
}

#[derive(Clone, Copy, Debug)]
pub struct VideoFormat {
    pub width: u32,
    pub height: u32,
    pub rate: u32,
    pub rate_base: u32,
    pub key_interval: u32,
    pub bit_rate: u32,
}

impl VideoFormat {
    fn media_type(&self, subtype: GUID, numbers: &[(GUID, u32)]) -> Result<IMFMediaType> {
        let kind = media_type(MFMediaType_Video, subtype, numbers)?;
        let pair = |high: u32, low: u32| (high as u64) << 32 | low as u64;
        unsafe {
            kind.SetUINT32(&MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive.0 as u32)?;
            kind.SetUINT64(&MF_MT_FRAME_SIZE, pair(self.width, self.height))?;
            kind.SetUINT64(&MF_MT_FRAME_RATE, pair(self.rate, self.rate_base))?;
            kind.SetUINT64(&MF_MT_PIXEL_ASPECT_RATIO, pair(1, 1))?;
        }
        Ok(kind)
    }
}

pub struct VideoEncoder {
    transform: Transform,
    size: usize,
    duration: i64,
    header: Vec<u8>,
}

impl VideoEncoder {
    pub fn new(format: &VideoFormat) -> Result<Self> {
        let transform = Transform::new(&CMSH264EncoderMFT)?;
        let output = format.media_type(MFVideoFormat_H264, &[(MF_MT_AVG_BITRATE, format.bit_rate), (MF_MT_MPEG2_PROFILE, eAVEncH264VProfile_High.0 as u32)])?;
        let input = format.media_type(MFVideoFormat_IYUV, &[])?;
        let header = unsafe {
            let codec: ICodecAPI = transform.0.cast()?;
            for (key, value) in [
                (CODECAPI_AVEncCommonRateControlMode, eAVEncCommonRateControlMode_CBR.0 as u32),
                (CODECAPI_AVEncCommonMeanBitRate, format.bit_rate),
                (CODECAPI_AVEncMPVGOPSize, format.key_interval),
                (CODECAPI_AVEncMPVDefaultBPictureCount, 0),
            ] {
                codec.SetValue(&key, &value.into())?;
            }
            transform.0.SetOutputType(0, &output, 0)?;
            transform.0.SetInputType(0, &input, 0)?;
            let current = transform.0.GetOutputCurrentType(0)?;
            let mut header = vec![0; current.GetBlobSize(&MF_MT_MPEG_SEQUENCE_HEADER)? as usize];
            current.GetBlob(&MF_MT_MPEG_SEQUENCE_HEADER, &mut header, None)?;
            header
        };
        transform.begin()?;
        let duration = SECOND * u64::from(format.rate_base) / u64::from(format.rate.max(1));
        Ok(Self { transform, size: format.width as usize * format.height as usize / 2 * 3, duration: duration as i64, header })
    }

    pub fn header(&self) -> &[u8] {
        &self.header
    }

    pub fn write(&self, planes: &[u8], time: i64) -> Result<Vec<Packet>> {
        if planes.len() != self.size {
            return Err(E_INVALIDARG.into());
        }
        self.transform.write(planes, time, self.duration)
    }

    pub fn finish(&self) -> Result<Vec<Packet>> {
        self.transform.finish()
    }
}

#[derive(Clone, Copy, Debug)]
pub struct SoundFormat {
    pub input_rate: u32,
    pub input_channels: u32,
    pub rate: u32,
    pub channels: u32,
    pub bit_rate: u32,
    pub priming: u32,
}

fn sound(subtype: GUID, rate: u32, channels: u32, bits: u32, extra: &[(GUID, u32)]) -> Result<IMFMediaType> {
    let kind = media_type(MFMediaType_Audio, subtype, &[(MF_MT_AUDIO_SAMPLES_PER_SECOND, rate), (MF_MT_AUDIO_NUM_CHANNELS, channels), (MF_MT_AUDIO_BITS_PER_SAMPLE, bits)])?;
    for (key, value) in extra {
        unsafe { kind.SetUINT32(key, *value)? };
    }
    Ok(kind)
}

fn pcm(subtype: GUID, rate: u32, channels: u32, bits: u32) -> Result<IMFMediaType> {
    let block = channels.saturating_mul(bits) / 8;
    sound(subtype, rate, channels, bits, &[(MF_MT_AUDIO_BLOCK_ALIGNMENT, block), (MF_MT_AUDIO_AVG_BYTES_PER_SECOND, rate.saturating_mul(block)), (MF_MT_ALL_SAMPLES_INDEPENDENT, 1)])
}

const AAC_LC: u32 = 0x29;

pub struct SoundEncoder {
    resampler: Transform,
    encoder: Transform,
    lead: Option<Vec<u8>>,
}

impl SoundEncoder {
    pub fn new(format: &SoundFormat) -> Result<Self> {
        let SoundFormat { input_rate, input_channels, rate, channels, bit_rate, priming } = *format;
        let (resampler, encoder) = (Transform::new(&CResamplerMediaObject)?, Transform::new(&AACMFTEncoder)?);
        let samples = pcm(MFAudioFormat_PCM, rate, channels, 16)?;
        unsafe {
            resampler.0.SetInputType(0, &pcm(MFAudioFormat_Float, input_rate, input_channels, 32)?, 0)?;
            resampler.0.SetOutputType(0, &samples, 0)?;
            resampler.0.cast::<IWMResamplerProps>()?.SetHalfFilterLength(60)?;
            encoder.0.SetInputType(0, &samples, 0)?;
            encoder.0.SetOutputType(0, &sound(MFAudioFormat_AAC, rate, channels, 16, &[(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, bit_rate / 8), (MF_MT_AAC_AUDIO_PROFILE_LEVEL_INDICATION, AAC_LC)])?, 0)?;
        }
        resampler.begin()?;
        encoder.begin()?;
        Ok(Self { resampler, encoder, lead: Some(vec![0; priming as usize * channels as usize * 2]) })
    }

    fn encode(&mut self, pieces: Vec<Packet>) -> Result<Vec<Packet>> {
        let mut packets = Vec::new();
        for bytes in self.lead.take().into_iter().chain(pieces.into_iter().map(|piece| piece.bytes)) {
            packets.extend(self.encoder.write(&bytes, 0, 0)?);
        }
        Ok(packets)
    }

    pub fn write(&mut self, samples: &[f32]) -> Result<Vec<Packet>> {
        let bytes: Vec<u8> = samples.iter().flat_map(|sample| sample.to_le_bytes()).collect();
        let pieces = self.resampler.write(&bytes, 0, 0)?;
        self.encode(pieces)
    }

    pub fn finish(&mut self) -> Result<Vec<Packet>> {
        let pieces = self.resampler.finish()?;
        let mut packets = self.encode(pieces)?;
        packets.extend(self.encoder.finish()?);
        Ok(packets)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{f32::consts::TAU, thread};
    use windows::Win32::Media::MediaFoundation::{CMSAACDecMFT, CMSH264DecoderMFT, MF_E_TRANSFORM_STREAM_CHANGE, MF_MT_USER_DATA};

    const PRIMING: usize = 1024;

    fn video(width: u32, height: u32) -> VideoFormat {
        VideoFormat { width, height, rate: 30_000, rate_base: 1001, key_interval: 30, bit_rate: 1_000_000 }
    }

    fn picture(width: usize, height: usize, index: usize) -> Vec<u8> {
        let luma = (0..height).flat_map(|y| (0..width).map(move |x| (40 + (x + y / 2 + index * 4) % 160) as u8));
        let chroma = |base: usize| (0..width * height / 4).map(move |_| (base + index) as u8);
        luma.chain(chroma(90)).chain(chroma(130)).collect()
    }

    fn decoded(decoder: &Transform, mut read: Result<Vec<Packet>>, frames: &mut Vec<Packet>) -> Result<()> {
        while read.as_ref().is_err_and(|error| error.code() == MF_E_TRANSFORM_STREAM_CHANGE) {
            unsafe {
                let kind = (0..).map_while(|index| decoder.0.GetOutputAvailableType(0, index).ok()).find(|kind| kind.GetGUID(&MF_MT_SUBTYPE) == Ok(MFVideoFormat_IYUV));
                decoder.0.SetOutputType(0, &kind.ok_or(E_FAIL)?, 0)?;
            }
            read = decoder.read();
        }
        frames.extend(read?);
        Ok(())
    }

    #[test]
    fn frames_come_back_in_order_with_their_times_and_pictures() -> Result<()> {
        const COUNT: usize = 70;
        for (width, height) in [(320, 240), (240, 320), (48, 48)] {
            let format = video(width, height);
            let encoder = VideoEncoder::new(&format)?;
            let pictures: Vec<_> = (0..COUNT).map(|index| picture(width as usize, height as usize, index)).collect();
            let times: Vec<_> = (0..COUNT as i64).map(|index| index * 333_667 + 13).collect();
            let mut packets = Vec::new();
            for (planes, time) in pictures.iter().zip(&times) {
                packets.extend(encoder.write(planes, *time)?);
            }
            packets.extend(encoder.finish()?);
            assert_eq!(packets.iter().map(|packet| packet.time).collect::<Vec<_>>(), times);
            assert_eq!(packets.iter().enumerate().filter(|(_, packet)| packet.key).map(|(index, _)| index).collect::<Vec<_>>(), [0, 30, 60]);
            assert!(encoder.header().starts_with(&[0, 0, 0, 1, 0x67, 100]));

            let decoder = Transform::new(&CMSH264DecoderMFT)?;
            unsafe {
                decoder.0.SetInputType(0, &format.media_type(MFVideoFormat_H264, &[])?, 0)?;
                decoder.0.SetOutputType(0, &format.media_type(MFVideoFormat_IYUV, &[])?, 0)?;
            }
            decoder.begin()?;
            let mut frames = Vec::new();
            for packet in &packets {
                decoded(&decoder, decoder.write(&packet.bytes, packet.time, 0), &mut frames)?;
            }
            decoded(&decoder, decoder.finish(), &mut frames)?;
            assert_eq!(frames.iter().map(|frame| frame.time).collect::<Vec<_>>(), times);
            let (width, height) = (width as usize, height as usize);
            for (index, (frame, planes)) in frames.iter().zip(&pictures).enumerate() {
                let rows = height.next_multiple_of(16);
                assert_eq!(frame.bytes.len(), width * rows / 2 * 3);
                let luma: usize = (0..width * height).map(|at| frame.bytes[at].abs_diff(planes[at]) as usize).sum();
                assert!(luma < width * height * 6, "{width}x{height} frame {index}: {}", luma / width / height);
                for (plane, wanted) in [90, 130].into_iter().enumerate() {
                    let middle = width * rows + (plane * 2 + 1) * width * rows / 8 + width / 4;
                    assert!(frame.bytes[middle].abs_diff((wanted + index) as u8) < 6, "{width}x{height} frame {index}");
                }
            }
        }
        Ok(())
    }

    #[test]
    fn the_bit_rate_is_kept() -> Result<()> {
        for (width, height, bit_rate, noise, expected) in [(320, 240, 300_000, 3, 0.7..1.3), (320, 240, 1_200_000, 5, 0.7..1.3), (640, 360, 1_000_000, 4, 0.7..1.3), (640, 360, 1_000_000, 0, 0.0..0.3)] {
            let encoder = VideoEncoder::new(&VideoFormat { bit_rate, ..video(width, height) })?;
            let (mut seed, mut packets) = (1u32, Vec::new());
            for index in 0..150 {
                let mut planes = picture(width as usize, height as usize, if noise == 0 { 0 } else { index });
                for byte in &mut planes[..(width * height) as usize] {
                    seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                    *byte = byte.wrapping_add((u64::from(seed) >> (32 - noise)) as u8);
                }
                packets.extend(encoder.write(&planes, index as i64 * 333_667)?);
            }
            packets.extend(encoder.finish()?);
            let size: usize = packets.iter().map(|packet| packet.bytes.len()).sum();
            let average = size as f64 * 8.0 / (150.0 * 1001.0 / 30_000.0) / f64::from(bit_rate);
            assert!(expected.contains(&average), "{width}x{height} at {bit_rate} with noise {noise}: {average}");
        }
        Ok(())
    }

    #[test]
    fn wrong_pictures_and_sizes_are_refused() -> Result<()> {
        for (width, height) in [(0, 0), (16, 16), (127, 64)] {
            assert!(VideoEncoder::new(&video(width, height)).is_err(), "{width}x{height}");
        }
        let encoder = VideoEncoder::new(&video(64, 64))?;
        for size in [0, 64 * 64, 64 * 96 - 1, 64 * 96 + 1] {
            assert!(encoder.write(&vec![0; size], 0).is_err());
        }
        assert!(encoder.finish()?.is_empty());
        Ok(())
    }

    #[test]
    fn an_encoder_moves_between_threads() -> Result<()> {
        let mut encoder = VideoEncoder::new(&video(64, 64))?;
        let mut count = 0;
        for index in 0..40 {
            let packets;
            (encoder, packets) = thread::spawn(move || {
                let packets = encoder.write(&picture(64, 64, index), index as i64 * 333_667);
                (encoder, packets)
            })
            .join()
            .unwrap();
            count += packets?.len();
        }
        assert_eq!(count + encoder.finish()?.len(), 40);
        Ok(())
    }

    fn sound_of(format: &SoundFormat, frames: usize) -> Result<(Vec<Packet>, Vec<f32>)> {
        let mut encoder = SoundEncoder::new(format)?;
        let step = TAU * 1000.0;
        let samples: Vec<f32> = (0..frames).flat_map(|frame| vec![(step * frame as f32 / format.input_rate as f32).cos() / 2.0; format.input_channels as usize]).collect();
        let mut packets = Vec::new();
        for part in samples.chunks(1000 * format.input_channels as usize) {
            packets.extend(encoder.write(part)?);
        }
        packets.extend(encoder.finish()?);

        let index = [48_000, 44_100, 32_000].iter().position(|rate| *rate == format.rate).unwrap() as u32 + 3;
        let config = 2 << 11 | index << 7 | format.channels << 3;
        let user = [vec![0; 12], vec![(config >> 8) as u8, config as u8]].concat();
        let input = sound(MFAudioFormat_AAC, format.rate, format.channels, 16, &[])?;
        let decoder = Transform::new(&CMSAACDecMFT)?;
        unsafe {
            input.SetBlob(&MF_MT_USER_DATA, &user)?;
            decoder.0.SetInputType(0, &input, 0)?;
            decoder.0.SetOutputType(0, &pcm(MFAudioFormat_PCM, format.rate, format.channels, 16)?, 0)?;
        }
        decoder.begin()?;
        let mut bytes = Vec::new();
        for packet in &packets {
            bytes.extend(decoder.write(&packet.bytes, 0, 0)?);
        }
        bytes.extend(decoder.finish()?);
        let heard = bytes.iter().flat_map(|piece| piece.bytes.chunks_exact(2 * format.channels as usize)).map(|frame| f32::from(i16::from_le_bytes([frame[0], frame[1]])) / 32_768.0).collect();
        Ok((packets, heard))
    }

    #[test]
    fn a_tone_comes_back_whole_after_the_priming() -> Result<()> {
        let formats = [(44_100, 2, 44_100, 2), (48_000, 2, 44_100, 2), (44_100, 1, 44_100, 1), (16_000, 1, 44_100, 2), (48_000, 1, 48_000, 1), (44_100, 2, 44_100, 1), (44_100, 1, 32_000, 1)];
        for (input_rate, input_channels, rate, channels) in formats {
            let format = SoundFormat { input_rate, input_channels, rate, channels, bit_rate: 128_000, priming: PRIMING as u32 };
            let (packets, heard) = sound_of(&format, input_rate as usize)?;
            assert!(packets.len() * 1024 >= PRIMING + rate as usize, "{format:?}");
            assert!(packets.len() * 1024 < PRIMING + rate as usize + 3 * 1024, "{format:?}");
            let tone = |frame: usize| (TAU * 1000.0 * frame as f32 / rate as f32).cos() / 2.0;
            for start in [0, 256, 1024, rate as usize / 2, rate as usize - 512] {
                let error = (start..start + 256).map(|frame| (heard[PRIMING + frame] - tone(frame)).powi(2)).sum::<f32>() / 256.0;
                assert!(error.sqrt() < 0.02, "{format:?} at {start}: {}", error.sqrt());
            }
        }
        Ok(())
    }

    #[test]
    fn short_sounds_are_not_lost() -> Result<()> {
        let format = SoundFormat { input_rate: 44_100, input_channels: 1, rate: 44_100, channels: 1, bit_rate: 64_000, priming: PRIMING as u32 };
        for frames in [1, 1023, 1024, 1025, 4096] {
            let (packets, _) = sound_of(&format, frames)?;
            assert!(packets.len() * 1024 >= PRIMING + frames, "{frames}: {}", packets.len());
        }
        assert!(SoundEncoder::new(&SoundFormat { rate: 8_000, ..format }).is_err());
        assert!(SoundEncoder::new(&SoundFormat { bit_rate: 32_000, ..format }).is_err());
        assert!(SoundEncoder::new(&SoundFormat { channels: 2, ..format }).is_err());
        Ok(())
    }
}
