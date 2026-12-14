import XCTest
import Combine
@testable import BitPerfectCore

/// Runs the engine's lifecycle on the default output with short files of digital
/// silence, at the device's current rate so the tests do not change it. Skipped when
/// there is no default output.
final class PlaybackLifecycleTests: XCTestCase {

    private var directory: URL!
    private var cancellables = Set<AnyCancellable>()

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PlaybackLifecycleTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        cancellables.removeAll()
        if let directory = directory {
            try? FileManager.default.removeItem(at: directory)
        }
        try super.tearDownWithError()
    }

    func testATrackThatPlaysToItsEndIsReportedFinished() throws {
        let (engine, url) = try makeEngineAndSilence(seconds: 0.5)
        let finished = expectFinished(engine)

        XCTAssertNil(play(engine, url))
        wait(for: [finished], timeout: 5)

        XCTAssertNil(engine.playbackStatus, "nothing is playing any more")
        XCTAssertFalse(engine.isExclusiveMode, "the output is released at the end")
        XCTAssertEqual(engine.currentTime, 0)
    }

    func testResumeAfterTheEndPlaysTheTrackAgain() throws {
        let (engine, url) = try makeEngineAndSilence(seconds: 0.5)
        let finished = expectFinished(engine)
        XCTAssertNil(play(engine, url))
        wait(for: [finished], timeout: 5)

        try engine.resume()

        XCTAssertNotNil(engine.playbackStatus)
        XCTAssertLessThan(engine.currentTime, 0.5)
        engine.stop()
    }

    func testAShortPauseKeepsTheOutput() throws {
        let (engine, url) = try makeEngineAndSilence(seconds: 3)
        engine.exclusiveReleaseDelay = 5
        XCTAssertNil(play(engine, url))
        let heldExclusive = engine.isExclusiveMode

        engine.pause()
        spin(0.3)

        XCTAssertNotNil(engine.playbackStatus, "the output is still held")
        XCTAssertEqual(engine.isExclusiveMode, heldExclusive)
        try engine.resume()
        XCTAssertEqual(engine.isExclusiveMode, heldExclusive)
        engine.stop()
    }

    func testALongPauseReleasesTheOutputAndResumeContinues() throws {
        let (engine, url) = try makeEngineAndSilence(seconds: 3)
        engine.exclusiveReleaseDelay = 0.2
        XCTAssertNil(play(engine, url))
        let heldExclusive = engine.isExclusiveMode
        spin(0.3)

        engine.pause()
        let pausedAt = engine.currentTime
        spin(0.6)

        XCTAssertNil(engine.playbackStatus, "the output is released")
        XCTAssertFalse(engine.isExclusiveMode)
        XCTAssertEqual(engine.currentTime, pausedAt, accuracy: 0.001, "the position is kept")

        try engine.resume()

        XCTAssertNotNil(engine.playbackStatus)
        XCTAssertEqual(engine.isExclusiveMode, heldExclusive, "resuming takes the output back")
        XCTAssertGreaterThanOrEqual(engine.currentTime, pausedAt - 0.001, "and continues from the same position")
        engine.stop()
    }

    func testSeekingWhileReleasedMovesTheResumePosition() throws {
        let (engine, url) = try makeEngineAndSilence(seconds: 3)
        engine.exclusiveReleaseDelay = 0.1
        XCTAssertNil(play(engine, url))
        engine.pause()
        spin(0.4)
        XCTAssertNil(engine.playbackStatus, "the output is released")

        try engine.seek(to: 2)
        XCTAssertEqual(engine.currentTime, 2, accuracy: 0.001)
        try engine.resume()
        XCTAssertGreaterThanOrEqual(engine.currentTime, 1.999)
        engine.stop()
    }

    func testAChosenOutputThatIsGonePlaysOnTheDefaultOne() throws {
        let defaultOutput = try requireDefaultOutputDevice()
        let (engine, url) = try makeEngineAndSilence(seconds: 1)
        engine.setPreferredOutput(uid: "no-such-output-\(UUID().uuidString)")

        XCTAssertNil(play(engine, url))

        XCTAssertNotNil(engine.playbackStatus)
        XCTAssertEqual(engine.outputDeviceName, defaultOutput.name)
        engine.stop()
        waitForTheDefaultOutputToReturn()
    }

    func testChoosingTheOutputInUseKeepsPlaying() throws {
        let defaultOutput = try requireDefaultOutputDevice()
        let (engine, url) = try makeEngineAndSilence(seconds: 2)
        XCTAssertNil(play(engine, url))
        spin(0.2)
        let before = engine.currentTime

        engine.setPreferredOutput(uid: defaultOutput.uid)

        XCTAssertNotNil(engine.playbackStatus, "the output is kept")
        XCTAssertGreaterThanOrEqual(engine.currentTime, before)
        engine.stop()
        waitForTheDefaultOutputToReturn()
    }

    // MARK: - Helpers

    private func makeEngineAndSilence(seconds: Double) throws -> (BitPerfectEngine, URL) {
        let device = try requireDefaultOutputDevice()
        let rate = (try? SampleRateManager().getCurrentSampleRate(device: device)) ?? 48_000
        let fixture = try AudioFixtureFactory.make(
            .wav,
            sampleRate: rate,
            bitDepth: 16,
            frames: Int(rate * seconds),
            silent: true,
            in: directory
        )
        return (BitPerfectEngine(), fixture.url)
    }

    private func play(_ engine: BitPerfectEngine, _ url: URL) -> Error? {
        var result: Error?
        engine.play(url: url) { result = $0 }
        return result
    }

    private func expectFinished(_ engine: BitPerfectEngine) -> XCTestExpectation {
        let finished = expectation(description: "the engine reports the end of the track")
        finished.assertForOverFulfill = false
        engine.statePublisher
            .sink { state in
                if state == .finished {
                    finished.fulfill()
                }
            }
            .store(in: &cancellables)
        return finished
    }

    /// Holding the output in exclusive mode moves the macOS default output away, and it
    /// comes back a moment after the output is released. The next test needs it.
    private func waitForTheDefaultOutputToReturn() {
        let deadline = Date().addingTimeInterval(2)
        while (try? AudioDeviceManager().defaultOutputDevice()) == nil, Date() < deadline {
            spin(0.05)
        }
    }

    /// Runs the main run loop, where the engine's timers and notifications arrive.
    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }
}
