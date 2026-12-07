# Developer Notes - BitPerfectCore

This document contains critical design decisions, business rules, and technical notes for future developers working on BitPerfectCore.

## Table of Contents
1. [Real-Time Audio Threading](#real-time-audio-threading)
2. [TRUE Bit-Perfect Data Flow](#true-bit-perfect-data-flow)
3. [Exclusive Mode (Hog Mode)](#exclusive-mode-hog-mode)
4. [Sample Rate Policy](#sample-rate-policy)
5. [Gapless Playback](#gapless-playback)
6. [Format Detection](#format-detection)
7. [Error Handling Philosophy](#error-handling-philosophy)

---

## Real-Time Audio Threading

### Render Callback Requirements

**Critical:** the AUHAL render callback runs on a real-time thread. If it misses its deadline, the output glitches.

**Rules:**
1. **No allocations**
2. **No locks**, not even short ones: a lock held by a preempted thread can block the audio thread for a whole time slice
3. **No I/O, no decoding, no logging**
4. **No Swift objects**: touching one can retain or release it, which can take a lock
5. **Deterministic**: copy memory and return

**Implementation:**
- `StreamDecoder` runs on its own thread. It reads and decodes with `ExtAudioFileRead` (and converts the rate there when the output forces it), and writes into a lock-free single-producer, single-consumer ring buffer (`CBitPerfectAtomics`, C11 atomics) sized for `AudioConstants.decodeAheadSeconds` (2 s).
- The render callback receives a `RenderContext` that holds only C pointers. It copies from the ring buffer to the output buffer and updates atomic counters (frames played, underruns, end of stream).
- If the ring runs short before the end, the callback outputs silence for the rest and counts an underrun; the engine logs the count when the track finishes.

**Location:** `Sources/BitPerfectCore/Renderer/AudioUnitRenderer.swift`, `StreamDecoder.swift`, `LockFree.swift`, `Sources/CBitPerfectAtomics/`

**Business Rule:** nothing but memory copies on the audio thread. Anything else goes on the decoder thread or the control queue.

---

## TRUE Bit-Perfect Data Flow

### Architecture: AudioUnit HAL + ExtAudioFileRead

The `AudioUnitRenderer` achieves bit-perfect playback by eliminating all conversion stages:

**Uncompressed PCM (WAV, AIFF):**
```
Audio File (16/24-bit PCM)
    ↓
ExtAudioFileRead (native format) ← Client format = File format
    ↓
Ring buffer → AudioUnit Input (native format)
    ↓
Hardware Output ← Physical format = File bit depth, device rate = File rate
```

**Compressed Lossless (FLAC, ALAC):**
```
FLAC/ALAC File (compressed)
    ↓
ExtAudioFileRead (decompresses to PCM) ← Client depth = real source depth
    ↓
Ring buffer → AudioUnit Input (native PCM)
    ↓
Hardware Output (native PCM)
```

### Critical Design Decisions

1. **Abandoned AVAudioFile**: it always converts to 32-bit float (`processingFormat`).
2. **Use ExtAudioFileRead directly**: zero-conversion path from file to AudioUnit. `ClientFormat` chooses the client format; for FLAC and ALAC it takes the real source depth from the file's format flags, because `mBitsPerChannel` is 0 for compressed formats and a 16-bit fallback truncated 24-bit files.
3. **Set the physical format**: the device's stream format is the virtual format apps hand to the HAL (usually 32-bit float). `PhysicalFormat` sets the physical format, which decides the bit depth on the wire.
4. **Exclusive mode (hog mode)**: prevents system mixing and processing.
5. **Report, don't assume**: `PlaybackStatus` compares the file, the stream and what the device reports after configuration, and lists every deviation.

**Location:** `Sources/BitPerfectCore/Renderer/`, `Sources/BitPerfectCore/Device/PhysicalFormat.swift`, `Sources/BitPerfectCore/Core/PlaybackStatus.swift`

---

## Exclusive Mode (Hog Mode)

### CoreAudio Hog Mode

**Decision:** Use `kAudioDevicePropertyHogMode` for bit-perfect playback.

**What is Hog Mode:**
- Exclusive access to audio device
- Prevents other applications from using the device
- Disables system mixing and processing
- Required for true bit-perfect output

**Implementation:**
```swift
// Set hog mode with current process ID
var pid = pid_t(getpid())
AudioObjectSetPropertyData(
    device.id,
    &propertyAddress,
    0, nil,
    UInt32(MemoryLayout<pid_t>.size),
    &pid
)
```

**Fallback:**
- If hog mode fails, playback continues in shared mode
- The playback status reports `.sharedMode`, so the track is not labelled bit-perfect

**Release:**
- Released on stop, at the end of the last track, when the engine is released, and after `exclusiveReleaseDelay` (60 s) paused. Resume takes it back.
- Holding hog mode makes macOS move the default output to another device. The engine therefore ignores default-output changes seen while it holds the device.

**Location:** `Sources/BitPerfectCore/Renderer/AudioUnitRenderer.swift`, `Sources/BitPerfectCore/Engine/BitPerfectEngine.swift`

**Business Rule:** Always attempt exclusive mode, but never fail playback if unavailable, and always say so.

---

## Sample Rate Policy

### Device Sample Rate Configuration

**Decision:** Play at the file's native rate. Convert only when the output forces it, and report it.

**Policy** (`RatePolicy`):
1. Native rate whenever the output accepts it, even when it could go higher
2. Never upsample by choice
3. Downsample only when the output or a configured limit forces it; prefer the same family (176.4 → 88.2 kHz, 192 → 96 kHz), else the highest accepted rate below the file's
4. If nothing at or below the file's rate is accepted, the lowest accepted rate (a forced upsample, reported as such)

**Limits applied first** (`DeviceCapabilityHelper`): compatible mode for digital outputs, a verified device profile, a limit learned in this session.

**Configuration:** `SampleRateManager` sets the nominal rate and waits on a property listener (`PropertyWait`) until the device reports it, with a timeout, instead of sleeping. The listener queue runs at the caller's quality of service, to avoid a priority inversion when the caller is the main thread.

**Conversion:** when forced, `ExtAudioFile` converts on the decoder thread at maximum converter quality, and the status reports `.resampled(from:to:)`.

**Location:** `Sources/BitPerfectCore/Device/RatePolicy.swift`, `DeviceCapabilityHelper.swift`, `SampleRateManager.swift`, `PropertyWait.swift`

**Business Rule:** never resample silently.

---

## Gapless Playback

### One Stream for Tracks of the Same Format

**Decision:** join tracks in the decoder, not by restarting the output.

**How:**
1. The app calls `setNextTrack(url:)` while a track plays.
2. If `ClientFormat.canFollow` says both read into the same samples (rate, bit depth, channel count, integer or float), the renderer opens the next file and queues it on the `StreamDecoder`.
3. When the current file ends, the decoder continues with the queued one in the same ring buffer, so its first frame follows the last frame of the current file. Frames are counted in one sequence; `joinFrame` records where the next file starts.
4. The engine sees the played-frame counter pass `joinFrame`, makes the next file current, and publishes `.gapless`.
5. If the formats differ, nothing is queued. When the current track ends, the engine starts the next one through the normal path (device reconfigured, a short silence) and publishes `.reconfigured`.

**Location:** `Sources/BitPerfectCore/Engine/BitPerfectEngine.swift`, `Sources/BitPerfectCore/Renderer/StreamDecoder.swift`

**Business Rule:** never resample or convert a track to make it join the previous one.

---

## Format Detection

### File Format Detection Strategy

**Decision:** detect by file extension; tell ALAC from AAC by the codec inside the `.m4a`.

**Supported Formats:**
- **FLAC:** `.flac`
- **ALAC:** `.m4a` whose codec is Apple Lossless (an `.m4a` with AAC is refused)
- **WAV:** `.wav`
- **AIFF:** `.aiff`, `.aif`

MP3 and AAC are recognised and refused: only lossless formats are supported.

**Decoder Selection:**
```swift
let format = detector.detectFormat(url: fileURL)
guard let decoder = detector.decoder(for: format) else {
    throw BitPerfectError.unsupportedFormat
}
```

The decoders read metadata; playback itself reads through `ExtAudioFile`.

**Location:** `Sources/BitPerfectCore/Decoder/FormatDetector.swift`

**Business Rule:** Always validate format before attempting decode. Skip unsupported files gracefully in playlists.

---

## Error Handling Philosophy

### Graceful Degradation

**Principle:** Never crash the application. Degrade functionality gracefully.

**Examples:**

1. **Exclusive Mode Unavailable:**
   - ✅ Continue in shared mode
   - ✅ Notify user via `isExclusiveMode` flag
   - ❌ Don't throw error

2. **Sample Rate Not Supported:**
   - ✅ Play at the rate the policy chooses
   - ✅ Report the conversion in the playback status
   - ❌ Don't block playback

3. **Invalid File in Playlist:**
   - ✅ Skip file with warning
   - ✅ Continue to next track
   - ❌ Don't stop entire playlist

4. **Buffer Underrun:**
   - ✅ Fill with silence
   - ✅ Count it, and log the count when the track ends
   - ❌ Don't crash

5. **Output Disconnected:**
   - ✅ Stop and release the output
   - ✅ Publish `deviceDisconnected(name:)`
   - ❌ Don't switch to another output by itself

**Error Types:**
- **Fatal:** Device not found, initialization failure
- **Recoverable:** Format unsupported, file not found
- **Warnings:** Sample rate mismatch, exclusive mode unavailable

**Location:** `Sources/BitPerfectCore/Core/BitPerfectError.swift`

**Business Rule:** Always prefer working playback over no playback, and always tell the user when it is not perfect.

---

## Playlist Management

### PlaylistManager State

**Decision:** Separate current track index from queue to support repeat modes.

**State Management:**
```swift
private var playbackQueue: [Track]        // Current queue order
private var originalQueue: [Track]        // Original order (for shuffle)
private var currentTrackIndex: Int        // Current position
```

**Repeat Modes:**
- **Off:** Linear playback, stop at end
- **One:** Repeat current track indefinitely
- **All:** Loop entire playlist

**Shuffle:**
- Randomize queue but preserve current track
- Store original order for restoration
- Current track stays at index 0 during shuffle

**Location:** `Sources/BitPerfectCore/Playlist/PlaylistManager.swift`

**Business Rule:** Current track must never change during shuffle toggle. User expects current song to continue.

---

## Performance Targets

### Benchmarks

These are targets; they have not been measured yet.

**Render Callback:**
- Total time: < 1ms (target)
- No locks, allocations or I/O (enforced by design)

**Memory:**
- Ring buffer: 2 s of audio in the client format (a few MB at 192 kHz)
- Per-track metadata: < 1 KB
- Total overhead: < 10 MB

**CPU:**
- Idle: < 1%
- Playback: < 5%
- Format detection: < 100ms per file

---

## Testing Guidelines

### Critical Test Scenarios

1. **Edge Cases:**
   - Empty playlist
   - Single track playlist
   - Invalid file paths
   - Unsupported formats

2. **Format Mixing:**
   - FLAC + WAV in same playlist
   - Different sample rates
   - Different bit depths

3. **Long Running:**
   - 1+ hour continuous playback
   - Memory leak detection
   - CPU stability

4. **Stress Tests:**
   - 100+ track playlist
   - Rapid skip forward/backward
   - Shuffle toggle during playback

**Location:** `TESTING.md`, `docs/internal/PRODUCTION_TESTING.md`

---

## Future Considerations

### Planned Enhancements

1. **Crossfade Support:**
   - Overlap last N seconds of track with first N seconds of next
   - Requires dual-buffer rendering
   - Optional feature (disabled for bit-perfect)

2. **Playlist Persistence:**
   - Save/load playlists to disk
   - JSON or plist format
   - Include playback position

3. **Advanced Monitoring:**
   - Buffer fill level
   - CPU usage per component
   - Memory allocation tracking

4. **Performance Profiling:**
   - Instruments integration
   - Real-time metrics
   - Bottleneck identification

---

## Common Pitfalls

### Things to Avoid

1. ❌ **Allocating in the render callback:** Will cause glitches
2. ❌ **Any lock in the render callback:** Will cause underruns
3. ❌ **Blocking I/O or decoding in the render callback:** Will stall playback
4. ❌ **Touching Swift objects in the render callback:** Retain/release can lock
5. ❌ **Sleeping to wait for a device:** Wait on a property listener instead
6. ❌ **Logging from the render callback:** `os_log` can block
7. ❌ **Ignoring format mismatches:** Will cause artifacts; report them in the status
8. ❌ **Failing on warnings:** Reduces usability

---

## Contact & Maintenance

**Last Updated:** December 2026  
**Maintainer:** Mario Alberto Arce  
**Version:** 0.5.0

For questions about design decisions, consult this document first.
For implementation details, see inline code documentation.
For testing procedures, see `TESTING.md` and `PRODUCTION_TESTING.md`.
