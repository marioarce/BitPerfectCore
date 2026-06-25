# Changelog

All notable changes to BitPerfectCore will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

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

**Project Status:** Active Development (Core Features Complete)  
**Next Milestone:** Production testing and optimization  
**Target v1.0 Release:** Q4 2026
