# BitPerfectCore Architecture

How BitPerfectCore plays a file, as the code does it today. The public types are documented in the source; this page shows how they fit together.

## Goals

- **Bit-perfect when possible:** the samples that reach the DAC are the ones stored in the file.
- **Honest when not:** every difference between the file and the output is reported (`PlaybackStatus`), never hidden.
- **Real-time safe:** the audio thread only copies memory. No disk access, decoding, lock or allocation happens there.
- **macOS 10.15 and later**, on Intel and Apple Silicon.

## Overview

```
 Client app (Perfecta, BitPerfectCLI)
        │  play / setNextTrack / pause / seek          ▲ statePublisher, playbackStatusPublisher,
        ▼                                              │ trackChangePublisher, errorPublisher
 ┌──────────────────────────────────────────────────────────────┐
 │ BitPerfectEngine            (one control queue, main by default) │
 │   chooses the device, owns the renderer, watches the device,     │
 │   releases the output after a long pause, hands over next track  │
 └──────────────┬───────────────────────────────────────────────┘
                ▼
 ┌──────────────────────────────────────────────────────────────┐
 │ AudioUnitRenderer                                                │
 │   RatePolicy + DeviceCapabilityHelper → playback rate             │
 │   ClientFormat → PCM format the file is read in                   │
 │   PhysicalFormat → bit depth on the wire                          │
 │   hog mode, AUHAL output unit, PlaybackStatus                     │
 └──────┬──────────────────────────────────────────────┬────────┘
        ▼                                              ▼
 StreamDecoder thread                         Real-time render callback
   ExtAudioFile read (+ FLAC/ALAC decode,       copies from the ring buffer
   + sample rate conversion only when the       into the output buffer, nothing else
   output forces it) → lock-free ring buffer ──▶
                                                       ▼
                                              Core Audio HAL → device (DAC)
```

## Components

| Type | Folder | Role |
|---|---|---|
| `BitPerfectEngine` | `Engine/` | The public entry point. Plays a file, queues the next one, pause/resume/seek/stop, publishes state, status, track changes and errors. Not thread-safe by design: call it on the queue given at creation. |
| `TrackChange` | `Engine/` | How a track started: `.started`, `.gapless` or `.reconfigured`. |
| `AudioUnitRenderer` | `Renderer/` | Opens the file with `ExtAudioFile`, configures the device and an AUHAL output unit, takes exclusive (hog) mode, and evaluates the `PlaybackStatus`. |
| `StreamDecoder` | `Renderer/` | Decoder thread: reads and decodes into the ring buffer, a few seconds ahead. Continues into a queued file in the same buffer for gapless playback. |
| `RingBuffer`, `AtomicInt64` | `Renderer/LockFree.swift`, `CBitPerfectAtomics` | Single-producer, single-consumer ring buffer and counters, in C with C11 atomics, so the render callback touches no Swift object. |
| `ClientFormat` | `Renderer/` | Chooses the PCM format a file is read in (the format handed to the output). Uses the file's own bit depth, including the real depth of FLAC and ALAC files. |
| `OpenAudioFile` | `Renderer/` | An `ExtAudioFile` open for playback, closed when released. |
| `RatePolicy` | `Device/` | The sample rate policy (below), as one pure function. |
| `DeviceCapabilityHelper` | `Device/` | Applies the limits that come before the policy: compatible mode for digital outputs, a verified device profile, a limit learned in this session. |
| `SampleRateManager` | `Device/` | Reads and sets the device's nominal sample rate and waits until the device reports it. |
| `PhysicalFormat` | `Device/` | Chooses the physical stream format, which decides the bit depth the DAC receives. |
| `PropertyWait`, `PropertyListeners` | `Device/` | Wait for, and listen to, Core Audio property changes. |
| `DeviceMonitor` | `Device/` | Watches the playing device: removed or switched off, rate, hog owner, volume and mute changes. |
| `DeviceVolume` | `Device/` | Reads the device's volume and mute, reported as notes in the status. |
| `AudioDeviceManager`, `AudioDevice` | `Device/` | Device enumeration, default devices, device changes. |
| `DeviceCapabilityTester`, `DeviceProfile`, `DeviceProfileManager` | `Device/` | Interactive test-tone check of the rates a digital output really accepts (for S/PDIF, which cannot report its receiver), stored as profiles with Core Data. |
| `PlaybackStatus` | `Core/` | Source, stream and device formats, exclusive or not, and the list of deviations. `isBitPerfect`, `summary` and `notes` are built from it. |
| `PlaybackSettings` | `Core/` | Compatible mode and the maximum rate for digital outputs. |
| `FormatDetector`, `FLACDecoder`, `ALACDecoder`, `PCMDecoder` | `Decoder/` | Detect the format and read metadata. Playback itself reads through `ExtAudioFile`. |
| `PlaylistManager`, `Playlist`, `Track` | `Playlist/` | In-memory queue with next/previous, repeat and shuffle. Not wired to the engine: the app decides the next track and calls `setNextTrack(url:)`. |
| `Log` | `Core/` | `os_log` categories under the subsystem `com.perfecta-labs.bitperfectcore`. |

## Playing a file

