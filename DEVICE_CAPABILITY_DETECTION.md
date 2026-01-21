# Device Capability Detection & S/PDIF Support

## Overview

This document describes the design and implementation of device capability detection in BitPerfectCore, with special focus on handling S/PDIF (Toslink/Coaxial) devices that cannot report their actual sink capabilities.

## Problem Statement

### The S/PDIF Challenge

Different audio output types have varying capabilities for capability detection:

| Output Type          | Can Detect Real Max SR? | Method                    |
| -------------------- | ----------------------- | ------------------------- |
| Built-in speakers    | ✅ Yes                   | CoreAudio properties      |
| USB DAC              | ✅ Yes                   | USB Audio descriptors     |
| HDMI                 | ✅ Yes                   | EDID                      |
| AirPlay              | ✅ Yes                   | Protocol negotiation      |
| **S/PDIF (Toslink)** | ❌ **No**                | One-way interface         |

**Core Issue:**
- S/PDIF devices report **transmitter capabilities** (e.g., 96kHz support)
- But the actual **sink device** (soundbar/DAC) may only support lower rates (e.g., 48kHz)
- CoreAudio has **no bidirectional capability exchange** for S/PDIF
- No API to query the real max sample rate of a Toslink-connected device

**Real-World Example:**
- MacBook Pro 2012 with Vizio soundbar via Toslink
- Mac reports: "Supports 32kHz, 44.1kHz, 48kHz, 88.2kHz, 96kHz"
- Vizio soundbar: Actually only supports up to 48kHz
- Result: 96kHz playback outputs silence (device rejects format)

### Current Downsampling Quality

**Status:** ✅ **Already High-Quality**

BitPerfectCore uses `ExtAudioFile` for sample rate conversion, which:
- Uses Apple's **AudioConverter** under the hood
- Provides **linear phase filtering**
- Includes **high-quality anti-aliasing**
- Offers quality comparable to libsamplerate's "Best Sinc Interpolator"

**No changes needed** - current implementation is industry-standard for audiophile applications.

---

## Solution Architecture

### Three-Tier Approach

We implement a comprehensive solution with three complementary mechanisms:

```
┌─────────────────────────────────────────────────────────────┐
│  1. Device Profile System (Core Data)                       │
│     - Persistent device capability database                 │
│     - User-verified max sample rates                        │
│     - Friendly device names                                 │
│     - Output type detection                                 │
└─────────────────────────────────────────────────────────────┘
                            │
                            ▼
┌─────────────────────────────────────────────────────────────┐
│  2. Device Capability Test (User-Facing)                    │
│     - Interactive "hearing test" workflow                   │
│     - Test tones at different sample rates                  │
│     - User verification: "Do you hear clear audio?"         │
│     - Save verified max rate to profile                     │
└─────────────────────────────────────────────────────────────┘
                            │
                            ▼
┌─────────────────────────────────────────────────────────────┐
│  3. Compatible Mode Setting (Quick Override)                │
│     - Manual 48kHz limit for Digital Out                    │
│     - Off by default                                        │
│     - Quick fix for known problematic devices               │
└─────────────────────────────────────────────────────────────┘
```

---

## Component Design

### 1. Device Profile System

#### Core Data Model

