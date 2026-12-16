# Changelog

All notable changes to BitPerfectCore will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Perfecta Labs identifiers (December 2026)

#### Changed
- The unified log subsystem is `com.perfecta-labs.bitperfectcore` (was `com.bitperfect.core`), and the saved playback settings use the key `com.perfecta-labs.bitperfectcore.playbackSettings`. Settings saved under the old key are not read again

### Less energy while playing (December 2026)

On the 2012 Mac, macOS listed Perfecta under "Using Significant Energy": about 110 wake-ups a second while playing, most of them the decoder's.

#### Changed
- The decoder thread fills its buffer up, then sleeps until the output has played it down to half (`StreamDecoder.refillBelow`, at most `longestSleep` = 0.5 s at a time), instead of waking every 10 ms to decode the few milliseconds just played. About 100 wake-ups a second become a few, and the buffer always holds at least half its length
- The channel levels are measured with a tight loop for 16 and 32-bit integer and 32-bit float samples, instead of one sample at a time (about 8 times faster, the same levels). Other layouts are read as before

### Choosing the output (December 2026)

#### Added
- `BitPerfectEngine.setPreferredOutput(uid:)`: tracks play on the chosen output while it is there and on the default output while it is gone (a DAC switched off). When it comes back, a paused track lets go of the output it holds so Play continues on the chosen one; a playing track is never interrupted for it. Choosing an output while a track plays moves it there from the same position
- `OutputListMonitor`: calls back when outputs come and go or the default output changes

#### Fixed
- A device is listed as an output only when it has output channels (the built-in microphone was listed as one), and the stream configuration is read into a block of the size the device reports

### When the audio service stops answering (December 2026)

On the 2012 Mac (macOS 10.15.8) with a Cambridge Audio CXA81 over USB, coreaudiod deadlocked: the DAC dropped out during a format change, and the request for exclusive mode that followed never got an answer. Every app that played sound then froze.

#### Changed
- Exclusive mode is taken before the device's rate or format changes (`AudioUnitRenderer.takeExclusiveMode(of:)`, called by the engine first), so no other app's audio runs on the device while it changes
- The nominal rate, the stream format and the physical format are only set when they differ from what the device has; the format a device gave for a request (32 bits for a 24-bit request on the CXA81) counts as a match next time
- After a change, the next call waits until the device has reported no change for 150 ms (at most 1.5 s), instead of arriving during the dropout

#### Added
- `BitPerfectError.deviceNotResponding(name:step:)` ("Output not responding: <device>"): taking exclusive mode, setting the rate or format, and preparing or starting the output throw it when coreaudiod did not answer (a Mach messaging error such as 0x10004003, or the service not running), instead of going on in shared mode and waiting again on every next call. The output is then let go without more Core Audio calls
- `HALStatus.isNoAnswer(_:)` tells such a status from a refusal
- `AudioSystemProbe.answers(within:)`: asks coreaudiod a question on a thread of its own and never blocks the caller longer than asked; while one question still waits, no other is asked
- `BitPerfectEngine.outputDeviceName`, readable from any thread, so an app can name the output while the engine's queue still waits on it

### Channel levels (December 2026)

#### Added
- `BitPerfectEngine.isChannelMeteringEnabled` (off by default) and `channelLevels()`: the left and right RMS levels (0...1) of what is playing now, for a level display. The decoder thread measures each ~20 ms block as it decodes and stores it by stream frame in a lock-free table (`bp_levels.h`); `channelLevels()` looks up the frame the output is playing, so the levels match what is heard although the decoder reads 2 s ahead. The render callback does nothing more. Off, nothing is measured. Formats it cannot read give no levels and play as before

### Stabilization (December 2026)

An audit found that several earlier claims did not hold: the first gapless engine stopped the device between tracks, the render callback read and decoded the file and took a lock, 24-bit FLAC and ALAC files could be read as 16-bit, the engine could resample silently, and every playback was logged as bit-perfect. These changes fix that.

#### Added
- **PlaybackStatus**: the file, stream and device formats, exclusive or not, and every deviation (resampled, bit depth reduced or padded, unknown source depth, shared mode, built-in output, fallback, device volume, mute), with `isBitPerfect`, `summary` and `notes`
- `BitPerfectEngine.playbackStatus` and `playbackStatusPublisher`
- **RatePolicy**: native rate whenever the output accepts it, never upsample by choice, downsample only when forced and within the same family when possible (176.4 → 88.2 kHz, 192 → 96 kHz)
- **StreamDecoder**: a decoder thread that fills a lock-free ring buffer (C11 atomics in `CBitPerfectAtomics`); the render callback only copies memory
- **Gapless playback**: `BitPerfectEngine.setNextTrack(url:)` and `trackChangePublisher` (`.started`, `.gapless`, `.reconfigured`). Tracks of the same format play in one stream; a change of format reconfigures the output between the tracks
- **PhysicalFormat**: the stream's physical format is set to the source depth, so the DAC receives it
- **DeviceMonitor**: the playing device is watched; a removed or switched-off device stops playback with `BitPerfectError.deviceDisconnected(name:)`
- The output is released after `exclusiveReleaseDelay` (60 s) paused and taken back on resume
- The end of a track is reported (`.finished`); `resume()` then plays it again
- Device volume and mute are reported as notes
- Test harness: synthetic WAV, AIFF, FLAC and ALAC files compared sample by sample with the read path; tests for the rate policy, formats, ring buffer, decoder, gapless joins, status and lifecycle
- CLI: `playlist` plays through the engine, gapless when formats match; `play` shows the real status

