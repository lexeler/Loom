# Loom audio

Sound effects, music and positional sound for Loom documents and games: the `.sound` and `.audio` modifiers and `audio.*` actions, the engine behind them, trust limits, the `LoomAudioPayload` format and how plugin sounds are decoded.
Read it when a document plays sound, when you tune voices or spatial audio, or when a host supplies sounds. The syntax summary is the [audio](../Sources/LoomCompiler/Docs/audio.md) topic (`loomc docs audio`).

Related pages: [Game core](game-core.md) (game loop and pause), [Loom3D](loom3d.md) (the camera as listener), [Security model](security.md) (trust levels).

`LoomAudio` is a SwiftPM target in this package. It plays through `AVAudioEngine` on macOS and through its own mixer on Linux and Windows (see [Linux and Windows](#linux-and-windows)). The code in `Sources/LoomAudio/Portable` uses no Apple framework and is the whole target on Linux and Windows: sessions, voices, music and the mixer, clips and their cache, the built-in synthesiser, the pan and attenuation of positional voices, and the parsing of `.audio(...)` with its trust limits and volume overrides. `LoomAudioPayload` is the PCM payload format that untrusted audio is decoded into; it depends only on the bounds-checked byte readers of the dependency-free `LoomWireBytes` module. The host installs `LoomAudio` once with `LoomAudio.install()`, next to `Loom2D.install()` and `Loom3D.install()`.

## Syntax

```swift
import audio
state level = 1
state paused = false
state speed = 0
state jumps = 0

Physics {
    Circle().fill(.accent).frame(width: 24, height: 24).body(.dynamic).id("hero")
        .sound("builtin:engine", loop: true, volume: 0.6, pitch: 0.8 + speed / 20)
    Rect().fill("orange").frame(width: 40, height: 40).id("coin").sound("builtin:coin", trigger: level)
}
.audio(music: level == 1 ? "builtin:music1" : "builtin:music2", crossfade: 2, paused: paused, listener: "hero")

on collide(a, b, speed) { audio.playOn(a, "builtin:hit", min(1, speed / 400)) }
on key(code, down) { if code == "space" && down { jumps += 1; audio.play("builtin:jump", 0.8, 0, 1 + random(jumps) * 0.1) } }
```

- `.sound(name, loop:, volume:, pitch:, pan:, playing:, trigger:, spatial:, range:, voices:, fade:)` on any view or 3D node is an emitter. With `loop: true` it plays while `playing` is true and stops with a `fade` when it turns false or the view goes away; `volume` and `pitch` follow state every frame. Without `loop` it is a one-shot played when the view appears and every time `trigger` changes. `spatial: true` (the default) places it at the view or node relative to the listener; `voices` caps how many copies of this sound play at once (4 by default, the oldest is stolen).
- `.audio(music:, musicVolume:, loopMusic:, crossfade:, volume:, effectsVolume:, paused:, listener:, range:, rolloff:, spatial: .panning | .hrtf, voices:)` once per document configures it: the music track (changing the name crossfades over `crossfade` seconds, `""` fades it out), master, music and effects bus volumes, pause, the listener element or 3D node id, the distance at which positional sound is silent, the attenuation curve and the voice limit (clamped to the trust limit).
- `import audio` actions: `audio.play(name, volume?, pan?, pitch?)`, `audio.playAt(name, [x, y] | [x, y, z], volume?, pitch?)`, `audio.playOn(id, name, volume?, pitch?)`, `audio.start(key, name, volume?, pitch?, id?)` (a keyed loop, restarted by the same key), `audio.stop(key, fade?)`, `audio.set(key, volume, pitch?)`, `audio.music(name, fade?, volume?, loop?)`, `audio.stopMusic(fade?)`, `audio.volume("master" | "music" | "effects", value)`, `audio.pause()`, `audio.resume()`, `audio.stopAll()`, `audio.preload([names])`. Queries: `audio.duration(name)` (seconds or `nil` until loaded), `audio.playing(key)`, `audio.voices()`.
- Sound names: `builtin:blip`, `builtin:coin`, `builtin:jump`, `builtin:hit`, `builtin:laser`, `builtin:explosion`, `builtin:powerup`, `builtin:step`, `builtin:engine`, `builtin:hum` (effects, synthesised once and cached) and `builtin:music1`, `builtin:music2` (8 s loops) work everywhere. User documents and plugins also use the sounds of their package (`LoomView.sounds`, see [Plugin audio](#plugin-audio)); app-trusted documents also use clips registered with `LoomAudio.register(name:clip:)` / `LoomAudio.registerPayload(name:data:)` and the host's `LoomAudio.soundLoader`.

## Engine

- One shared `LoomAudioEngine` owns the `AVAudioEngine`. Each `LoomView` that uses audio gets a `LoomAudioSession` with its own mixer on a bus of the engine's main mixer: an effects mixer, a music mixer with two decks, and an `AVAudioEnvironmentNode` for positional voices. Nodes are connected lazily and source first (player, then its mixer, then the session mixer), which keeps a running engine from rendering half-connected graphs.
- Clips keep their samples in the form they arrive in (`LoomAudioClip`): a clip loaded from a payload keeps the host's payload `Data` (Float32 at its own rate and channel count) without copying it, and a synthesised clip keeps a `[Float]` array. Nothing is converted to 48 kHz or duplicated to mono and stereo ahead of time. `byteCost` is every byte a clip keeps alive, `ownedByteCost` the part the engine allocated. `LoomAudioLibrary` caches clips by scope and name: at most 24 MiB the engine allocated and 128 MiB of payloads it references, oldest first. A host scope (`LoomAudioAssetSource.audioAssetScope`) is held while a view of it plays audio and its clips leave the cache when the last one detaches; `builtin` and `app` clips stay. The plugin empties the cache on memory pressure with `LoomAudioLibrary.clearCache()`. Payloads up to 384 KiB are checked inline, larger ones on a background queue; a one-shot that arrives more than 350 ms late is dropped instead of playing out of time.
- Every voice and music deck streams its clip through a `LoomAudioStream`: three preallocated 4096-frame buffers in the voice's format (stereo, or mono for positional voices) and one `AVAudioConverter` that resamples to 48 kHz and maps channels as it goes (a mono clip plays on both sides, a stereo clip on a positional voice is downmixed). A buffer is refilled when the player has consumed it, on a serial queue outside the render thread, so a loop wraps on the exact sample and a crossfade plays both tracks from their own streams. A session's buffers take about 100 KiB per stereo voice; the farm-shaped test (two 60 s stereo tracks, 30 short sounds, 15 playing at once) holds 1.9 MB of stream buffers and no clip copies.
- Voices are pooled `AVAudioPlayerNode`s whose first buffers are scheduled at the engine's next render time, so a sound starts within one IO buffer. Mono voices go through the environment node (pitch via the voice's rate, position in 2D or 3D); stereo voices through the effects mixer (pan via the player's pan). When the session is at its voice limit the oldest voice of the same sound, then the oldest voice overall, is stolen; per-sound limits (`voices:`) are applied first.
- Music: two decks alternate; a new track starts on the idle deck and both ramp over the crossfade. Ramps, fades, emitter positions and the listener are applied by the session's per-frame `update()`, which runs on the view's frame clock only while something plays, fades or moves, and allocates nothing (the test measures 8000 updates with moving voices). The built-in tracks resolve their notes per eighth-note block at 120 BPM. Each block contains 12,000 frames at 48 kHz, and the oscillators and envelopes use the original sample clock.
- Positional sound: in 2D views (`Physics`, ordinary views) the listener is the `listener:` element or the view's centre; a voice is panned by its horizontal offset and attenuated with a smoothstep curve to `range` (the view's larger side by default). In `Scene3D` the listener is the camera (its eye, forward and up), or the `listener:` node, and voices use the environment node's 3D position with inverse-distance rolloff (`spatial: .hrtf` switches to HRTF rendering, for headphones).
- Pause: `.audio(paused: true)`, `audio.pause()`, a paused `Physics` / `Scene3D`, and the view being hidden or off screen all pause the session's players; one-shot end times and fades are shifted so they resume where they were. The engine stops itself 4 s after no session needs it (idle, paused and closed sessions do not) and restarts on demand or after a configuration change (a device switch). Loops and music that cannot start yet, because the output does not render or the engine cannot run, stay wanted and are retried every second; one-shots are dropped after 2 s. `audio.stop`, `audio.stopAll`, `audio.set` and a newer `audio.start` of the same key also apply to a sound that is still loading.
- `LoomAudio.muted` silences every session (the editor and screenshot tools set it).

## Linux and Windows

The portable build has the same session, voices, music, limits and plugin. `LoomAudioDriver`, `LoomAudioGraph` and `LoomAudioPlayer` are the boundary to the output: `AudioNodes.swift` implements them with `AVAudioEngine`, `AudioMixer.swift` in plain Swift.

- `LoomAudioMixer` mixes every session into interleaved 48 kHz stereo Float32 and ramps gains over 256 frames so that changes don't click.
- A clip that isn't at 48 kHz, or that plays at another pitch, goes through a windowed sinc filter (`LoomAudioFilter`) of 16 samples. At normal pitch, tones up to a third of the clip's rate (15 kHz at 44.1 kHz) keep their level within 0.05 dB, and false tones stay below −80 dB. Closer to half the rate it gets worse: at 17 kHz a tone in a 44.1 kHz clip comes with false tones at −37 dB.
- When a clip has more than 48,000 samples for a second of output (a higher rate or pitch), the filter gets longer, with 20 samples times that ratio. What would fold back below 20 kHz stays below −80 dB. What folds back between 20 and 24 kHz is only weakened, and tones from 15 kHz up get quieter (up to 0.8 dB at 17 kHz and 7 dB at 20 kHz). There is a filter for every eighth of an octave, never wider than the ratio needs. A rising pitch uses the narrower filter from its first frame, and a falling one fades to the wider filter over 256 frames. Up to 1.0027 (4.7 cents) the ratio keeps the filter for normal pitch: high tones stay as loud, and tones from 17 kHz up come with a false tone up to 130 Hz below them (−43 dB at 18 kHz, −24 dB at 20 kHz). Each is built on the calling thread when a clip or pitch first needs it, and takes 16 to 40 KB. The ratio ends at 16 (192 kHz at pitch 4), and beyond that the pitch stops rising. A clip at 48 kHz and normal pitch is copied unchanged.
- A voice that is paused, stopped or given another clip plays on for 256 frames (5.3 ms) while it fades out, or for as many as its clip has left. The player is free at once, and `audio.playing` and the end of a sound don't wait for the fade. A resumed voice fades in from the frame where it was paused. A new clip begins at full level, as with `AVAudioPlayerNode`. The memory of an ended voice counts in `bufferBytes` until a timer frees it about a quarter of a second later, or an offline render does once the fade is over. The number of ending voices has no limit of its own: a player adds at most one for each block rendered during a fade. Closing a view or losing the output still cuts the sound off.
- A host sets `LoomAudioMixer.makeDevice` to a `LoomAudioDevice` and calls `render(into:)` from the device's own thread, not from a real-time callback, because the mixer takes a lock. Everything else, `renderOffline` too, belongs to the main thread. It calls `deviceLost()` on the main thread when the output goes away.
- `LoomAudioTimers.shared` supplies timers and main-thread calls. Replace it when the host does not run the main dispatch queue.
- The view implements `LoomAudioHost`, owns a `LoomAudioPlugin` and calls `didRender()` after each layout. LoomDesktop does this in `DocumentAudio.swift` and plays through `cpal`. Its option `--sounds` gives a document its own sounds ([README](../Devkit/desktop/README.md)).
- Bodies of a `Physics` container, views its camera moves and nodes of the first `Scene3D` are heard from their place, as on macOS. `LoomPhysicsSimulation` and `SceneDriver3D` are the `LoomSpatialAudioSource`s of such a host, which returns them from `spatialAudioSources`.
- `spatial: .hrtf` renders the voices of a `Scene3D` for headphones ([below](#binaural-sound-on-linux-and-windows)). Everything else keeps the panning.
- Differences from macOS: `.hrtf` follows a formula instead of measured ears and has no cue for height, and pitch is limited only by the session.

### Binaural sound on Linux and Windows

`LoomAudioBinaural` gives each ear its own delay and filter from the angle between the source and that ear. It contains no measured data.

- Delay and head shadow are equations 2 to 5 of C. P. Brown and R. O. Duda, "A Structural Model for Binaural Sound Synthesis", IEEE Transactions on Speech and Audio Processing 6(5), 1998, with the values given there: a sphere of 8.75 cm radius, 343 m/s, αmin 0.1 and θmin 150°. The ears sit at ±90°. The pinna echoes of the paper are left out.
- A sphere sounds the same in front and behind. So a sound behind the ears loses high frequencies on both sides: a first-order shelf at 4 kHz, from 0 dB beside the head to −6 dB straight behind. These two numbers are our own choice, not a measurement.
- Every voice is heard 14 frames (0.3 ms) later than with panning, so that the nearer ear can be early. Direction changes glide over 2048 frames (43 ms), a change between `.panning` and `.hrtf` fades over 256 frames. Distance, rolloff and volumes work as with panning, and a sound in front is about as loud.
- What it can't do: above, below and in front sound alike, nothing is fitted to the ears of the listener, and there is no room. It is meant for headphones. On loudspeakers both ears hear both sides, so use `.panning` there.
- High sounds are up to 6 dB louder at the ear that faces the source, as around a real head. A loud sound beside the head can so peak 3 dB above panning and reach the ±1 limit of the output.
- The delay is interpolated between frames, which costs up to 0.3 dB at 8 kHz, 1.1 dB at 12 kHz and 3.3 dB at 16 kHz.
- A voice that never uses `.hrtf` runs the same code as before. One that does keeps 2.3 KB for its delay line.

## Limits

| | untrusted | user | app |
|---|---|---|---|
| Voices per view | 4 | 16 | 32 |
| Maximum volume | 0.5 | 1 | 1 |
| Emitters (`.sound`) | 8 | 64 | 256 |
| Music | no | yes | yes |
| Sources | builtins | builtins, package sounds | builtins, package sounds, registered, loader |

Decoded payload limits (`LoomAudioLimits`): `standard` 32 MiB file, 600 s, 240 MiB PCM; `plugin` 2 MiB file, 60 s, 24 MiB PCM; `untrusted` 512 KiB, 8 s, 4 MiB. Names are 1–200 bytes without `/`, `\` or a leading dot; names that failed to load are remembered so a missing sound costs one lookup.

## Payload format

`LoomAudioPayload` (TGA1) is the only audio data the engine accepts from outside the app: a 16-byte little-endian header (magic `TGA1`, version 1, 1 or 2 channels, a zero byte, sample rate 8000–48000, frame count) followed by planar Float32 samples. `decode(_:limits:)` rejects bad magic, versions, formats, truncated or trailing bytes, payloads over the limits and any sample that is not finite or exceeds ±4. The container helpers (`LoomAudioContainer.sniff`, `matches(_:fileExtension:)`, `looksExecutable`) recognise WAV, CAF, M4A (`ftyp` with an audio brand) and ADTS AAC by their bytes.

## Importing WAVE in a host or decode service

`LoomAudioPayload.decodeWave(_:limits:)` converts one complete little-endian RIFF/WAVE file to planar Float32 without AVFoundation. Use `encoded()` to send the result across the existing TGA1 boundary. For an app-owned sound, `LoomAudioClip(name:wave:limits:)` keeps the decoded samples at their original rate without an intermediate TGA1 buffer:

```swift
let clip = try LoomAudioClip(name: "bell", wave: fileBytes, limits: .standard)
LoomAudio.register(name: "bell", clip: clip)
```

Import accepts mono or stereo unsigned 8-bit PCM, signed 16/24/32-bit PCM and IEEE Float32/64. WAVE_FORMAT_EXTENSIBLE accepts PCM or IEEE subtypes with unspecified or standard center / left-right speaker masks. Reduced-precision PCM must be left-aligned with zero low bits. Integer negative full scale maps to −1; float samples retain headroom up to ±4. There is no resampling, downmixing or clipping.

The file must have one `fmt ` chunk before a single nonempty, frame-aligned `data` chunk. Other chunks are skipped with RIFF word padding; frame counts come from the audio bytes, not metadata. The decoder checks file size, rate, channels, duration and expanded payload size (including the TGA1 header) before allocating samples. It rejects incomplete chunks, trailing bytes, unsupported formats and invalid samples.

This is an explicit import API, not fallback detection in `decode` or `LoomAudioClip(name:data:limits:)`. Keep plugin file decoding in the sandbox; only validated TGA1 crosses into playback.

## Importing M4A, AAC, CAF, FLAC, MP3, Ogg Vorbis and AIFF

`LoomAudioPayload.decodeFile(_:limits:)` recognises the container by its bytes and decodes a complete file to planar Float32 in Swift, on every platform. `LoomAudioClip(name:file:limits:)` makes a clip of it. WAVE files go through `decodeWave`.

| Container | Contents |
|---|---|
| M4A | AAC-LC, Apple Lossless; the first sound track of the file |
| ADTS (`.aac`) | AAC-LC, one block per frame |
| CAF | AAC-LC, Apple Lossless, signed 8/16/24/32-bit PCM and Float32/64 in either byte order |
| FLAC (`.flac`) | 4 to 24 bits per sample, with an ID3v2 tag in front of it or without |
| Ogg (`.ogg`, `.oga`) | Vorbis I: both kinds of floor, all three kinds of residue, coupled channels, blocks of 64 to 8192 samples |
| MP3 | Layer III of MPEG-1, MPEG-2 and MPEG-2.5 at 8 to 48 kHz, with a constant, variable or free bit rate and every stereo mode |
| AIFF and AIFF-C (`.aiff`, `.aif`, `.aifc`) | signed PCM of 1 to 32 bits in either byte order, unsigned 8-bit PCM, Float32/64, A-law and µ-law |

- Mono and stereo only, at the rate of the file. There is no resampling or downmixing, so a rate or channel count outside the limits is refused.
- The silence that an encoder adds before and after the sound is cut as the edit list, `iTunSMPB`, the CAF packet table or the `Info`/`Xing` frame of an MP3 says. ADTS and an MP3 without that frame keep it.
- Refused with `badFormat`: HE-AAC (instead of playing it without its upper half), AAC Main, SSR and LTP, frames of 960 samples, coupling channels, fragmented and encrypted files, several edits and packets that overlap.
- FLAC: the checksums of every frame header and every frame are compared, and the number of samples if the file names it. Frames have to follow each other without a gap in their numbers. The MD5 sum of the whole sound isn't compared. All other metadata, the seek table included, is skipped. Refused with `badFormat`: 32-bit samples, a format that changes inside the file, Ogg FLAC.
- A FLAC file that doesn't name its number of samples ends with its last frame. Only an ID3v1 tag, an APE tag or zeros may follow. In a file that names it, nothing after the last sample is read.
- Ogg: the first Vorbis stream plays and other streams beside it are skipped. The checksum and the number of every page of the stream are compared, and a chain of several sounds is refused with `badFormat`. The positions in the pages cut the start and the end, as libvorbis does it. A file cut between two pages plays up to there. An Ogg file without Vorbis, such as Opus or FLAC, is refused with `badMagic`. A Vorbis packet that ends early is valid: what is missing is silent. Codebooks may hold 1,048,576 entries and 4,194,304 values together, and a block may join channels up to 8 times, so that a small file can't take the processor for long.
- One damaged packet refuses the whole file, unless it comes after the end of the sound. AAC, MP3 and Vorbis samples past ±4 are cut there.
- An MP3 begins with an ID3v2 tag or a frame, zero bytes before it are skipped. One valid frame at the start is enough, so other data that begins with the same bytes can give a short noise. Layers I and II are refused, with `badMagic` or, behind an ID3 tag, with `badFormat`. ID3 and APE tags are skipped, checksums are not compared.
- Damage does not refuse an MP3: bytes between frames are skipped, the part of a frame that needs data from before a gap or before the start is silent, and a damaged frame plays what its bits say. A file cut out of a longer one therefore starts with silence. When mono and stereo frames follow each other, the mono ones play on both sides.
- AIFF: a rate that isn't a whole number, such as the 22254.5 Hz of old Mac sounds, is rounded. If the file ends early, the whole frames that are there are kept, and a damaged chunk behind the sound is ignored. Refused with `badFormat`: IMA 4:1, MACE, QDesign and other compressed types.

Decoding stops at the end that the container names. The limits also apply to the silence before the sound, so at most twice the allowed length is decoded and only the sound is kept. This is still a parser of foreign bytes: decode the files of plugins in the sandbox, as below.

## Plugin audio

A plugin package may contain `.wav`, `.caf`, `.m4a` and `.aac` files under `assets/`. Each file must be at most 2 MiB, sniff as its extension's container and not look executable; a package carries at most 32 sounds and 6 MiB of audio (48 MiB decoded), or 64 sounds and 12 MiB (96 MiB decoded) when it declares plugin engine 1.8.0. Using sounds needs the `audio` permission in the manifest.

The files are never decoded in the process that plays them. At import the host sends each one to a sandboxed decode service with no network and no file access. The reference host's service opens the file from memory with AudioToolbox (`AudioFileOpenWithCallbacks` + `ExtAudioFile`), accepts only PCM, AAC and ALAC streams, checks the declared length before decoding, converts to at most two channels of Float32 at up to 48 kHz and replies with a TGA1 payload; it decodes one file at a time (at most 4 queued), with a 10 s watchdog that exits the process. The host validates the reply again with `LoomAudioPayload.validateEncoded(_:limits: .plugin)` before storing it, so a compromised service can only produce a valid, bounded PCM buffer. The reference host writes each validated payload once to a per-plugin cache file named by the source file's SHA-256 and hands the engine the file mapped read-only, so decoded sound costs clean, file-backed pages instead of heap; a later launch maps the cached file (validated again) instead of decoding, and removing the plugin deletes its cache.

At runtime the package's payloads are the view's `sounds` (`LoomAudioAssetSource`); a plugin without the `audio` grant gets no sound source, and its `audio.*` calls and `.sound` / `.audio` modifiers are rejected at validation.

## Tests and benchmark

- `swift test --filter LoomAudioPayloadTests`: portable import of WAVE, M4A, AAC, CAF, FLAC, MP3, Ogg Vorbis and AIFF, format and sample validation, damaged files, and budget boundaries.
- `swift test --filter LoomTests.Audio`: the portable part on macOS, Linux and Windows: clip validation and reads, the cache (scopes, budgets, eviction order, shared loads), placement, configuration parsing and the built-in sounds.
- `swift test --filter LoomAudioMixerTests`: the portable mixer rendered offline, tones at every sample rate and pitch against exact ones, the ends of paused and stopped voices, and binaural voices against the exact solution for a plane wave around a rigid sphere (from 250 Hz to 2 kHz within 4.2 dB and 50 µs up to 60° to the side, looser straight beside the head and at 4 kHz, where the simple filter is too dark at the far ear).
- `swift test --filter LoomAudioTests` at the repository root on macOS: payload format and fuzzing, the engine in offline manual rendering (voices, limits, stealing, pan, pitch, 3D attenuation, crossfades, pause and hide, allocation-free updates, sessions created while the engine runs), the plugin (emitters, triggers, trust, listener, pause with the game loop), the compiler and the gallery pages.
- `swift run -c release loomaudiobench` at the repository root renders an offline engine with N voices and reports the per-frame `update()` cost, the render cost and steady-state allocations.
- Demo gallery ([tools/demo.md](tools/demo.md)), Audio section: **Sound effects**, **Music and crossfades**, **Positional sound in 2D**, **Positional sound in 3D**, **Pause with the game**.

## Rules and pitfalls

- The host must call `LoomAudio.install()`; without it `.sound`, `.audio` and `audio.*` do nothing.
- Use `.audio(...)` once to configure the whole document. Attach it to the outermost view for music or mixer settings alone so the engine can read it without walking the view tree. Documents with `.sound(...)` also scan for emitters.
- A one-shot `.sound` plays when the view appears and whenever `trigger` changes; it does not replay on re-render. A looping `.sound` plays while `playing` is true.
- Trust limits clamp silently: untrusted documents get 4 voices, volume at most 0.5, 8 emitters, built-in sounds only and no music; voices past the limit steal the oldest voice of the same sound, then the oldest overall. `.audio(voices:)` can only lower the limit.
- Package sounds need the `audio` permission; without it a plugin's audio calls and modifiers fail validation.
- Sound names are 1–200 bytes without `/`, `\` or a leading dot. A name that failed to load is remembered and stays silent; `audio.duration(name)` returns `nil` until a clip has loaded, and a one-shot that arrives more than 350 ms late is dropped.
- Sound pauses with the view: hidden or off-screen views, a paused `Physics` or `Scene3D`, `.audio(paused: true)` and `audio.pause()` all pause it and resume where it was.
- 2D spatial sound pans by horizontal offset from the listener and fades out at `range` (default the view's larger side); in `Scene3D` the listener defaults to the camera.