```swift
// DeviceProfile Entity (Core Data)
@objc(DeviceProfile)
public class DeviceProfile: NSManagedObject {
    @NSManaged public var deviceUID: String           // Unique identifier (persistent)
    @NSManaged public var modelUID: String?           // kAudioDevicePropertyModelUID
    @NSManaged public var friendlyName: String?       // User-provided name
    @NSManaged public var verifiedMaxSampleRate: Double // From capability test (0 = not verified)
    @NSManaged public var outputTypeRaw: String       // OutputType enum raw value
    @NSManaged public var lastVerified: Date?         // When test was performed
    @NSManaged public var notes: String?              // User notes
    @NSManaged public var createdAt: Date
    @NSManaged public var updatedAt: Date
}

// Swift wrapper with computed properties
extension DeviceProfile {
    var outputType: OutputType {
        get { OutputType(rawValue: outputTypeRaw) ?? .unknown }
        set { outputTypeRaw = newValue.rawValue }
    }
    
    var effectiveMaxSampleRate: Double? {
        verifiedMaxSampleRate > 0 ? verifiedMaxSampleRate : nil
    }
    
    var needsVerification: Bool {
        verifiedMaxSampleRate == 0 || lastVerified == nil
    }
}

enum OutputType: String, CaseIterable {
    case builtInSpeakers = "Built-in Speakers"
    case builtInHeadphones = "Headphone Jack"
    case usbDAC = "USB DAC"
    case hdmi = "HDMI"
    case airPlay = "AirPlay"
    case spdifOptical = "S/PDIF (Optical)"
    case spdifCoaxial = "S/PDIF (Coaxial)"
    case unknown = "Unknown"
}
```

#### Device Profile Manager

```swift
class DeviceProfileManager {
    private let persistentContainer: NSPersistentContainer
    private let context: NSManagedObjectContext
    
    // CRUD Operations
    func getProfile(for device: AudioDevice) -> DeviceProfile?
    func createProfile(for device: AudioDevice) -> DeviceProfile
    func saveProfile(_ profile: DeviceProfile) throws
    func deleteProfile(deviceUID: String) throws
    
    // Query Operations
    func allProfiles() -> [DeviceProfile]
    func profilesNeedingVerification() -> [DeviceProfile]
    func profilesForOutputType(_ type: OutputType) -> [DeviceProfile]
    
    // Verification Status
    func needsVerification(_ device: AudioDevice) -> Bool
    func markAsVerified(_ device: AudioDevice, maxRate: Double) throws
    
    // Migration
    func migrateFromLegacyCache(_ cache: [String: Double]) throws
}
```

#### Auto-Detection of Output Type

```swift
extension AudioDevice {
    var outputType: OutputType {
        // 1. Check data source string
        if let dataSource = getDataSource()?.lowercased() {
            if dataSource.contains("optical") || dataSource.contains("digital") {
                return .spdifOptical
            }
            if dataSource.contains("headphone") {
                return .builtInHeadphones
            }
            if dataSource.contains("speaker") || dataSource.contains("internal") {
                return .builtInSpeakers
            }
        }
        
        // 2. Check transport type
        if transportType == kAudioDeviceTransportTypeUSB {
            return .usbDAC
        }
        if transportType == kAudioDeviceTransportTypeDisplayPort ||
           transportType == kAudioDeviceTransportTypeHDMI {
            return .hdmi
        }
        if transportType == kAudioDeviceTransportTypeAirPlay {
            return .airPlay
        }
        
        return .unknown
    }
    
    var isSPDIF: Bool {
        let type = outputType
        return type == .spdifOptical || type == .spdifCoaxial
    }
    
    var modelUID: String? {
        // Query kAudioDevicePropertyModelUID
        // Returns device model identifier (e.g., "AppleDigitalOut" for S/PDIF)
        // More useful for USB DACs (returns actual model)
    }
}
```

---

### 2. Device Capability Test

#### Test Workflow

```
User triggers test → Generate test tone → Play at highest rate
                                              ↓
                                    User hears audio?
                                    ↙              ↘
                                  YES              NO
                                   ↓                ↓
                          Save max rate      Try next lower rate
                                                     ↓
                                              Repeat until success
                                                     ↓
                                    Save verified max rate
                                              +
                                    Optional: friendly name
```

#### Test Tone Generator

