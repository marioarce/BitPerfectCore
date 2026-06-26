# Developer Notes - BitPerfectCore

This document contains critical design decisions, business rules, and technical notes for future developers working on BitPerfectCore.

## Table of Contents
1. [Memory Management](#memory-management)
2. [Real-Time Audio Threading](#real-time-audio-threading)
3. [Buffer Management Strategy](#buffer-management-strategy)
4. [Exclusive Mode (Hog Mode)](#exclusive-mode-hog-mode)
5. [Sample Rate Matching](#sample-rate-matching)
6. [Gapless Playback](#gapless-playback)
7. [Format Detection](#format-detection)
8. [Error Handling Philosophy](#error-handling-philosophy)

---

## Memory Management

### AudioBuffer: AVAudioPCMBuffer Wrapper

**Decision:** Use `AVAudioPCMBuffer` internally instead of manual `AudioBufferList` management.

**Rationale:**
- Initial implementation used manual `UnsafeMutableRawPointer` allocation
- Encountered bus errors and memory corruption issues
- `AVAudioPCMBuffer` provides automatic memory management and safety

**Trade-offs:**
- ✅ Safer: Automatic allocation/deallocation
- ✅ Stable: No memory corruption
- ✅ Integrated: Works seamlessly with AVFoundation
- ❌ Overhead: Slightly higher memory usage (~5-10%)

**Location:** `Sources/BitPerfectCore/Core/AudioBuffer.swift`

**Business Rule:** Never allocate buffers in the real-time audio thread. All buffers must be pre-allocated in the BufferManager pool.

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
AudioUnit Input (native format) ← Stream format = File format
    ↓
Hardware Output (native format) ← Device format = File format
```

**Compressed Lossless (FLAC, ALAC):**
```
FLAC/ALAC File (compressed)
    ↓
ExtAudioFileRead (decompresses to PCM) ← Original PCM specs preserved
    ↓
AudioUnit Input (native PCM)
    ↓
Hardware Output (native PCM)
```

### Critical Design Decisions

1. **Abandoned AVAudioFile** — always converts to 32-bit float (`processingFormat`)
2. **Abandoned CoreAudio HAL IOProc for single-track** — incompatible with AVAudioFile's buffer management
3. **Use ExtAudioFileRead directly** — zero-conversion path from file to AudioUnit
4. **Exclusive mode (hog mode)** — prevents system mixing and processing

**Location:** `Sources/BitPerfectCore/Renderer/AudioUnitRenderer.swift`

---

## Real-Time Audio Threading

### IOProc Callback Requirements

**Critical:** The IOProc callback runs on a real-time thread with strict timing requirements.

**Rules:**
1. **No Allocations:** Never allocate memory in IOProc
2. **No Locks (if possible):** Minimize lock contention (< 1μs)
3. **No Blocking:** Never block or wait
4. **Deterministic:** All operations must be O(1)
5. **No Exceptions:** Never throw or catch exceptions

**Implementation:**
```swift
// IOProc callback in AudioRenderer
private func renderCallback(
    outputData: UnsafeMutablePointer<AudioBufferList>?,
    outputTime: UnsafePointer<AudioTimeStamp>?
) -> OSStatus {
    // 1. Dequeue buffer (O(1), lock-protected)
    // 2. Copy data to output (memcpy)
    // 3. Release buffer (O(1), lock-protected)
    // 4. Return immediately
}
```

**Location:** `Sources/BitPerfectCore/Renderer/AudioRenderer.swift`

**Business Rule:** If IOProc takes > 10ms, audio glitches (buffer underruns) will occur. Target: < 1ms per callback.

---

## Buffer Management Strategy

### Buffer Pool Pattern

**Decision:** Pre-allocate all buffers at initialization, never during playback.

**Design:**
- **Pool Size:** Default 8 buffers
- **Buffer Size:** 0.1 seconds of audio (sample rate dependent)
- **Total Buffering:** ~800ms at 44.1kHz
- **Queue Type:** FIFO (First In, First Out)

**Calculation:**
```
bufferDuration = bufferSize / sampleRate
totalBuffering = bufferDuration * poolSize

Example (44.1kHz):
bufferDuration = 4410 frames / 44100 Hz = 0.1s
totalBuffering = 0.1s * 8 = 0.8s
```

**Thread Safety:**
- `NSLock` chosen over `DispatchQueue` for lower overhead
- Lock held for minimal time (< 1μs typical)
- Two threads: Feeder thread (enqueue) and IOProc thread (dequeue)

**Location:** `Sources/BitPerfectCore/Core/BufferManager.swift`

**Business Rule:** Pool size must provide at least 500ms of buffering to prevent underruns during CPU spikes.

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
- If hog mode fails (`kAudioHardwareIllegalOperationError`), continue in shared mode
- User is notified via `isExclusiveMode` property
- Playback still works, but not bit-perfect

**Location:** `Sources/BitPerfectCore/Renderer/AudioRenderer.swift`

**Business Rule:** Always attempt exclusive mode, but never fail playback if unavailable. Graceful degradation is preferred.

---

## Sample Rate Matching

### Device Sample Rate Configuration

**Decision:** Match device sample rate to file sample rate for bit-perfect playback.

**Why:**
- Sample rate conversion introduces artifacts
- Bit-perfect requires no processing
- Device must output at file's native rate

**Implementation Strategy:**
```swift
// 1. Get file sample rate
let fileSampleRate = 44100.0

// 2. Check if device supports it
if device.supports(sampleRate: fileSampleRate) {
    // 3. Configure device
    try sampleRateManager.setDeviceSampleRate(device, to: fileSampleRate)
}
```

**Lenient Matching:**
- If device can't change rate, warn but continue
- Some devices (e.g., USB DACs) have fixed rates
- Better to play with conversion than fail completely

**Location:** `Sources/BitPerfectCore/Device/SampleRateManager.swift`

**Business Rule:** Sample rate matching is best-effort. Warn user if mismatch occurs, but don't block playback.

---

## Gapless Playback

### Buffer Timing Strategy

**Decision:** Dynamic sleep calculation based on sample rate and buffer size.

**Problem:**
- Fixed sleep (50ms) doesn't adapt to different sample rates
- Too short = CPU waste, too long = buffer starvation

**Solution:**
```swift
// Calculate sleep time as 80% of buffer duration
let bufferDuration = Double(bufferSize) / sampleRate
let sleepTime = bufferDuration * 0.8 * 1_000_000_000 // nanoseconds
try await Task.sleep(nanoseconds: UInt64(sleepTime))
```

**Why 80%:**
- Provides 20% safety margin
- Prevents buffer underruns
- Allows for CPU scheduling jitter

**Track Transitions:**
1. Detect current track finished (`currentFrame >= file.length`)
2. Clear buffers to prevent bleed
3. Load next track
4. Continue playback seamlessly

**Location:** `Sources/BitPerfectCore/Engine/GaplessEngine.swift`

**Business Rule:** Buffer timing must adapt to sample rate. Never use fixed sleep durations in audio code.

---

## Format Detection

### File Format Detection Strategy

**Decision:** Magic number detection + file extension fallback.

**Supported Formats:**
- **FLAC:** Magic bytes `fLaC` at offset 0
- **ALAC:** M4A container with `alac` codec
- **WAV:** RIFF header with `WAVE` format
- **AIFF:** FORM header with `AIFF` type

**Detection Order:**
1. Check magic bytes (most reliable)
2. Check file extension (fallback)
3. Return `.unknown` if neither matches

**Decoder Selection:**
```swift
let format = detector.detectFormat(url: fileURL)
guard let decoder = detector.decoder(for: format) else {
    throw BitPerfectError.unsupportedFormat
}
```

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

2. **Sample Rate Mismatch:**
   - ✅ Warn user
   - ✅ Continue playback (with conversion)
   - ❌ Don't block playback

3. **Invalid File in Playlist:**
   - ✅ Skip file with warning
   - ✅ Continue to next track
   - ❌ Don't stop entire playlist

4. **Buffer Underrun:**
   - ✅ Fill with silence
   - ✅ Log warning
   - ❌ Don't crash

**Error Types:**
- **Fatal:** Device not found, initialization failure
- **Recoverable:** Format unsupported, file not found
- **Warnings:** Sample rate mismatch, exclusive mode unavailable

**Location:** `Sources/BitPerfectCore/Core/BitPerfectError.swift`

**Business Rule:** User experience > technical purity. Always prefer working playback over perfect playback.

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

**Buffer Operations:**
- Enqueue: < 1μs
- Dequeue: < 1μs
- Lock contention: < 1μs

**IOProc Callback:**
- Total time: < 1ms (target)
- Maximum: < 10ms (hard limit)

**Memory:**
- Buffer pool: ~2-4 MB (8 buffers × 0.1s × 44.1kHz × 16-bit × 2ch)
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

**Location:** `TESTING.md`, `PRODUCTION_TESTING.md`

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

1. ❌ **Allocating in IOProc:** Will cause glitches
2. ❌ **Long locks:** Will cause underruns
3. ❌ **Blocking I/O:** Will stall playback
4. ❌ **Throwing in callbacks:** Will crash
5. ❌ **Fixed sleep times:** Won't adapt to sample rates
6. ❌ **Manual memory management:** Risk of corruption
7. ❌ **Ignoring format mismatches:** Will cause artifacts
8. ❌ **Failing on warnings:** Reduces usability

---

## Contact & Maintenance

**Last Updated:** January 17, 2026  
**Maintainer:** BitPerfectCore Team  
**Version:** 0.4.0 (Phase 4 Complete)

For questions about design decisions, consult this document first.
For implementation details, see inline code documentation.
For testing procedures, see `TESTING.md` and `PRODUCTION_TESTING.md`.
