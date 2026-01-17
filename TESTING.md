# Production Testing & Refinement

## Testing Strategy

This document tracks production testing results and refinements for BitPerfectCore.

## Test Plan

### Phase 1: Single File Playback ✅
- [x] WAV file playback (tested in Phase 2)
- [x] FLAC file playback (tested in Phase 3)
- [ ] ALAC file playback
- [ ] AIFF file playback
- [ ] Various sample rates (44.1kHz, 48kHz, 88.2kHz, 96kHz)
- [ ] Various bit depths (16-bit, 24-bit)

### Phase 2: Playlist Playback
- [ ] Multiple WAV files
- [ ] Multiple FLAC files
- [ ] Mixed formats (FLAC + WAV)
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
**Status:** Identified  
**Priority:** High  
**Description:** GaplessEngine may not produce actual audio output due to buffer synchronization timing between `feedAudioBuffers()` and the IOProc callback.

**Root Cause:** The `feedAudioBuffers()` method enqueues buffers asynchronously, but the timing needs to be synchronized with the IOProc's consumption rate.

**Solution:** Need to verify buffer flow and potentially adjust timing or add backpressure mechanism.

### Issue 2: Preload Logic
**Status:** Identified  
**Priority:** Medium  
**Description:** `preloadNextTrack()` tries to get the current track instead of the next track.

**Location:** `GaplessEngine.swift:183`
```swift
guard let nextTrack = playlistManager.currentTrack else {
```

**Should be:**
```swift
// Need to peek at next track without advancing
```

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

## Refinements Needed

### 1. Buffer Synchronization
- Verify IOProc callback is consuming buffers
- Add buffer queue monitoring
- Implement backpressure if queue fills up

### 2. Preload Logic Fix
- Fix `preloadNextTrack()` to actually get next track
- Add method to PlaylistManager to peek at next track

### 3. Error Handling
- Better error messages for unsupported formats
- Graceful handling of missing files
- Recovery from decoder errors

### 4. State Management
- Ensure state transitions are correct
- Add state change notifications
- Handle pause/resume properly

### 5. Memory Management
- Profile memory usage during long playback
- Verify buffers are released properly
- Check for memory leaks

## Next Steps

1. Fix preload logic bug
2. Add PlaylistManager.peekNext() method
3. Test playlist command with real files
4. Verify audio output from GaplessEngine
5. Profile memory and CPU usage
6. Document all findings