```swift
class DeviceCapabilityTester {
    private let testToneDuration: TimeInterval = 2.0  // 2 seconds
    private let testToneFrequency: Double = 1000.0    // 1kHz sine wave
    private let testToneAmplitude: Float = 0.3        // -10dB (safe level)
    
    func startTest(
        for device: AudioDevice,
        completion: @escaping (Double?) -> Void
    ) {
        // Get device's reported supported rates (sorted high to low)
        let supportedRates = device.supportedSampleRates.sorted(by: >)
        
        // Test from highest to lowest
        testNextRate(
            device: device,
            rates: supportedRates,
            index: 0,
            completion: completion
        )
    }
    
    private func testNextRate(
        device: AudioDevice,
        rates: [Double],
        index: Int,
        completion: @escaping (Double?) -> Void
    ) {
        guard index < rates.count else {
            // All rates failed - shouldn't happen
            completion(nil)
            return
        }
        
        let rate = rates[index]
        
        // Generate and play test tone at this rate
        playTestTone(at: rate, device: device) { [weak self] in
            // Show UI asking user: "Do you hear clear audio?"
            self?.showUserPrompt(rate: rate) { userHearsAudio in
                if userHearsAudio {
                    // Success! This is the max rate
                    completion(rate)
                } else {
                    // Try next lower rate
                    self?.testNextRate(
                        device: device,
                        rates: rates,
                        index: index + 1,
                        completion: completion
                    )
                }
            }
        }
    }
    
    private func playTestTone(
        at sampleRate: Double,
        device: AudioDevice,
        completion: @escaping () -> Void
    ) {
        // Generate 1kHz sine wave at target sample rate
        // Use AudioUnitRenderer to play directly to device
        // Duration: 2 seconds
        // Call completion when done
    }
    
    private func generateSineWave(
        frequency: Double,
        sampleRate: Double,
        duration: TimeInterval,
        amplitude: Float
    ) -> [Float] {
        let frameCount = Int(sampleRate * duration)
        var samples = [Float](repeating: 0, count: frameCount)
        
        for i in 0..<frameCount {
            let phase = 2.0 * .pi * frequency * Double(i) / sampleRate
            samples[i] = amplitude * Float(sin(phase))
        }
        
        return samples
    }
}
```

#### UI Workflow (Perfecta Implementation)

**Trigger Points:**
1. First time S/PDIF device is used (automatic prompt)
2. Manual trigger from device settings
3. After device change detected (optional prompt)
4. "Re-test" button in device profile

**Dialog Sequence:**
1. Introduction screen explaining the test
2. For each sample rate (high to low):
   - "Testing: 96 kHz"
   - Play 2-second test tone
   - "Do you hear a clear, steady tone?"
   - Buttons: [Yes, I hear it clearly] [No / Distorted]
3. Success screen:
   - "Maximum Verified Sample Rate: 48 kHz"
   - Optional: "Give this device a friendly name"
   - Input field for friendly name
   - Buttons: [Save] [Re-test]

---

### 3. Compatible Mode Setting

#### Settings Structure

```swift
struct PlaybackSettings: Codable {
    var digitalOutCompatibleMode: Bool = false      // Off by default
    var digitalOutMaxSampleRate: Double = 48000.0   // 48kHz limit
}
```

#### Priority Logic

```swift
func getEffectiveMaxSampleRate(for device: AudioDevice) -> Double? {
    // Priority order:
    
    // 1. Compatible Mode (if enabled and device is S/PDIF)
    if settings.digitalOutCompatibleMode && device.isSPDIF {
        return settings.digitalOutMaxSampleRate
    }
    
    // 2. Verified max rate from Device Capability Test
    if let profile = profileManager.getProfile(for: device),
       let verifiedMax = profile.effectiveMaxSampleRate {
        return verifiedMax
    }
    
    // 3. Cached limitation from previous playback failures (legacy)
    if let cachedMax = AudioUnitRenderer.deviceLimitations[device.uid] {
        return cachedMax
    }
    
    // 4. No limitation known - use device's reported max
    return nil
}
```

---

## Implementation Phases

### Phase 1: Device Profile System (Foundation)
**Timeline:** Week 1-2

