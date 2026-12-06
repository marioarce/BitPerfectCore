import Foundation
import AudioToolbox

/// Decodes a file into a ring buffer on its own thread, so the render callback only
/// copies memory.
///
/// Disk reads, FLAC/ALAC decoding and (when the output forces it) sample rate
/// conversion all happen here, never on the real-time thread. The ring buffer holds
/// a few seconds of audio, which also covers slow reads of cloud-synced files.
///
/// Threading: `prefill`, `start`, `stop` and `isRunning` are called from one control
/// thread. The file must not be touched elsewhere while the decoder runs.
final class StreamDecoder: @unchecked Sendable {

    /// Frames decoded per `ExtAudioFileRead` call.
    static let chunkFrames = 4096

    private let file: ExtAudioFileRef
    private let ring: RingBuffer
    private let bytesPerFrame: Int
    private let channels: UInt32
    /// Set to 1 once the file has no more frames (or a read failed).
    let endOfStream: AtomicInt64
    private let stopRequested = AtomicInt64(0)
    private let scratch: UnsafeMutableRawPointer
    private var thread: Thread?
    private let exited = DispatchSemaphore(value: 0)
    private let wake = DispatchSemaphore(value: 0)

    /// The last read error, if any. Written by the decoder thread, read after `stop`.
    private(set) var readError: OSStatus = noErr

    /// - Parameters:
    ///   - file: An open file with its client format already set.
    ///   - format: That client format (packed, interleaved PCM).
    ///   - ring: The buffer to fill; its capacity must be a whole number of frames.
    ///   - endOfStream: Set to 1 when the file is fully decoded.
    init(file: ExtAudioFileRef, format: AudioStreamBasicDescription, ring: RingBuffer, endOfStream: AtomicInt64) {
        self.file = file
        self.ring = ring
        self.bytesPerFrame = Int(format.mBytesPerFrame)
        self.channels = format.mChannelsPerFrame
        self.endOfStream = endOfStream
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

    /// Decodes up to `frames` frames on the calling thread, so the first render callback
    /// has audio; the decoder thread fills the rest. Only while that thread is stopped.
    func prefill(frames: Int = .max) {
        precondition(thread == nil, "prefill while the decoder thread runs")
        decodeWhileThereIsRoom(limit: frames)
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
            let decoded = decodeWhileThereIsRoom()
            if decoded == 0 {
                // The buffer is full or the file is done: check again shortly. The render
                // thread never signals (that would not be real-time safe), so this polls.
                _ = wake.wait(timeout: .now() + .milliseconds(10))
            }
        }
        exited.signal()
    }

    /// Decodes until the buffer is full, the file ends or `limit` frames are decoded.
    /// Returns the frames decoded.
    @discardableResult
    private func decodeWhileThereIsRoom(limit: Int = .max) -> Int {
        var total = 0
        while endOfStream.value == 0 && stopRequested.value == 0 && total < limit {
            let roomFrames = min(ring.writable / bytesPerFrame, limit - total)
            guard roomFrames > 0 else { break }

            var frames = UInt32(min(roomFrames, Self.chunkFrames))
            // Filled field by field: this module has its own type named AudioBuffer
            var bufferList = AudioBufferList()
            bufferList.mNumberBuffers = 1
            bufferList.mBuffers.mNumberChannels = channels
            bufferList.mBuffers.mDataByteSize = frames * UInt32(bytesPerFrame)
            bufferList.mBuffers.mData = scratch
            let status = ExtAudioFileRead(file, &frames, &bufferList)
            if status != noErr {
                readError = status
                Log.renderer.error("Decoding stopped, ExtAudioFileRead failed: \(status)")
                endOfStream.value = 1
                break
            }
            if frames == 0 {
                endOfStream.value = 1
                break
            }
            // The room was checked above and only this thread writes, so it all fits.
            ring.write(scratch, count: Int(frames) * bytesPerFrame)
            total += Int(frames)
        }
        return total
    }
}
