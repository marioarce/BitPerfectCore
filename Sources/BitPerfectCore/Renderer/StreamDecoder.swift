import Foundation
import AudioToolbox

/// Decodes a file into a ring buffer on its own thread, so the render callback only
/// copies memory.
///
/// Disk reads, FLAC/ALAC decoding and (when the output forces it) sample rate
/// conversion all happen here, never on the real-time thread. The ring buffer holds
/// a few seconds of audio, which also covers slow reads of cloud-synced files.
///
/// Gapless playback: a second file can be queued. When the current file ends, the
/// decoder goes on with the queued one in the same buffer, so its first frame follows
/// the last frame of the current file with nothing in between. The queued file must
/// have its client format set to the same format.
///
/// Frames are counted in one sequence across files (the stream). `joinFrame` tells
/// where in that sequence the queued file starts, once the decoder has moved on to it.
///
/// Threading: `prefill`, `start`, `stop`, `queue`, `reposition` and `isRunning` are
/// called from one control thread; `queue` and `reposition` only while the decoder
/// thread is stopped. The files must not be touched elsewhere while the decoder runs.
final class StreamDecoder: @unchecked Sendable {

    /// Frames decoded per `ExtAudioFileRead` call.
    static let chunkFrames = 4096

    /// Once the buffer is full, the decoder waits until the output has played it down
    /// to this share of its capacity, then fills it up again in one go. Waking for every
    /// few milliseconds the output plays kept the 2012 Mac's processor awake about 100
    /// times a second; this way the decoder wakes a few times a second, and the buffer
    /// still holds at least half its length (one second) at all times.
    static let refillBelow = 0.5
    /// The longest the decoder sleeps in one go (seconds), so it notices a slow read,
    /// a stop or the end of the stream in good time.
    static let longestSleep = 0.5
    /// The shortest sleep (seconds), so a buffer near the mark is not polled tightly.
    static let shortestSleep = 0.02

    private var file: ExtAudioFileRef
    private var queued: ExtAudioFileRef?
    private let ring: RingBuffer
    private let bytesPerFrame: Int
    private let channels: UInt32
    /// Bytes the output plays per second, to know how long the buffer lasts.
    private let bytesPerSecond: Double
    /// Set to 1 once the file has no more frames (or a read failed) and nothing is
    /// queued after it.
    let endOfStream: AtomicInt64
    /// The stream frame where the queued file starts, set when the decoder moves on to
    /// it; -1 until then. The control thread may set it back to -1 once it has handled
    /// the change: the decoder only writes it when it takes a queued file, and a file
    /// can only be queued while the decoder thread is stopped.
    let joinFrame = AtomicInt64(-1)
    /// Frames written to the ring so far, in the stream's sequence. Only the decoder
    /// thread changes it while running.
    private var framesWritten: Int64
    private let stopRequested = AtomicInt64(0)
    private let scratch: UnsafeMutableRawPointer
    private var thread: Thread?
    private let exited = DispatchSemaphore(value: 0)
    private let wake = DispatchSemaphore(value: 0)

    /// Measures the left and right levels of what is decoded while `metering` is 1, for
    /// a level display. Nil when the format can't be measured.
    private let levelMeter: LevelMeter?
    private let metering: AtomicInt64?

    /// The last read error, if any. Written by the decoder thread, read after `stop`.
    private(set) var readError: OSStatus = noErr

    /// - Parameters:
    ///   - file: An open file with its client format already set.
    ///   - format: That client format (packed, interleaved PCM).
    ///   - ring: The buffer to fill; its capacity must be a whole number of frames.
    ///   - endOfStream: Set to 1 when the file is fully decoded and nothing follows it.
    ///   - startFrame: The stream frame of the file's current read position.
    ///   - levelMeter: Where decoded audio's levels go, while `metering` is 1.
    ///   - metering: 1 to measure levels, 0 to skip it (no cost).
    init(file: ExtAudioFileRef, format: AudioStreamBasicDescription, ring: RingBuffer, endOfStream: AtomicInt64, startFrame: Int64 = 0, levelMeter: LevelMeter? = nil, metering: AtomicInt64? = nil) {
        self.file = file
        self.levelMeter = levelMeter
        self.metering = metering
        self.ring = ring
        self.bytesPerFrame = Int(format.mBytesPerFrame)
        self.channels = format.mChannelsPerFrame
        self.bytesPerSecond = format.mSampleRate * Double(format.mBytesPerFrame)
        self.endOfStream = endOfStream
        self.framesWritten = startFrame
        self.scratch = UnsafeMutableRawPointer.allocate(
            byteCount: Self.chunkFrames * Int(format.mBytesPerFrame),
            alignment: 16
        )
    }

    deinit {
        stop()
        scratch.deallocate()
    }

    var isRunning: Bool {
        thread != nil
    }

    /// True once the decoder has moved on to the queued file.
    var hasJoinedQueuedFile: Bool {
        joinFrame.value >= 0
    }

    /// Decodes up to `frames` frames on the calling thread, so the first render callback
    /// has audio; the decoder thread fills the rest. Only while that thread is stopped.
    func prefill(frames: Int = .max) {
        precondition(thread == nil, "prefill while the decoder thread runs")
        decodeWhileThereIsRoom(limit: frames)
    }

