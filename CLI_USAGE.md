# BitPerfectCLI - Command-Line Test Utility

BitPerfectCLI is a command-line tool for testing and debugging BitPerfectCore functionality. It provides quick access to device enumeration, configuration, and testing without needing a full GUI application.

## Building

```bash
swift build
```

## Running

```bash
swift run BitPerfectCLI <command> [options]
```

Or build and run the executable directly:

```bash
swift build
.build/debug/BitPerfectCLI <command> [options]
```

## Commands

### Play Audio File

```bash
swift run BitPerfectCLI play <file-path>
```

Plays one file through the default output, in exclusive (hog) mode, and exits when it ends.

**Supported formats:** WAV, AIFF, FLAC and ALAC (`.m4a`). MP3 and AAC are recognised and refused.

**What it shows:**
- the file's format and metadata (title, artist, album, year when present);
- the device, its current sample rate, and whether it supports the file's rate;
- once playback starts, the playback status: bit-perfect or not, the file's format, the output's format, and any notes (for example the device volume).

**Example** (a 24-bit / 96 kHz FLAC on a USB DAC that supports 96 kHz; values are illustrative):
```
🎵 Playing Audio File

File: 01 Track.flac
Path: /Users/you/Music/01 Track.flac

Format: FLAC (Lossless)
Title: Track

Using Device: USB DAC
Manufacturer: Example Audio

Audio Format:
  Sample Rate: 96.0 kHz
  Bit Depth: 24-bit
  Channels: 2
  Duration: 5:12

Device Sample Rate: 44.1 kHz
✓ The device supports the file's sample rate; the engine will switch to it

▶️  Starting playback...
Press Ctrl+C to stop

✓ Exclusive mode enabled (bit-perfect)
   File:   96.0 kHz / 24-bit
   Output: 96.0 kHz / 24-bit

✓ Playback complete
```

When the output cannot play the file unchanged, the status says why, for example `⚠️  Exclusive mode enabled (downsampled 192.0 kHz → 96.0 kHz)` on an optical output limited to 96 kHz, or `⚠️  Exclusive mode enabled (built-in output applies processing)` on the Mac's speakers.

---

### Play Playlist

```bash
swift run BitPerfectCLI playlist <file1> <file2> <file3> ...
```

Plays the files in order through the default output.

- Tracks that share a format (same sample rate, bit depth and channel count) follow each other with **no gap**: the output keeps running.
- When the format changes, the output is **reconfigured** between the tracks, with a short silence. Tracks are never resampled to join them.
- Missing or unsupported files are skipped with a warning.

**Example** (values are illustrative):
```
🎵 Playing Playlist

Loading tracks...
  1. Track One [FLAC, 24-bit, 96.0 kHz] (5:12)
  2. Track Two [FLAC, 24-bit, 96.0 kHz] (4:03)
  3. Track Three [FLAC, 16-bit, 44.1 kHz] (3:31)

📋 Playlist: 3 tracks
Total Duration: 12:46
Tracks of the same format follow each other with no gap; a change of format reconfigures the output between tracks.

▶️  Starting playback...
Press Ctrl+C to stop

▶️  1/3: 01 Track One.flac
   ✓ Exclusive mode enabled (bit-perfect)
▶️  2/3: 02 Track Two.flac (no gap)
   ✓ Exclusive mode enabled (bit-perfect)
▶️  3/3: 03 Track Three.flac (output reconfigured for its format)
   ✓ Exclusive mode enabled (bit-perfect)

✓ Playlist complete
```

---

### List All Audio Devices

```bash
swift run BitPerfectCLI devices
# or
swift run BitPerfectCLI list
```

**Output:**
- Device name and ID
- Manufacturer
- Channel count
- Device type (Input/Output)
- Default device indicator
- Bit-perfect capability
- Supported sample rates
- Supported bit depths

**Example:**
```
🎵 Enumerating Audio Devices...

Found 2 device(s):

[1] MacBook Pro Speakers
    ID: 89
    Manufacturer: Apple Inc.
    Channels: 2
    Type: Input/Output
    Default: ✓
    Bit-Perfect Capable: ✓
    Sample Rates: 44.1 kHz, 48.0 kHz, 88.2 kHz, 96.0 kHz
    Bit Depths: 16-bit, 24-bit, 32-bit
```

### Show Device Information

```bash
swift run BitPerfectCLI info <device-name-or-id>
```

**Arguments:**
- `device-name-or-id`: Device name (partial match) or numeric device ID

**Examples:**
```bash
# By name (partial match)
swift run BitPerfectCLI info "MacBook"
swift run BitPerfectCLI info "Speakers"

# By ID
swift run BitPerfectCLI info 89
```

**Output:**
- Complete device information
- Current sample rate
- Available sample rates (from device)
- All supported configurations

### Show Default Output Device

```bash
swift run BitPerfectCLI default
```

