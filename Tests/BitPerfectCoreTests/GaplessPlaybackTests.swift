import XCTest
import Combine
@testable import BitPerfectCore

/// Plays tracks one after another on the default output, with short files of digital
/// silence. Tracks at the device's current rate follow with no gap; a track at another
/// rate follows after the output is reconfigured. Skipped when there is no default
/// output. The bit-exact join itself is covered by `StreamDecoderTests`.
final class GaplessPlaybackTests: XCTestCase {

    private var directory: URL!
    private var cancellables = Set<AnyCancellable>()

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GaplessPlaybackTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        cancellables.removeAll()
        if let directory = directory {
            try? FileManager.default.removeItem(at: directory)
        }
        try super.tearDownWithError()
    }

    func testATrackOfTheSameFormatFollowsWithNoGap() throws {
        let rate = try currentRate()
        let first = try silence("first", sampleRate: rate, seconds: 0.5)
        let second = try silence("second", sampleRate: rate, seconds: 0.5)
        let engine = BitPerfectEngine()
        let events = record(engine)
        let finished = expectFinished(engine)

        XCTAssertNil(play(engine, first))
        try engine.setNextTrack(url: second)
        XCTAssertEqual(engine.nextTrackURL, second)
        wait(for: [finished], timeout: 5)

        XCTAssertEqual(events.log, ["playing", "started first", "gapless second", "finished"],
                       "the output keeps playing from one track into the next")
    }

    func testTheNextTrackStartsAtItsBeginning() throws {
        let rate = try currentRate()
        let first = try silence("first", sampleRate: rate, seconds: 0.4)
        let second = try silence("second", sampleRate: rate, seconds: 2)
        let engine = BitPerfectEngine()
        let changed = expectation(description: "the second track starts")
        engine.trackChangePublisher
            .filter { $0.transition == .gapless }
            .sink { _ in changed.fulfill() }
            .store(in: &cancellables)

        XCTAssertNil(play(engine, first))
        try engine.setNextTrack(url: second)
        wait(for: [changed], timeout: 5)

        XCTAssertEqual(engine.currentTrackURL, second)
        XCTAssertNil(engine.nextTrackURL, "the next track is now the current one")
        XCTAssertEqual(engine.duration, 2, accuracy: 0.01, "the duration is the second track's")
        XCTAssertLessThan(engine.currentTime, 0.5, "the position counts from the second track's start")
        XCTAssertNotNil(engine.playbackStatus)
        engine.stop()
    }

    func testATrackAtAnotherRateFollowsAfterTheOutputIsReconfigured() throws {
        let device = try requireDefaultOutputDevice()
        let rate = try currentRate()
        guard let otherRate = device.supportedSampleRates.sorted().first(where: { abs($0 - rate) > 1 }) else {
            throw XCTSkip("The default output offers only one sample rate")
        }
        defer { try? SampleRateManager().matchDeviceRate(device: device, to: rate) }
        let first = try silence("first", sampleRate: rate, seconds: 0.4)
        let second = try silence("second", sampleRate: otherRate, seconds: 0.4)
        let engine = BitPerfectEngine()
        let events = record(engine)
        let finished = expectFinished(engine)

        XCTAssertNil(play(engine, first))
        try engine.setNextTrack(url: second)
        wait(for: [finished], timeout: 8)

        XCTAssertEqual(events.log, ["playing", "started first", "playing", "reconfigured second", "finished"])
    }

    func testSeekingBackAfterTheNextTrackIsBufferedKeepsItNext() throws {
        let rate = try currentRate()
        // Shorter than the decode-ahead buffer, so the second track is decoded at once
        let first = try silence("first", sampleRate: rate, seconds: 1)
        let second = try silence("second", sampleRate: rate, seconds: 0.4)
        let engine = BitPerfectEngine()
        let events = record(engine)
        let finished = expectFinished(engine)

        XCTAssertNil(play(engine, first))
        try engine.setNextTrack(url: second)
        spin(0.3)
        try engine.seek(to: 0.1)

        XCTAssertEqual(engine.currentTrackURL, first)
        wait(for: [finished], timeout: 6)
        XCTAssertEqual(events.log, ["playing", "started first", "gapless second", "finished"])
    }

    func testClearingTheNextTrackEndsPlaybackAfterTheCurrentOne() throws {
        let rate = try currentRate()
        let first = try silence("first", sampleRate: rate, seconds: 0.6)
        let second = try silence("second", sampleRate: rate, seconds: 0.4)
        let engine = BitPerfectEngine()
        let events = record(engine)
        let finished = expectFinished(engine)

        XCTAssertNil(play(engine, first))
        try engine.setNextTrack(url: second)
        spin(0.2)
        try engine.setNextTrack(url: nil)
        wait(for: [finished], timeout: 5)

        XCTAssertEqual(events.log, ["playing", "started first", "finished"])
        XCTAssertNil(engine.nextTrackURL)
    }

    func testTheNextTrackIsQueuedAgainWhenPlaybackResumesAfterALongPause() throws {
        let rate = try currentRate()
        let first = try silence("first", sampleRate: rate, seconds: 0.6)
        let second = try silence("second", sampleRate: rate, seconds: 0.4)
        let engine = BitPerfectEngine()
        engine.exclusiveReleaseDelay = 0.1
        let events = record(engine)
        let finished = expectFinished(engine)

        XCTAssertNil(play(engine, first))
        try engine.setNextTrack(url: second)
        engine.pause()
        spin(0.4)
        XCTAssertNil(engine.playbackStatus, "the output is released")
        try engine.resume()
        wait(for: [finished], timeout: 5)

        XCTAssertEqual(events.log, ["playing", "started first", "paused", "playing", "gapless second", "finished"])
    }

    func testAnUnsupportedNextTrackIsRefused() throws {
        let text = directory.appendingPathComponent("notes.txt")
        try Data("not audio".utf8).write(to: text)
        let engine = BitPerfectEngine()

        XCTAssertThrowsError(try engine.setNextTrack(url: text)) { error in
            guard case BitPerfectError.unsupportedFormat = error else {
                return XCTFail("unexpected error: \(error)")
            }
        }
        XCTAssertNil(engine.nextTrackURL)
    }

    // MARK: - Helpers

    /// What the engine reported, in order: states (without "stopped") and track changes.
    private final class EventLog {
        var log: [String] = []
    }

    private func record(_ engine: BitPerfectEngine) -> EventLog {
        let events = EventLog()
        engine.statePublisher
            .sink { state in
                switch state {
                case .playing: events.log.append("playing")
                case .paused: events.log.append("paused")
                case .finished: events.log.append("finished")
                case .stopped: break
                }
            }
            .store(in: &cancellables)
        engine.trackChangePublisher
            .sink { change in
                let name = change.url.deletingPathExtension().lastPathComponent
                switch change.transition {
                case .started: events.log.append("started \(name)")
                case .gapless: events.log.append("gapless \(name)")
                case .reconfigured: events.log.append("reconfigured \(name)")
                }
            }
            .store(in: &cancellables)
        return events
    }

    private func currentRate() throws -> Double {
        let device = try requireDefaultOutputDevice()
        return (try? SampleRateManager().getCurrentSampleRate(device: device)) ?? 48_000
    }

    private func silence(_ name: String, sampleRate: Double, seconds: Double) throws -> URL {
        try AudioFixtureFactory.make(
            .wav,
            sampleRate: sampleRate,
            bitDepth: 16,
            frames: Int(sampleRate * seconds),
            silent: true,
            name: name,
            in: directory
        ).url
    }

    private func play(_ engine: BitPerfectEngine, _ url: URL) -> Error? {
        var result: Error?
        engine.play(url: url) { result = $0 }
        return result
    }

    private func expectFinished(_ engine: BitPerfectEngine) -> XCTestExpectation {
        let finished = expectation(description: "the engine reports the end of the last track")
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

    /// Runs the main run loop, where the engine's timers and notifications arrive.
    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }
}