    /// Queues `next` to be decoded right after the current file, replacing any file
    /// queued before; nil clears it. Only while the decoder thread is stopped, and only
    /// before the decoder has moved on to a queued file (after that, the caller
    /// repositions instead).
    ///
    /// If the current file was already fully decoded, decoding resumes with `next`.
    func queue(_ next: ExtAudioFileRef?) {
        precondition(thread == nil, "queue while the decoder thread runs")
        precondition(!hasJoinedQueuedFile, "queue after the decoder moved on to the queued file")
        queued = next
        if next != nil && endOfStream.value == 1 {
            endOfStream.value = 0
        }
    }

    /// Makes `file` the file being decoded, from its current read position, which is
    /// `streamFrame` in the stream's sequence, and queues `next` after it. A seek uses
    /// it after emptying the ring buffer. Only while the decoder thread is stopped.
    func reposition(file: ExtAudioFileRef, streamFrame: Int64, next: ExtAudioFileRef?) {
        precondition(thread == nil, "reposition while the decoder thread runs")
        self.file = file
        queued = next
        framesWritten = streamFrame
        joinFrame.value = -1
        readError = noErr
        endOfStream.value = 0
    }

    /// Starts the decoder thread.
    func start() {
        guard thread == nil else { return }
        stopRequested.value = 0
        let thread = Thread { [self] in
            self.run()
        }
        thread.name = "BitPerfectCore.StreamDecoder"
        thread.qualityOfService = .userInteractive
        self.thread = thread
        thread.start()
    }

    /// Stops the decoder thread and waits for it to exit. The decoder can then be
    /// prefilled and started again, which is what a seek does.
    func stop() {
        guard thread != nil else { return }
        stopRequested.value = 1
        wake.signal()
        exited.wait()
        thread = nil
        // Clear the request, or the prefill before the next start would decode nothing
        // and the first callbacks after a seek would run dry
        stopRequested.value = 0
    }

    private func run() {
        while stopRequested.value == 0 {
            if ring.readable <= refillMark {
                decodeWhileThereIsRoom()
            }
            // The render thread never signals (that would not be real-time safe), so
            // the decoder sleeps until the buffer has played down to the mark; `stop`
            // wakes it at once
            _ = wake.wait(timeout: .now() + sleepUntilRefill())
        }
        exited.signal()
    }

    /// Bytes in the buffer at or below which the decoder fills it up again.
    private var refillMark: Int {
        Int(Double(ring.capacity) * Self.refillBelow)
    }

    /// How long until the buffer has played down to the refill mark, within
    /// `shortestSleep...longestSleep`; the longest once the stream is done.
    private func sleepUntilRefill() -> DispatchTimeInterval {
        var seconds = Self.longestSleep
        // Once the stream is done there is nothing to decode until the decoder is
        // stopped and given more, which wakes it
        if endOfStream.value == 0 && bytesPerSecond > 0 {
            let above = Double(ring.readable - refillMark)
            seconds = min(max(above / bytesPerSecond, Self.shortestSleep), Self.longestSleep)
        }
        return .milliseconds(Int(seconds * 1000))
    }

    /// Decodes until the buffer is full, the stream ends or `limit` frames are decoded.
    /// Returns the frames decoded.
    @discardableResult
    private func decodeWhileThereIsRoom(limit: Int = .max) -> Int {
        var total = 0
        while endOfStream.value == 0 && stopRequested.value == 0 && total < limit {
            let roomFrames = min(ring.writable / bytesPerFrame, limit - total)
            guard roomFrames > 0 else { break }

            var frames = UInt32(min(roomFrames, Self.chunkFrames))
            var bufferList = AudioBufferList()
            bufferList.mNumberBuffers = 1
            bufferList.mBuffers.mNumberChannels = channels
            bufferList.mBuffers.mDataByteSize = frames * UInt32(bytesPerFrame)
            bufferList.mBuffers.mData = scratch
            let status = ExtAudioFileRead(file, &frames, &bufferList)
            if status != noErr {
                readError = status
                Log.renderer.error("Decoding stopped, ExtAudioFileRead failed: \(status)")
                frames = 0
            }
            if frames == 0 {
                // End of this file: go on with the queued one, if any
                if moveOnToQueuedFile() {
                    continue
                }
                endOfStream.value = 1
                break
            }
            // The room was checked above and only this thread writes, so it all fits.
            ring.write(scratch, count: Int(frames) * bytesPerFrame)
            // Levels for a display, from samples already in memory: a few comparisons
            // per frame on this thread, nothing on the render thread
            if let meter = levelMeter, metering?.value == 1 {
                meter.measure(scratch, frames: Int(frames), startFrame: framesWritten)
            }
            total += Int(frames)
            framesWritten += Int64(frames)
        }
        return total
    }

    /// Continues with the queued file. Returns false when nothing is queued.
    private func moveOnToQueuedFile() -> Bool {
        guard let next = queued else { return false }
        file = next
        queued = nil
        // Stored last: once the control thread sees it, this thread no longer reads
        // the previous file, so that file can be closed
        joinFrame.value = framesWritten
        return true
    }
}