#### Changed
- FLAC and ALAC are read at their real source bit depth; compressed files of unknown depth are read as 32-bit, never 16-bit
- Every track starts through one path; fallbacks go through the rate policy instead of a fixed 48 kHz, at the highest converter quality, and are reported
- Device changes are awaited through property listeners instead of sleeps, at the caller's priority
- Sample rates are compared with a tolerance
- Built-in and virtual outputs are no longer listed as bit-perfect capable

#### Removed (breaking)
- `GaplessEngine`: replaced by `BitPerfectEngine.setNextTrack(url:)`
- `AudioRenderer` (IOProc renderer), `BufferManager` and the `AudioBuffer` class

#### Fixed
- Seeking while the stream is resampled lands on the right position
- The prefill after a seek is decoded before the output starts again
- A missing default output is reported instead of an unknown device

### Public Release Preparation (June 2026)

#### Added
- **AudioConstants** enum centralizing all magic numbers and domain-specific constants
- **Log** enum with structured `os_log` logging (subsystem: `com.bitperfect.core`; `os.Logger` needs macOS 11)
- Module-level documentation in `BitPerfectCore.swift` with usage examples
- `BitPerfectCore.version` constant

#### Changed
- Replaced all `print()` statements with categorized `Log` calls
- Extracted hard-coded values into `AudioConstants` across all source files
- Moved `import AVFoundation` from bottom of `SampleRateManager.swift` to top

#### Removed
- Debug logging from real-time audio callbacks (AudioRenderer IOProc)
  to prevent audio glitches from blocking I/O on the real-time thread
- Debug counter variables (`callbackCount`, `enqueueCount`) from AudioRenderer
- Empty `Utils/` directory

### Phase 5: Production Hardening (January 2026)

#### Added
- **AudioUnitRenderer** for TRUE bit-perfect playback via AUHAL + ExtAudioFile
- **DeviceCapabilityTester** with interactive test-tone workflow for S/PDIF devices
- **DeviceCapabilityHelper** with priority-based sample rate resolution
- **DeviceProfile** Core Data entity for persistent device capability storage
- **DeviceProfileManager** with CRUD operations and legacy cache migration
- **PlaybackSettings** with compatible mode for S/PDIF digital output
- Automatic format rejection detection and fallback to lower sample rates
- Hardware format verification after device configuration
- `PlaylistManager.peekNext()` for correct next-track preloading

#### Fixed
- Preload logic bug: `preloadNextTrack()` was loading current track instead of next
- Dynamic buffer timing replacing fixed 50ms sleep (adapts to sample rate)
- Buffer cleanup between track transitions to prevent audio bleed
- `isPreloadingNext` flag not reset on stop

### Phase 4: Gapless Playback & Playlist Management (January 2026)

#### Added
- **Track** structure with metadata integration
- **Playlist** structure with track collection management
- **PlaylistManager** with comprehensive queue control
- **GaplessEngine** with automatic track transitions
- Repeat modes: Off, One (repeat current), All (loop playlist)
- Shuffle mode with original order restoration
- Track navigation: next, previous, jump to index
- Queue manipulation: add, insert next, remove
- Combine publishers for reactive state management
- CLI `playlist` command for multi-file playback
- Next track preloading for seamless transitions

### Phase 3: Format Support (January 2026)

#### Added
- **FormatDecoder** protocol for pluggable decoder architecture
- **FormatDetector** for automatic format detection
- **AudioMetadata** structure with comprehensive metadata
- **PCMDecoder** for WAV/AIFF formats
- **FLACDecoder** with metadata extraction
- **ALACDecoder** with metadata extraction
- Format validation (lossless only)
- Metadata extraction: title, artist, album, year, artwork
- CLI format detection and display
- Bit depth detection for all formats

#### Fixed
- FLAC bit depth now correctly detected (was showing 0-bit)
- Format detection for M4A files (ALAC vs AAC differentiation)

### Phase 2: Bit-Perfect Engine (January 2026)

#### Added
- **AudioBuffer** with safe memory management
- **BufferManager** with thread-safe buffer pooling
- **AudioRenderer** enhanced with exclusive mode (hog mode)
- IOProc callback for real-time audio rendering
- **BitPerfectEngine** orchestrator for playback control
- Exclusive mode support with automatic fallback
- Lock-free audio thread for real-time performance
- Async/await playback API
- Playback state management with Combine publishers
- CLI `play` command for single file playback

#### Fixed
- Bus error crash in AudioBuffer memory management
- Sample rate handling for devices with limitations

### Phase 1: Core Audio Foundation (January 2026)

#### Added
- **BitPerfectError** enum with comprehensive error handling
- **AudioDevice** model representing audio hardware
- **AudioDeviceManager** for device enumeration and management
- **SampleRateManager** for sample rate detection and matching
- **AudioRenderer** for basic audio output
- CLI test utility with commands: devices, info, test-samplerate, default
- Unit tests for all core components
- macOS 10.15+ support (Catalina and later)

#### Changed
- Minimum macOS version from 13.0 to 10.15

---

## [0.4.0] - 2026-01-16

### Summary
Complete implementation of Phases 1-4, establishing the foundation for bit-perfect audio playback with gapless playlist support.

**Highlights:**
- ✅ Bit-perfect audio engine with exclusive mode
- ✅ Multi-format support (FLAC, ALAC, WAV, AIFF)
- ✅ Gapless playback architecture
- ✅ Comprehensive playlist management
- ✅ Real-world tested with Pink Floyd tracks

---

**Project Status:** Active Development (v0.5.0)  
**Next Milestone:** Hardware test session (USB DAC, optical, macOS 10.15.8)  
**Target v1.0 Release:** Q4 2026