1. **Device.** The device given to `configure(device:)`, or else the current default output.
2. **Format.** `ExtAudioFile` opens the file and reports its format. `ClientFormat` picks the PCM format it will be read in: the file's own sample format for WAV and AIFF, and the real source depth for FLAC and ALAC (a 24-bit FLAC is read as 24-bit, never as 16-bit).
3. **Rate.** `DeviceCapabilityHelper` collects any limit, then `RatePolicy` picks the playback rate (see below). `SampleRateManager` sets the device to it and waits until the device confirms.
4. **Exclusive mode.** The renderer takes hog mode, so the system mixer and other apps are out of the path.
5. **Physical format.** `PhysicalFormat` sets the stream's physical format to the source depth, or else the narrowest wider one (padding is lossless). Only when the device has neither is the depth reduced, and the status reports it.
6. **Pipeline.** The ring buffer is sized for `AudioConstants.decodeAheadSeconds`, the decoder prefills `AudioConstants.prefillSeconds`, and the output unit starts.
7. **Status.** The renderer compares the file, the stream and what the device reports, and publishes a `PlaybackStatus`.

## The sample rate policy

Implemented in `RatePolicy` and tested in `RatePolicyTests`:

1. Play at the file's native rate whenever the output accepts it, even when it could go higher.
2. Never upsample by choice.
3. Downsample only when the output, or a configured limit, forces it. Prefer the same family (176.4 → 88.2 kHz, 192 → 96 kHz); only when none exists, use the highest accepted rate below the file's.
4. If the output accepts nothing at or below the file's rate, the lowest accepted rate is the only way to play it. That is an upsample forced by the output, and the status says so.

Any rate other than the native one is converted on the decoder thread by `ExtAudioFile` at maximum converter quality, and reported as `.resampled(from:to:)`.

## Honest status

`PlaybackStatus` lists every `Deviation`. Those that change the samples make the track not bit-perfect:

| Deviation | Breaks bit-perfect |
|---|---|
| `resampled(from:to:)` | yes |
| `bitDepthReduced(from:to:)` | yes |
| `sourceBitDepthUnknown` | yes (cannot be confirmed) |
| `sharedMode` (system mixer in the path) | yes |
| `builtInOutput` (built-in speakers or headphone jack apply processing) | yes |
| `bitDepthPadded(from:to:)` (for example 24-bit in a 32-bit word) | no |
| `fallback(reason:)` | no, the other deviations tell what changed |
| `deviceVolume(percent:)`, `deviceMuted` | no, shown as notes |

The status is evaluated again when the device changes under the track (rate, hog owner, volume, mute).

## Real-time safety

- The `StreamDecoder` thread does all disk reads, decoding and, when forced, rate conversion. It writes into a lock-free ring buffer that holds two seconds of audio, which also covers slow reads of cloud-synced files.
- The render callback reads a plain `RenderContext` (C pointers only) and copies from the ring buffer. It takes no lock, allocates nothing, touches no Swift object and does no I/O.
- If the buffer runs short before the end of the file, the callback outputs silence for the rest and counts an underrun. The engine logs the count when the track finishes.

## Gapless playback

- `setNextTrack(url:)` sets the track that follows the current one.
- If both read into the same samples (same rate, bit depth, channel count and sample type, `ClientFormat.canFollow`), the renderer queues it and the decoder continues into it in the same ring buffer. The output never stops, and its first sample follows the last sample of the current track. `trackChangePublisher` sends `.gapless` when it is heard.
- Otherwise, once the current track has ended, the engine reconfigures the output for the next one (a short silence) and sends `.reconfigured` with the new status. Tracks are never resampled to join them.

## Lifecycle

- **End of track:** with no next track, the engine stops, releases the output and publishes `.finished`. `resume()` then plays the track again from the start.
- **Pause:** the output stays in exclusive mode for `exclusiveReleaseDelay` (60 s by default), then is released so other apps can play. Resuming takes it back and continues from the same position. `seek(to:)` while released moves the resume position.
- **Device removed or switched off:** playback stops, the output is released and `errorPublisher` sends `deviceDisconnected(name:)`. The engine does not switch to another output by itself.
- **Default output changed:** used for the next track when the engine was not holding a device. Holding hog mode can itself move the default output, so a change seen while playing is not taken as the user's choice.
- **Stop or deinit:** hog mode is always released.

## Threading

| Thread | What runs there |
|---|---|
| Control queue (main by default) | Every public engine call, the publishers, the end-of-track poll, device notifications |
| Decoder thread | `ExtAudioFile` reads, decoding, forced rate conversion, writing the ring buffer |
| Real-time render thread | Copying from the ring buffer to the output |
| Core Audio listener queues | Property changes, forwarded to the control queue |

## Logging

`Log` wraps `os_log` (available on macOS 10.15) with categories such as `engine`, `renderer`, `device` and `decoder` under the subsystem `com.perfecta-labs.bitperfectcore`. Nothing is logged from the render callback.

## Tests

`swift test` runs the `BitPerfectCoreTests` target. Synthetic WAV, AIFF, FLAC and ALAC files at 16 and 24 bit and 44.1 to 192 kHz are generated at test time (`Support/AudioFixture.swift`) and compared sample by sample with what the read path delivers. Other tests cover the rate policy, client and physical formats, the ring buffer, the stream decoder (including gapless joins), playback status and the playback lifecycle. Tests that need an output device skip themselves when there is none.

What unit tests cannot cover (a real DAC, optical output, the 2012 Mac) is checked by hand; see [TESTING.md](TESTING.md).

## Not supported

- Lossy formats (MP3, AAC) and DSD.
- More than the channels the file has: no upmixing or downmixing.
- Any processing: no EQ, no volume in software, no crossfade.