**Tasks:**
- [ ] Create Core Data model (DeviceProfile entity)
- [ ] Implement DeviceProfileManager with CRUD operations
- [ ] Add ModelUID query support to AudioDevice extension
- [ ] Implement auto-detection of output type
- [ ] Add migration from legacy deviceLimitations cache
- [ ] Write unit tests for profile management

**Deliverables:**
- Working Core Data persistence
- Device profile CRUD operations
- Auto-detection of output types
- Migration path from existing cache

---

### Phase 2: Compatible Mode Setting (Quick Win)
**Timeline:** Week 2

**Tasks:**
- [ ] Add digitalOutCompatibleMode setting to PlaybackSettings
- [ ] Implement priority logic in getEffectiveMaxSampleRate
- [ ] Add UI toggle in Perfecta settings
- [ ] Update BitPerfectEngine to use new priority logic
- [ ] Test with MacBook Pro 2012 + Vizio soundbar

**Deliverables:**
- Working compatible mode toggle
- Priority-based max sample rate selection
- User documentation for setting

---

### Phase 3: Device Capability Test (Comprehensive Solution)
**Timeline:** Week 3-4

**Tasks:**
- [ ] Implement DeviceCapabilityTester class
- [ ] Create test tone generator (sine wave)
- [ ] Build UI workflow in Perfecta (SwiftUI dialogs)
- [ ] Integrate with DeviceProfileManager
- [ ] Add auto-prompt for first-time S/PDIF use
- [ ] Test on multiple devices

**Deliverables:**
- Working capability test feature
- Complete UI workflow
- Integration with device profiles
- User documentation

---

### Phase 4: Polish & Integration
**Timeline:** Week 5

**Tasks:**
- [ ] Add device profile display in playback UI
- [ ] Implement "Re-test" functionality
- [ ] Add device profile management UI
- [ ] Performance optimization
- [ ] Comprehensive testing on all device types
- [ ] Update documentation

**Deliverables:**
- Polished user experience
- Complete device management UI
- Performance validation
- Updated documentation

---

## Testing Strategy

### Unit Tests
- Device profile CRUD operations
- Output type auto-detection
- Priority logic for max sample rate
- Test tone generation
- Migration from legacy cache

### Integration Tests
- End-to-end capability test workflow
- Profile persistence across app restarts
- Compatible mode with various devices
- Fallback behavior when profile missing

### Device Testing Matrix

| Device Type          | Test Scenario                          | Expected Result                    |
| -------------------- | -------------------------------------- | ---------------------------------- |
| Built-in Speakers    | Play 96kHz file                        | Works without test (auto-detected) |
| USB DAC              | Play 192kHz file                       | Works without test (auto-detected) |
| S/PDIF (48kHz max)   | Play 96kHz file (no profile)           | Prompt for capability test         |
| S/PDIF (48kHz max)   | Play 96kHz file (profile exists)       | Auto-downsample to 48kHz           |
| S/PDIF (compatible)  | Compatible mode ON                     | Always limit to 48kHz              |
| HDMI                 | Play 192kHz file                       | Works without test (auto-detected) |

---

## Migration Strategy

### From Legacy Cache

```swift
// Existing: AudioUnitRenderer.deviceLimitations: [String: Double]
// New: DeviceProfile (Core Data)

func migrateFromLegacyCache() throws {
    let legacyCache = AudioUnitRenderer.deviceLimitations
    
    for (deviceUID, maxRate) in legacyCache {
        // Check if profile already exists
        if profileManager.getProfile(deviceUID: deviceUID) == nil {
            // Create new profile from legacy data
            let profile = DeviceProfile(context: context)
            profile.deviceUID = deviceUID
            profile.verifiedMaxSampleRate = maxRate
            profile.outputType = .unknown
            profile.notes = "Migrated from automatic detection"
            profile.createdAt = Date()
            profile.updatedAt = Date()
            
            try context.save()
        }
    }
    
    // Clear legacy cache after successful migration
    AudioUnitRenderer.deviceLimitations.removeAll()
}
```

