# Frequently Asked Questions (FAQ)

## General Questions

### What is BitPerfectCore?

BitPerfectCore is a Swift framework for macOS that provides true bit-perfect audio playback. It's designed for audiophiles and developers who need pristine audio reproduction without any processing or modification.

### Why bit-perfect playback?

Bit-perfect playback ensures that the samples reaching your DAC are exactly the ones in the file. No resampling, no processing, no coloration - just pure, transparent audio reproduction. When the hardware cannot play a file unchanged, BitPerfectCore says so instead of hiding it.

### What's the difference between BitPerfectCore and regular audio playback?

Regular macOS audio playback:
- Mixes all audio through the system mixer
- May resample to a common sample rate
- Applies system audio processing
- Shares the audio device with other apps

BitPerfectCore:
- Direct hardware access (exclusive mode)
- Sets the device to the file's sample rate and bit depth
- Resamples only when the output cannot play the rate, and then reports it
- Zero audio processing
- Dedicated device access for perfect playback

### Is BitPerfectCore open source?

Yes! BitPerfectCore is released under the MIT License, allowing free use, modification, and distribution.

## Technical Questions

### What audio formats are supported?

**Supported:**
- FLAC (Free Lossless Audio Codec)
- ALAC (Apple Lossless, `.m4a`)
- WAV (uncompressed PCM)
- AIFF (uncompressed PCM)

