# BitPerfectCore

**Bit-perfect audio playback engine for macOS**

BitPerfectCore is a Swift package for bit-perfect audio playback on macOS through Core Audio. It plays lossless files at their native sample rate and bit depth, in exclusive mode, with no processing, and it reports honestly whenever the output forces a change.

## Features

- 🎯 **Bit-perfect playback** through Core Audio's AUHAL output unit: the device is set to the file's sample rate and bit depth, so the samples reach the DAC unchanged
- 🔧 **Exclusive (hog) mode**, so the system mixer and other apps stay out of the path
- 📊 **Honest playback status**: every difference between the file and the output (a forced downsample, a reduced bit depth, the built-in output, shared mode) is reported, never hidden
- 📐 **Sample rate policy**: the file's native rate whenever the output accepts it; never upsampled by choice; downsampled only when the output forces it, within the same rate family when possible (192 → 96 kHz, 176.4 → 88.2 kHz)
- 🎵 **Lossless formats**: FLAC, ALAC, WAV, AIFF, at their real bit depth (a 24-bit FLAC plays as 24-bit)
- 🎼 **Gapless playback** between tracks of the same format; a change of format reconfigures the output between the tracks, with a short silence
- ⚡ **Real-time safe**: a decoder thread fills a lock-free ring buffer, and the audio callback only copies memory
- 🔌 **Device lifecycle**: the output is released after a long pause and on stop, and a DAC that is unplugged or switched off stops playback cleanly
- 📋 **Playlist queue** with next/previous, repeat and shuffle (in memory; the app decides what plays next)
- 🛠️ **BitPerfectCLI** for testing on real hardware

## Philosophy

BitPerfectCore is built on the principle that **audio playback should be transparent**, and honest when it cannot be. The goal is to reproduce the recording exactly as stored, and to say so plainly when the hardware forces a change.

**Core principles:**
- Bit-perfect reproduction (what goes in = what comes out)
- Direct hardware access (bypass system audio processing)
- Native sample rate; conversion only when the output forces it, and then reported
- Nothing on the audio thread but copying memory

## Status

🚧 **Active development.** The engine plays single files and gapless sequences, bit-perfect where the output allows it, on macOS 10.15 and later.

Verified so far with the unit tests (`swift test`) and by hand on a MacBook Pro 14" 2024 with its built-in output. A test session with a USB DAC, an optical output and a MacBook Pro mid 2012 on macOS 10.15.8 is planned.

See [ROADMAP.md](ROADMAP.md) for what comes next and [CHANGELOG.md](CHANGELOG.md) for the history.

## Part of the Perfecta Ecosystem

BitPerfectCore is the audio engine that powers the Perfecta music player:

- **[Perfecta](https://github.com/marioarce/Perfecta)** - The music player for macOS
- **BitPerfectCore** - The audio engine (this repo)
- **RoomTone** - The visual companion app

**Tagline:** "Play me perfect"

## Technical Overview

**Key components** (see [ARCHITECTURE.md](ARCHITECTURE.md)):
- **BitPerfectEngine** - The public entry point: play, next track, pause, seek, stop, and publishers for state, status, track changes and errors
- **AudioUnitRenderer** - Configures the device and the AUHAL output unit and evaluates the playback status
- **StreamDecoder** - Decoder thread that fills the lock-free ring buffer
- **RatePolicy** - The sample rate policy, as one testable function
- **AudioDeviceManager** - Device enumeration, default devices and device changes
- **PlaybackStatus** - What is really playing, and every deviation from the file

## Requirements

- macOS 10.15 (Catalina) or later, Intel or Apple Silicon
- Swift 5.9 or later
- To build for macOS 10.15: Xcode 26.2. Later Xcode versions no longer accept a deployment target below macOS 12.

## Installation

### Swift Package Manager

The latest tag, `v0.4.0`, predates the playback fixes described here. Until the next release, depend on the `development` branch:

```swift
dependencies: [
    .package(url: "https://github.com/marioarce/BitPerfectCore.git", branch: "development")
]
```

## Usage

### As a Library

```swift
import BitPerfectCore
import Combine

let engine = BitPerfectEngine()          // call it on the main queue
var subscriptions = Set<AnyCancellable>()

// Optional: choose the device. Without it, the default output is used.
// try engine.configure(device: someDevice)

engine.playbackStatusPublisher
    .compactMap { $0 }
    .sink { status in
        print(status.summary)            // "Exclusive mode enabled (bit-perfect)"
    }
    .store(in: &subscriptions)

engine.trackChangePublisher
    .sink { change in print("Now playing \(change.url.lastPathComponent): \(change.transition)") }
    .store(in: &subscriptions)

engine.play(url: firstTrackURL) { error in
    if let error = error { print("Cannot play: \(error)") }
}

// The track to follow: gapless when it has the same format
try engine.setNextTrack(url: secondTrackURL)
```

### Command-Line Testing Tool

```bash
swift run BitPerfectCLI devices                     # list devices
swift run BitPerfectCLI info "Built-in Output"      # one device
swift run BitPerfectCLI test-samplerate 96000       # set the default output's rate
swift run BitPerfectCLI play track.flac             # play one file and show its status
swift run BitPerfectCLI playlist a.flac b.flac      # play in order, gapless when the format matches
swift run BitPerfectCLI default                     # default output
```

See [CLI_USAGE.md](CLI_USAGE.md) for complete documentation.

## Documentation

- [ARCHITECTURE.md](ARCHITECTURE.md) - How the engine plays a file
- [CLI_USAGE.md](CLI_USAGE.md) - The command-line tool
- [TESTING.md](TESTING.md) - Unit tests and hardware testing
- [ROADMAP.md](ROADMAP.md) - Development roadmap and milestones
- [CONTRIBUTING.md](CONTRIBUTING.md) - Contribution guidelines

## License

MIT License - see [LICENSE](LICENSE) file for details

## Author

**Mario Alberto Arce** - Costa Rica 🇨🇷

## Acknowledgments

Built with passion for music and audio fidelity. Part of the journey to create the perfect music listening experience on macOS.