---

## API Changes

### New Public APIs

```swift
// BitPerfectCore
public class DeviceProfileManager {
    public func getProfile(for device: AudioDevice) -> DeviceProfile?
    public func needsVerification(_ device: AudioDevice) -> Bool
}

public class DeviceCapabilityTester {
    public func startTest(for device: AudioDevice, completion: @escaping (Double?) -> Void)
}

public extension AudioDevice {
    var outputType: OutputType { get }
    var isSPDIF: Bool { get }
    var modelUID: String? { get }
}

// Perfecta (UI Layer)
struct DeviceCapabilityTestView: View { }
struct DeviceProfileListView: View { }
struct DeviceProfileDetailView: View { }
```

### Modified APIs

```swift
// BitPerfectEngine - Enhanced initialization
public func initialize(
    device: AudioDevice,
    fileURL: URL,
    metadata: AudioMetadata? = nil,
    useExclusiveMode: Bool = true,
    targetSampleRate: Double? = nil  // Now considers device profile
) throws
```

---

## User Experience

### First-Time S/PDIF User Flow

```
1. User selects S/PDIF device
2. User plays 96kHz file
3. System detects: No profile exists for this device
4. Dialog appears: "Device Capability Test Recommended"
   - "This device hasn't been tested yet."
   - "Run a quick test to determine optimal settings?"
   - [Run Test] [Skip] [Always Skip for This Device]
5. If "Run Test":
   - Test workflow begins
   - User verifies audio at each sample rate
   - Profile saved with verified max rate
6. If "Skip":
   - Use device's reported max rate (may fail)
   - Offer test again on next playback
```

### Experienced User Flow

```
1. User selects S/PDIF device (profile exists)
2. User plays 96kHz file
3. System: "Device max rate: 48kHz (verified)"
4. Auto-downsample to 48kHz
5. Playback starts immediately
6. No user intervention needed
```

---

## Performance Considerations

### Core Data Optimization
- Fetch profiles on demand (not all at once)
- Use NSFetchedResultsController for UI lists
- Background context for writes
- Lightweight migration for schema changes

### Test Tone Generation
- Pre-generate common test tones (cache)
- Use vDSP for efficient sine wave generation
- Minimal memory footprint

### Profile Lookup
- In-memory cache of active device profiles
- Invalidate cache on profile updates
- O(1) lookup by device UID

---

## Security & Privacy

### Data Storage
- Device profiles stored locally (Core Data)
- No cloud sync (user privacy)
- No telemetry or analytics
- User can delete profiles anytime

### User Control
- Full control over device profiles
- Can re-test anytime
- Can manually override settings
- Can delete all data

---

## Future Enhancements

### Potential Additions
- [ ] Cloud sync for device profiles (opt-in)
- [ ] Community database of known devices
- [ ] Automatic detection via audio loopback
- [ ] Advanced test modes (frequency sweep, noise)
- [ ] Device-specific EQ profiles
- [ ] Multi-channel capability testing

### Research Areas
- Machine learning for automatic detection
- Audio fingerprinting for verification
- Network-based capability exchange (future S/PDIF standard?)

---

## References

### External Resources
- [S/PDIF Capability Detection Discussion](https://share.google/aimode/FzIOcExF4Tat14gNK)
- Apple TN2091: Device Aggregate Device
- CoreAudio Programming Guide
- Audio Unit Programming Guide

### Related Documentation
- `ARCHITECTURE.md` - Overall system architecture
- `ROADMAP.md` - Development timeline
- `PRODUCTION_TESTING.md` - Testing procedures

---

**Document Version:** 1.0  
**Last Updated:** January 21, 2026  
**Author:** Mario Alberto Arce  
**Status:** Design Complete - Ready for Implementation
