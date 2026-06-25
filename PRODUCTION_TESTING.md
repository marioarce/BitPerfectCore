# Production Testing Guide

## Current Status

**Branch:** `feature/production-testing-refinement`  
**Build Status:** ✅ Clean compilation  
**Ready for Testing:** Yes

## What's Been Fixed

### 1. Preload Logic Bug ✅
**Issue:** `preloadNextTrack()` was loading the current track instead of the next track.

**Fix:** 
- Added `PlaylistManager.peekNext()` method to preview next track without advancing
- Updated `GaplessEngine.preloadNextTrack()` to use `peekNext()`
- `peekNext()` respects all repeat modes (off, one, all)

### 2. Testing Framework ✅
**Created:** `TESTING.md` with comprehensive test plan and issue tracking

## How to Test

### Test 1: Single File Playback (Baseline)

Test that single file playback still works:

```bash
swift run BitPerfectCLI play ~/Documents/Music/your-file.flac
```

**Expected:**
- Format detection working
- Metadata displayed
- Exclusive mode enabled
- Audio plays correctly
- No crashes

### Test 2: Playlist with Same Format

Test playlist with multiple files of the same format:

```bash
swift run BitPerfectCLI playlist \
  ~/Documents/Music/track1.flac \
  ~/Documents/Music/track2.flac \
  ~/Documents/Music/track3.flac
```

**Expected:**
- All tracks load successfully
- Playlist summary displayed
- Track count and total duration shown
- Playback starts
- Exclusive mode enabled

**To Verify:**
- Does audio actually play?
- Do tracks transition automatically?
- Is there a gap between tracks?

### Test 3: Playlist with Mixed Formats

Test with different formats:

```bash
swift run BitPerfectCLI playlist \
  ~/Documents/Music/track1.flac \
  ~/Documents/Music/track2.wav \
  ~/Documents/Music/track3.flac
```

**Expected:**
- Format detection per track
- Mixed format support
- Transitions between different formats

### Test 4: Different Sample Rates

Test with files of different sample rates:

```bash
swift run BitPerfectCLI playlist \
  ~/Documents/Music/44.1kHz-file.flac \
  ~/Documents/Music/48kHz-file.flac
```

**Expected:**
- Sample rate reconfiguration between tracks
- Device sample rate changes
- No audio glitches

## What to Look For

### Audio Output
- **Does audio actually play?** This is the critical test
- Is the volume correct?
- Is the audio quality good?
- Any distortion or glitches?

### Gapless Transitions
- Is there silence between tracks?
- Measure gap duration (should be < 100ms ideally)
- Does it feel seamless?

### Performance
- CPU usage during playback
- Memory usage over time
- Any buffer underruns?
- System responsiveness

### Stability
- Does it crash?
- Can you stop playback cleanly (Ctrl+C)?
- Does exclusive mode release properly?
- Can you play again after stopping?

## Known Limitations

### Buffer Synchronization
The current implementation may have timing issues between buffer feeding and consumption. If you don't hear audio:

1. Check that `feedAudioBuffers()` is running
2. Verify IOProc callback is being called
3. Check buffer queue status

### Preloading
Next track preloading happens in background but may not be used yet for seamless transitions. This is architectural foundation.

## Debugging Tips

### No Audio Output
If you don't hear audio:

1. **Check device:** Is the correct device selected?
2. **Check exclusive mode:** Is another app using the device?
3. **Check sample rate:** Did sample rate matching succeed?
4. **Check buffers:** Are buffers being enqueued and dequeued?

### Crashes
If it crashes:

1. Note the crash location
2. Check for memory access errors
3. Verify buffer lifecycle
4. Check for race conditions

### Performance Issues
If CPU/memory is high:

1. Profile with Instruments
2. Check for memory leaks
3. Verify buffers are released
4. Check for infinite loops

## Test Commands Reference

```bash
# Build
swift build

# Single file
swift run BitPerfectCLI play <file>

# Playlist
swift run BitPerfectCLI playlist <file1> <file2> <file3>

# List devices
swift run BitPerfectCLI devices

# Device info
swift run BitPerfectCLI info "Device Name"

# Help
swift run BitPerfectCLI help
```

## Reporting Results

When testing, please note:

1. **What worked:** Specific successes
2. **What didn't work:** Specific failures
3. **Audio quality:** Subjective assessment
4. **Performance:** CPU/memory observations
5. **Suggestions:** Ideas for improvement

Update `TESTING.md` with your results!

## Next Steps After Testing

Based on test results, we may need to:

1. **Fix buffer synchronization** if no audio
2. **Optimize timing** if gaps are too large
3. **Improve error handling** if crashes occur
4. **Add monitoring** for better diagnostics
5. **Profile performance** for optimization

---

**Ready to test!** Start with Test 1 (single file) to establish baseline, then move to playlists.