**Not supported yet:** DSD (DSF, DFF), APE (Monkey's Audio), WavPack.

**Not Supported:**
- Lossy formats (MP3, AAC, OGG) - these are already compromised and don't benefit from bit-perfect playback

### What sample rates and bit depths are supported?

BitPerfectCore plays each file at its own rate and depth when your device supports them:
- Sample rates: 44.1kHz, 48kHz, 88.2kHz, 96kHz, 176.4kHz, 192kHz, 384kHz, and higher
- Bit depths: 16-bit, 24-bit, 32-bit (integer and float)

When the device cannot play a file's rate, the engine downsamples within the same family when it can (192 → 96 kHz, 176.4 → 88.2 kHz) and reports it. It never upsamples by choice.

### Does BitPerfectCore work with all audio devices?

BitPerfectCore works with any CoreAudio-compatible device, including:
- Built-in Mac audio (plays, but is never labelled bit-perfect: macOS processes the built-in speakers and headphone output)
- USB DACs
- Thunderbolt audio interfaces
- Professional audio hardware

Some devices may not support exclusive mode, in which case BitPerfectCore plays in shared mode and reports that the system mixer is in the path.

### What are the system requirements?

- macOS 10.15+ (Catalina)
- Apple Silicon or Intel Mac
- Swift 5.9+
- Xcode 26.2 to build for macOS 10.15 (later Xcode versions require macOS 12 or later as the deployment target)

### How much CPU does BitPerfectCore use?

BitPerfectCore is designed for minimal overhead (not measured yet):
- Target: < 5% CPU on modern Macs
- Decoding on its own thread, two seconds ahead
- Lock-free audio thread that only copies memory
- No allocations during playback

### What's the latency?

BitPerfectCore targets < 10ms latency from decode to output, though actual latency depends on:
- Audio device buffer size
- System load
- File format decoding time

## Usage Questions

### How do I use BitPerfectCore in my app?

```swift
import BitPerfectCore

let engine = BitPerfectEngine()          // on the main queue
try engine.configure(device: myDevice)   // optional: the default output otherwise
engine.play(url: audioFileURL) { error in
    if let error = error { print(error) }
}
print(engine.playbackStatus?.summary ?? "")   // "Exclusive mode enabled (bit-perfect)"
```

See the README and documentation for complete examples.

### Can I use BitPerfectCore with SwiftUI?

Yes. The engine publishes its state, playback status, track changes and errors through Combine publishers, on the queue you create it with (the main queue by default).

### Does BitPerfectCore support gapless playback?

Yes, between tracks of the same format (sample rate, bit depth and channel count), as on most albums: call `setNextTrack(url:)` while a track plays, and the next one follows with no gap. When the format changes, the output is reconfigured between the tracks, with a short silence; tracks are never resampled to join them.

### Can I use BitPerfectCore for streaming?

BitPerfectCore is designed for local file playback. Network streaming support may be added in the future.

### Does BitPerfectCore support playlists?

Yes, at the engine level. BitPerfectCore includes in-memory playlist and queue management (`Playlist`, `PlaylistManager`, `Track`) with next/previous, jump-to-track, repeat modes (off, one, all) and shuffle. The app picks the next track from it and hands it to the engine with `setNextTrack(url:)`. It is still an audio engine, not a complete player: saving and loading playlists to disk (persistence, which is a planned enhancement) and any playlist or library UI are the responsibility of the app using BitPerfectCore (like Perfecta).

## Project Questions

### What's the current status?

BitPerfectCore is in active development (v0.5.0). Single-file and gapless playback, the rate policy and the honest status work; a test session with a USB DAC, an optical output and macOS 10.15.8 is planned. See [ROADMAP.md](ROADMAP.md) for details and [CHANGELOG.md](CHANGELOG.md) for what's been implemented.

### When will v1.0 be released?

Target: Q4 2026. This is an estimate and may change based on development progress.

### Is BitPerfectCore production-ready?

Not yet. The project is in active development. We'll announce when it's ready for production use.

### How can I contribute?

See [CONTRIBUTING.md](CONTRIBUTING.md) for contribution guidelines. We welcome bug reports, feature requests, and code contributions!

### What's the relationship with Perfecta?

BitPerfectCore is the audio engine that powers Perfecta, the perfect music player for macOS. They're separate projects:
- **BitPerfectCore** - Audio engine (this project)
- **Perfecta** - Music player app
- **RoomTone** - Visual companion

### Why create another audio library?

Existing solutions either:
- Don't provide true bit-perfect playback
- Are closed source
- Don't support modern Swift
- Lack exclusive mode support
- Are no longer maintained

BitPerfectCore fills this gap with a modern, open-source, Swift-native solution.

## Audiophile Questions

### Will bit-perfect playback improve my audio quality?

If you have:
- High-quality audio files (lossless formats)
- Good audio equipment (DAC, headphones/speakers)
- Trained ears

Then yes, bit-perfect playback ensures you're hearing exactly what's in the file without system processing.

### Do I need expensive equipment?

BitPerfectCore works with any audio device, but you'll appreciate the difference most with quality equipment. Even mid-range DACs benefit from bit-perfect playback.

### Can I hear the difference?

This depends on:
- Your audio equipment
- Your hearing
- The source material
- Your listening environment

Many audiophiles report noticeable improvements, especially with high-resolution audio.

### What about volume control?

BitPerfectCore never changes the samples, so it has no software volume. Control the volume at the DAC or amplifier.

Many devices also have their own volume control in macOS. Some apply it digitally to the samples, others in the analog stage, and Core Audio does not say which. When that control is below 100% or muted, the playback status shows it as a note.

## Troubleshooting

### My audio device isn't detected

- Check that the device is connected and powered on
- Verify it appears in System Settings > Sound
- Try unplugging and reconnecting
- Check for macOS audio device permissions

### I get buffer underruns/dropouts

- Close other audio applications
- Check CPU usage
- Verify file isn't corrupted
- Check disk speed (especially for high-res files)

### Exclusive mode doesn't work

- Some devices don't support exclusive mode
- Other apps may be using the device
- Check device permissions
- Try restarting the audio device

### Sample rate won't change

- Some devices have fixed sample rates
- Check device capabilities
- Verify device isn't locked by another app
- Try manual configuration in Audio MIDI Setup

## Development Questions

### How do I build BitPerfectCore?

```bash
git clone https://github.com/marioarce/BitPerfectCore.git
cd BitPerfectCore
swift build
```

### How do I run tests?

```bash
swift test
```

### Where's the documentation?

- [README.md](README.md) - Overview and quick start
- [ARCHITECTURE.md](ARCHITECTURE.md) - Technical architecture
- [ROADMAP.md](ROADMAP.md) - Development roadmap
- [CONTRIBUTING.md](CONTRIBUTING.md) - Contribution guidelines
- API documentation (coming soon)

### Can I use BitPerfectCore in commercial apps?

Yes! The MIT License allows commercial use. See [LICENSE](LICENSE) for details.

## Still Have Questions?

- Check the [documentation](README.md)
- Search [closed issues](https://github.com/marioarce/BitPerfectCore/issues?q=is%3Aissue+is%3Aclosed)
- Open a [new issue](https://github.com/marioarce/BitPerfectCore/issues/new)
- Start a [discussion](https://github.com/marioarce/BitPerfectCore/discussions)

---

**Last Updated:** December 2026  
**Note:** This FAQ will be updated as the project develops and more questions arise.
