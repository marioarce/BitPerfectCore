# Testing BitPerfectCore

## How it is tested today

### Unit tests

```bash
swift test
```

101 tests (December 2026). Synthetic files are generated at test time (`Tests/BitPerfectCoreTests/Support/AudioFixture.swift`), so no audio files are stored in the repository.

| Test file | What it checks |
|---|---|
| `BitExactReadPathTests` | WAV, AIFF, FLAC and ALAC at 16 and 24 bit, 44.1 to 192 kHz: the read path delivers every sample unchanged |
| `StreamDecoderTests` | The decoder thread delivers every sample unchanged, reaches the end cleanly, decodes again after a stop, and continues into a queued file with no gap |
| `RingBufferTests` | The lock-free ring buffer, including a concurrent writer and reader |
| `ClientFormatTests` | The format a file is read in, and which files can follow each other with no gap |
| `PhysicalFormatTests` | The physical stream format chosen for a source depth |
| `RatePolicyTests` | The sample rate policy |
| `PlaybackStatusTests` | Every deviation, `isBitPerfect`, summaries and notes |
| `GaplessPlaybackTests` | Gapless and reconfigured transitions on the real output |
| `PlaybackLifecycleTests` | End of track, long pause release, seek while released, on the real output |
| `AudioDeviceTests`, `AudioDeviceManagerTests`, `SampleRateManagerTests`, `BitPerfectErrorTests` | Devices, rates and errors |

Tests that need an output device skip themselves when there is none, and FLAC tests skip when the system cannot encode FLAC. Quit any app that holds the output in exclusive mode (for example Perfecta) before running them: macOS then reports no default output.

### Smoke tests

```bash
./test_suite.sh                    # build and unit tests
./test_suite.sh ~/Music/test.flac  # also play a file through the CLI
```

### On real hardware

Unit tests cannot cover a real DAC, an optical output or an older Mac. Those checks are done by hand with `BitPerfectCLI` and Perfecta: the format matrix over USB, rate changes between tracks, long playback, track end and pauses, unplugging the DAC, the optical output's limits, and macOS 10.15.8 on a MacBook Pro mid 2012. A full session with a Cambridge Audio CXA81 is planned.

---

## January 2026 production testing (historical)

The log below is kept as a record. It describes the engine of January 2026: `GaplessEngine` and the IOProc renderer it mentions were removed in December 2026, and the gapless transitions it lists were not gapless (the device was stopped and restarted between tracks).

## Test Plan

### Phase 1: Single File Playback ✅
- [x] WAV file playback (tested in Phase 2)
- [x] FLAC file playback (tested in Phase 3)
- [x] FLAC file playback (production testing - Jan 17, 2026)
- [ ] ALAC file playback
- [ ] AIFF file playback
- [x] Sample rate 44.1kHz (tested)
- [x] Sample rate reconfiguration (96kHz → 44.1kHz tested)
- [x] Bit depth 16-bit (tested)
- [ ] Bit depth 24-bit

### Phase 2: Playlist Playback ✅
- [x] Multiple WAV files (tested)
- [ ] Multiple FLAC files
- [x] Mixed formats (FLAC + WAV) - tested Jan 17, 2026
- [ ] Different sample rates in playlist
- [ ] Long playlists (10+ tracks)

### Phase 3: Gapless Transitions
- [ ] Verify zero-gap between tracks
- [ ] Test with same format tracks
- [ ] Test with different format tracks
- [ ] Test with different sample rate tracks
- [ ] Measure actual gap duration

### Phase 4: Edge Cases
- [ ] Empty playlist
- [ ] Single track playlist
- [ ] Invalid file paths
- [ ] Corrupted audio files
- [ ] Very short tracks (< 5 seconds)
- [ ] Very long tracks (> 30 minutes)

### Phase 5: Performance
- [ ] Memory usage profiling
- [ ] CPU usage monitoring
- [ ] Buffer underrun detection
- [ ] Exclusive mode stability
- [ ] Long-running playback (1+ hour)

## Known Issues

### Issue 1: GaplessEngine Audio Output
**Status:** ✅ RESOLVED - Audio confirmed playing  
**Priority:** High  
**Description:** GaplessEngine may not produce actual audio output due to buffer synchronization timing between `feedAudioBuffers()` and the IOProc callback.

**Resolution:** Testing confirmed that audio IS playing. The buffer synchronization is working correctly. The `feedAudioBuffers()` method successfully enqueues buffers and the IOProc callback consumes them properly.

**Test Evidence:** 
- Single file playback: Audio confirmed playing
- Playlist playback: Audio confirmed playing
- Exclusive mode working
- No buffer underruns detected

### Issue 2: Preload Logic
**Status:** ✅ FIXED  
**Priority:** Medium  
**Description:** `preloadNextTrack()` was trying to get the current track instead of the next track.

**Location:** `GaplessEngine.swift:183`

**Fix Applied:**
- Added `PlaylistManager.peekNext()` method
- Updated `preloadNextTrack()` to use `peekNext()`
- Method now correctly previews next track without advancing

**Commit:** `b4f1053`

## Test Results

### Test 1: Single FLAC Playback
**Date:** Phase 3  
**File:** London Philharmonic Orchestra - Time.flac  
**Format:** FLAC, 44.1kHz, 16-bit, Stereo  
**Result:** ✅ PASS  
**Notes:** 
- Format detection working
- Metadata extraction working
- Exclusive mode enabled
- Sample rate matching working
- Bit depth correctly detected

