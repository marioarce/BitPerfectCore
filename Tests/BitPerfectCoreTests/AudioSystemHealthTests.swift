import XCTest
import CoreAudio
@testable import BitPerfectCore

/// The pieces that keep a stuck audio service (coreaudiod) from hanging playback.
final class AudioSystemHealthTests: XCTestCase {

    func testMachMessagingErrorsMeanNoAnswer() {
        // MACH_RCV_TIMED_OUT, logged on the 2012 Mac when coreaudiod deadlocked
        XCTAssertTrue(HALStatus.isNoAnswer(OSStatus(bitPattern: 0x1000_4003)))
        // MACH_SEND_TIMED_OUT and MACH_SEND_INVALID_DEST
        XCTAssertTrue(HALStatus.isNoAnswer(OSStatus(bitPattern: 0x1000_0004)))
        XCTAssertTrue(HALStatus.isNoAnswer(OSStatus(bitPattern: 0x1000_0003)))
        XCTAssertTrue(HALStatus.isNoAnswer(kAudioHardwareNotRunningError))
    }

    func testRefusalsAreAnswers() {
        XCTAssertFalse(HALStatus.isNoAnswer(noErr))
        XCTAssertFalse(HALStatus.isNoAnswer(kAudioHardwareBadDeviceError))
        XCTAssertFalse(HALStatus.isNoAnswer(kAudioHardwareIllegalOperationError))
        XCTAssertFalse(HALStatus.isNoAnswer(kAudioDevicePermissionsError))
        XCTAssertFalse(HALStatus.isNoAnswer(kAudioHardwareUnknownPropertyError))
    }

    func testNoAnswerErrorNamesTheDevice() {
        let error = HALStatus.noAnswerError(OSStatus(bitPattern: 0x1000_4003), device: "CA CXA81 2.0", step: "taking exclusive mode")
        guard case let .deviceNotResponding(name, step)? = error else {
            return XCTFail("Expected deviceNotResponding, got \(String(describing: error))")
        }
        XCTAssertEqual(name, "CA CXA81 2.0")
        XCTAssertEqual(step, "taking exclusive mode")
        XCTAssertNil(HALStatus.noAnswerError(kAudioHardwareBadDeviceError, device: "CA CXA81 2.0", step: "taking exclusive mode"))
    }

    func testSameFormatComparesTheSamples() {
        let format = AudioStreamBasicDescription(
            mSampleRate: 44_100,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8,
            mFramesPerPacket: 1,
            mBytesPerFrame: 8,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 32,
            mReserved: 0
        )
        XCTAssertTrue(SampleRateManager.sameFormat(format, format))

        var otherRate = format
        otherRate.mSampleRate = 48_000
        XCTAssertFalse(SampleRateManager.sameFormat(format, otherRate))

        var otherDepth = format
        otherDepth.mBitsPerChannel = 24
        otherDepth.mBytesPerFrame = 6
        otherDepth.mBytesPerPacket = 6
        XCTAssertFalse(SampleRateManager.sameFormat(format, otherDepth))

        var float = format
        float.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked
        XCTAssertFalse(SampleRateManager.sameFormat(format, float))

        XCTAssertFalse(SampleRateManager.sameFormat(format, nil))
    }

    func testProbeAnswersWhenTheAudioServiceRuns() {
        XCTAssertTrue(AudioSystemProbe.answers(within: 5))
    }

    func testProbeNeverWaitsLongerThanAsked() {
        let started = Date()
        _ = AudioSystemProbe.answers(within: 0.001)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    }

    func testQuietWhenNothingChanges() {
        let quiet = PropertyWait.untilQuiet(AudioObjectID(kAudioObjectSystemObject), quietPeriod: 0.05, timeout: 2)
        XCTAssertTrue(quiet)
    }
}
