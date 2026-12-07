# BitPerfectCore Roadmap

This document outlines the development roadmap for BitPerfectCore, the bit-perfect audio playback engine for macOS.

## Project Vision

Create a robust, professional-grade audio engine that provides true bit-perfect playback on macOS, serving as the foundation for the Perfecta music player and potentially other audiophile applications.

## Development Phases

### Phase 0: Foundation
**Status:** ✅ Complete  
**Timeline:** January 2026

- ✅ Repository setup and initial documentation
- ✅ Swift Package structure (library and `BitPerfectCLI`)
- ✅ Core API design

---

### Phase 1: Core Audio Foundation
**Status:** ✅ Complete  
**Timeline:** January 2026

- ✅ `AudioDeviceManager` - Enumerate and select audio devices
- ✅ `AudioDevice` - Represent audio hardware and its rates and depths
- ✅ `SampleRateManager` - Read and set the device sample rate
- ✅ Unit tests for core components

---

### Phase 2: Bit-Perfect Engine
**Status:** ✅ Complete  
**Timeline:** January 2026

- ✅ `BitPerfectEngine` - Core playback engine
- ✅ `AudioUnitRenderer` - AUHAL output unit, files read with `ExtAudioFile` in their own format
- ✅ Exclusive device access (hog mode)
- ⏳ Bit-perfect output verified at the DAC (loopback). The read path is verified sample by sample in the unit tests since the stabilization work.

---

### Phase 3: Format Support
**Status:** ✅ Complete for the lossless PCM formats  
**Timeline:** January 2026

- ✅ WAV, AIFF
- ✅ FLAC, ALAC, at their real bit depth (since the stabilization work; before, 24-bit files could be read as 16-bit)
- ✅ Format detection and metadata
- 📋 Later, if ever: DSD (DSF, DFF), APE, WavPack

---

### Phase 4: Gapless Playback & Playlist Management
**Status:** ✅ Complete  
**Timeline:** January 2026 (playlist), December 2026 (gapless)

- ✅ `Track`, `Playlist`, `PlaylistManager` - Queue control with repeat and shuffle (in memory)
- ✅ CLI `playlist` command
- ✅ Gapless playback. The first `GaplessEngine` stopped and restarted the device between tracks, so it was not gapless; it was replaced in December 2026 by `setNextTrack(url:)`, which joins tracks of the same format in one stream and reconfigures the output between tracks of different formats.

---

### Phase 5: Production Hardening
**Status:** ✅ Complete  
**Timeline:** January 2026

- ✅ `DeviceCapabilityTester` - Test-tone check of the rates a digital output really accepts
- ✅ `DeviceProfile`, `DeviceProfileManager` - Stored device capabilities
- ✅ `PlaybackSettings` - Compatible mode for S/PDIF outputs
- ✅ `Log` - `os_log` categories, no logging from the audio thread

---

### Stabilization
**Status:** ✅ Complete (hardware verification pending)  
**Timeline:** December 2026

An audit of the engine found that several earlier claims did not hold (gapless, lock-free rendering, no resampling, 24-bit FLAC and ALAC). These pull requests fixed them:

- ✅ Test harness with synthetic WAV, AIFF, FLAC and ALAC files compared sample by sample (#16)
- ✅ Honest playback status: `PlaybackStatus` and its deviations drive every label (#18)
- ✅ Sample rate policy: native rate, never upsample by choice, same-family downsampling only when forced (#19)
- ✅ Real bit depth for FLAC and ALAC, physical stream format, device volume as a note (#20)
- ✅ Real-time safety: decoder thread and lock-free ring buffer (#21)
- ✅ Playback lifecycle: end of track, device removed, default output changes, output released after a long pause (#22)
- ✅ Gapless playback, clean switch on a format change (#23)
- ✅ Property waits without a priority inversion (#24)
- ⏳ Hardware session: USB DAC, optical output, MacBook Pro mid 2012 on macOS 10.15.8

---

### Phase 6: Advanced Features
**Status:** 📋 Planned

- Bit-perfect validation tools (loopback capture compared with the file)
- Real-time monitoring and diagnostics
- Performance profiling (latency, CPU)

---

### Phase 7: Integration & Polish
**Status:** 🚧 In progress (Perfecta uses the engine today)

- Public API finalization (v1.0)
- Integration guide and examples
- Complete API documentation

---

### Phase 8: Community & Ecosystem
**Status:** 📋 Planned

- Open source community building
- Third-party integrations
- Extended device support

---

## Technical Milestones

### Milestone 1: First Audio Output ✅
- ✅ Core Audio integration
- ✅ Play a WAV file to the default device

### Milestone 2: Bit-Perfect Verification (in progress)
- ✅ Exclusive mode
- ✅ Native sample rate and real bit depth
- ✅ Read path verified in unit tests
- ⏳ Output verified at the DAC (loopback)

### Milestone 3: Multi-Format Support ✅
- ✅ FLAC, ALAC, AIFF, WAV
- ✅ Gapless playback between tracks of the same format
- ✅ Metadata extraction

### Milestone 4: Production Ready (in progress)
- ✅ Core features implemented
- ✅ Unit tests for the read path, rate policy, formats, ring buffer, gapless joins and lifecycle
- ⏳ Hardware test session
- ⏳ Performance measurements

### Milestone 5: v1.0 Release
- Stable API
- Integrated with Perfecta
- Community ready
- Production quality

---

## Success Criteria

✅ marks the criteria met today.

**Technical:**
- ✅ Support for the major lossless formats
- ✅ Exclusive mode audio access
- ✅ Gapless playback
- ✅ Nothing but memory copies on the audio thread
- True bit-perfect audio output (verified via loopback)
- < 10ms latency
- Minimal CPU usage (< 5% on modern Macs)

**Quality:**
- 90%+ test coverage
- Zero audio dropouts or glitches
- Stable API (semantic versioning)
- ✅ Documentation that matches the code

**Community:**
- ✅ Active development
- ✅ Clear contribution guidelines
- Responsive to issues
- Growing user base

---

## Research & Investigation

**Ongoing research topics:**
- DSD native playback optimization
- Multi-channel audio support (5.1, 7.1)
- High sample rate support (384kHz+)
- MQA decoding (if feasible)
- Room correction integration
- Network audio streaming (future)

---

## Dependencies & Requirements

**Core Dependencies:**
- Swift 5.9+
- macOS 10.15+ (Catalina)
- CoreAudio framework
- AVFoundation framework

**Optional Dependencies:**
- Third-party decoders (FLAC, etc.)
- Audio analysis libraries
- Testing frameworks

---

## Release Strategy

**Development Releases:**
- Alpha releases: Monthly during Phase 1-2
- Beta releases: Bi-weekly during Phase 3-4
- Release candidates: Weekly during Phase 5

**Versioning:**
- Semantic versioning (MAJOR.MINOR.PATCH)
- Pre-release tags (alpha, beta, rc)
- Git tags for all releases

**Channels:**
- GitHub releases
- Swift Package Manager
- Documentation site (future)

---

## Notes

- This roadmap is subject to change based on development progress and community feedback
- Timelines are estimates and may shift based on complexity and resources
- Features may be added, removed, or reprioritized as needed
- Focus is on quality over speed - no rushed releases

**Last Updated:** December 2026  
**Status:** Active Development (v0.5.0)  
**Target v1.0 Release:** Q4 2026