**Output:**
- Default output device details
- Current configuration
- Supported sample rates

### Test Sample Rate Configuration

```bash
swift run BitPerfectCLI test-samplerate <rate>
# or
swift run BitPerfectCLI test-sr <rate>
```

**Arguments:**
- `rate`: Sample rate in Hz (e.g., 44100, 48000, 96000, 192000)

**Examples:**
```bash
swift run BitPerfectCLI test-samplerate 96000
swift run BitPerfectCLI test-sr 192000
```

**What it does:**
1. Shows current sample rate
2. Validates device compatibility
3. Attempts to configure the device
4. Verifies the configuration succeeded
5. Reports any mismatches

**Example output:**
```
🎵 Testing Sample Rate Configuration

Target Sample Rate: 96.0 kHz

Using Device: MacBook Pro Speakers
Current Sample Rate: 48.0 kHz
Compatible: ✓ Yes

Attempting to configure device to 96.0 kHz...
✓ Success! Device configured to 96.0 kHz
✓ Sample rate matches exactly
```

### Show Help

```bash
swift run BitPerfectCLI help
# or
swift run BitPerfectCLI --help
swift run BitPerfectCLI -h
```

### Show Version

```bash
swift run BitPerfectCLI version
# or
swift run BitPerfectCLI --version
swift run BitPerfectCLI -v
```

## Use Cases

### 1. Quick Device Check

Before starting development, verify your audio devices are detected:

```bash
swift run BitPerfectCLI devices
```

### 2. Verify Bit-Perfect Capability

Check if a specific device supports bit-perfect playback:

```bash
swift run BitPerfectCLI info "DAC"
```

### 3. Test Sample Rate Switching

Verify sample rate matching works correctly:

```bash
# Test CD quality
swift run BitPerfectCLI test-sr 44100

# Test high-res
swift run BitPerfectCLI test-sr 96000

# Test ultra high-res
swift run BitPerfectCLI test-sr 192000
```

### 4. Debug Audio Issues

If you're experiencing audio problems:

```bash
# Check current configuration
swift run BitPerfectCLI default

# Get detailed device info
swift run BitPerfectCLI info <device-name>

# Test if sample rate can be changed
swift run BitPerfectCLI test-sr 48000
```

### 5. Automated Testing

Use in shell scripts for automated testing:

```bash
#!/bin/bash

echo "Testing BitPerfectCore..."

# Check devices are detected
swift run BitPerfectCLI devices || exit 1

# Test common sample rates
for rate in 44100 48000 96000; do
    echo "Testing ${rate}Hz..."
    swift run BitPerfectCLI test-sr $rate || echo "Warning: ${rate}Hz failed"
done

echo "Tests complete!"
```

## Error Handling

The CLI provides clear error messages:

```bash
# Unknown command
$ swift run BitPerfectCLI foo
Error: Unknown command 'foo'

# Missing arguments
$ swift run BitPerfectCLI info
Error: Device name or ID required
Usage: BitPerfectCLI info <device-name-or-id>

# Invalid sample rate
$ swift run BitPerfectCLI test-sr abc
Error: Invalid sample rate

# Device not found
$ swift run BitPerfectCLI info "NonExistent"
Error: Device 'NonExistent' not found
```

## Development Workflow

### During Phase Development

```bash
# 1. Check what devices are available
swift run BitPerfectCLI devices

# 2. Test new features with specific device
swift run BitPerfectCLI info "Your DAC Name"

# 3. Verify sample rate matching
swift run BitPerfectCLI test-sr 96000

# 4. Run unit tests
swift test

# 5. Repeat as needed
```

### Before Committing

```bash
# Quick smoke test
swift run BitPerfectCLI devices && \
swift run BitPerfectCLI default && \
swift test
```

## Tips

1. **Use partial device names**: `info "Built"` matches "Built-in Output"
2. **Common sample rates**: 44100, 48000, 88200, 96000, 176400, 192000
3. **Check compatibility first**: Use `info` before `test-sr`
4. **Script it**: Automate repetitive testing tasks
5. **Watch for warnings**: Sample rate mismatches indicate issues

## Not available yet

- `analyze <file>`: show a file's format without playing it.
- `validate`: compare the samples sent to the output with the file (bit-perfect validation). Today this is covered by the unit tests, which compare what the read path delivers with the source sample by sample.

## Troubleshooting

**CLI not building:**
```bash
swift package clean
swift build
```

**Devices not showing:**
- Check System Settings > Sound
- Verify audio devices are connected
- Try unplugging and reconnecting

**Sample rate test failing:**
- Device may not support the rate
- Another app may be using the device
- Check device capabilities with `info` command

## Integration with Development

The CLI is designed to complement unit tests:

- **Unit tests**: Test component logic and edge cases
- **CLI**: Test real hardware integration and user scenarios
- **Together**: Comprehensive testing coverage

---

**Part of BitPerfectCore**