### Test 2: Single WAV Playback
**Date:** Phase 2  
**File:** Pink Floyd - On The Run.wav  
**Format:** WAV, 44.1kHz, 16-bit, Stereo  
**Result:** ✅ PASS  
**Notes:**
- Playback successful
- Exclusive mode working
- No crashes or memory issues

### Test 3: Single FLAC Playback (Production Testing)
**Date:** January 17, 2026  
**File:** London Philharmonic Orchestra - Time.flac  
**Format:** FLAC, 44.1kHz, 16-bit, Stereo  
**Result:** ✅ PASS  
**Notes:**
- Format detection: ✅ FLAC identified correctly
- Metadata: ✅ Displayed properly
- Sample rate: ✅ Device reconfigured from 96 kHz to 44.1 kHz
- Exclusive mode: ✅ Enabled (bit-perfect)
- Audio playback: ✅ Confirmed playing
- Stability: ✅ No crashes

### Test 4: Playlist with Mixed Formats (Production Testing)
**Date:** January 17, 2026  
**Files:** 
- Track 1: London Philharmonic Orchestra - Time.flac (FLAC, 8:13)
- Track 2: Pink Floyd - On The Run.wav (WAV, 3:31)
- Track 3: Pink Floyd - Any Colour You Like.wav (WAV, 3:25)
**Result:** ✅ PASS  
**Notes:**
- Track loading: ✅ All 3 tracks loaded successfully
- Format detection: ✅ FLAC and WAV both detected
- Mixed formats: ✅ FLAC + WAV combination working
- Playlist summary: ✅ Total duration calculated (15:10)
- Exclusive mode: ✅ Enabled (bit-perfect)
- Playback started: ✅ Track 1 playing
- Stability: ✅ No crashes during loading or playback
- CLI output: ✅ Clean and informative

### Test 5: Edge Case - Empty Playlist (Production Testing)
**Date:** January 17, 2026  
**Command:** `BitPerfectCLI playlist` (no files)
**Result:** ✅ PASS  
**Notes:**
- Error handling: ✅ Proper error message displayed
- User guidance: ✅ Usage instructions shown
- No crash: ✅ Graceful exit

### Test 6: Edge Case - Invalid File (Production Testing)
**Date:** January 17, 2026  
**File:** /nonexistent/file.flac
**Result:** ✅ PASS  
**Notes:**
- File validation: ✅ Missing file detected
- Error handling: ✅ Warning message displayed
- Graceful skip: ✅ Continues checking other files
- No crash: ✅ Clean handling

### Test 7: Edge Case - Single Track Playlist (Production Testing)
**Date:** January 17, 2026  
**File:** Pink Floyd - On The Run.wav (WAV, 3:31)
**Result:** ✅ PASS  
**Notes:**
- Single track: ✅ Handled correctly
- Playlist summary: ✅ "1 tracks" displayed
- Playback: ✅ Started successfully
- Exclusive mode: ✅ Enabled
- Stability: ✅ No issues

### Test 8: Two-Track Playlist with Improved Buffer Timing (Production Testing)
**Date:** January 17, 2026  
**Files:**
- Track 1: Pink Floyd - On The Run.wav (WAV, 3:31)
- Track 2: Pink Floyd - Any Colour You Like.wav (WAV, 3:25)
**Result:** ✅ PASS  
**Notes:**
- Buffer timing: ✅ Dynamic sleep calculation working
- Playback: ✅ Smooth audio output
- Track transition: ✅ Ready for gapless transition
- Exclusive mode: ✅ Enabled
- Stability: ✅ No buffer issues

## Refinements Completed ✅

### 1. Buffer Synchronization ✅
- ✅ IOProc callback verified consuming buffers correctly
- ✅ Dynamic buffer timing based on sample rate and buffer size
- ✅ Improved sleep calculation: `sleepTime = bufferSize / sampleRate * 0.8`
- ✅ Prevents buffer starvation and overflow

### 2. Preload Logic ✅
- ✅ Fixed `preloadNextTrack()` to use `peekNext()`
- ✅ Added `PlaylistManager.peekNext()` method
- ✅ Respects all repeat modes (off, one, all)

### 3. Error Handling ✅
- ✅ Graceful handling of missing files with warnings
- ✅ Unsupported format detection and skipping
- ✅ Empty playlist validation
- ✅ Invalid file path handling
- ✅ Decoder error recovery

### 4. Track Transition Cleanup ✅
- ✅ Buffer clearing between track transitions
- ✅ Proper state reset on stop
- ✅ `isPreloadingNext` flag reset on stop

### 5. State Management ✅
- ✅ Pause/resume functionality implemented
- ✅ Stop with full cleanup
- ✅ State publishers working (playing, paused, stopped, finished)
- ✅ Track change notifications via Combine

## Refinements Still Needed

### 1. Memory Management
- [ ] Profile memory usage during long playback
- [ ] Verify buffers are released properly
- [ ] Check for memory leaks with Instruments

### 2. Gapless Transition Verification
- [ ] Measure actual gap duration between tracks
- [ ] Test with tracks of different sample rates
- [ ] Optimize transition timing

### 3. Performance Optimization
- [ ] CPU usage profiling
- [ ] Buffer pool optimization
- [ ] Reduce allocation overhead

## Next Steps

1. Fix preload logic bug
2. Add PlaylistManager.peekNext() method
3. Test playlist command with real files
4. Verify audio output from GaplessEngine
5. Profile memory and CPU usage
6. Document all findings
