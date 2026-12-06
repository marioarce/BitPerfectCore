import Foundation
import AudioToolbox

/// A file opened with `ExtAudioFile` for playback. It is closed when released.
///
/// Threading: used from the renderer's control thread; the decoder thread reads it
/// through `ref` while the renderer keeps it alive.
final class OpenAudioFile {
    let url: URL
    let ref: ExtAudioFileRef
    /// The file's own format (`kExtAudioFileProperty_FileDataFormat`).
    let dataFormat: AudioStreamBasicDescription
    /// The file's length in client (playback) frames, once the client format is set.
    private(set) var clientFrames: Int64 = 0

    init(url: URL) throws {
        var fileRef: ExtAudioFileRef?
        var status = ExtAudioFileOpenURL(url as CFURL, &fileRef)
        guard status == noErr, let ref = fileRef else {
            throw BitPerfectError.operationFailed("Failed to open audio file: \(status)")
        }

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        status = ExtAudioFileGetProperty(ref, kExtAudioFileProperty_FileDataFormat, &size, &format)
        guard status == noErr else {
            ExtAudioFileDispose(ref)
            throw BitPerfectError.operationFailed("Failed to get file format: \(status)")
        }

        self.url = url
        self.ref = ref
        self.dataFormat = format
    }

    deinit {
        ExtAudioFileDispose(ref)
    }

    /// Sets the format the file is read in, and updates `clientFrames`.
    func setClientFormat(_ format: AudioStreamBasicDescription) throws {
        var clientFormat = format
        var status = ExtAudioFileSetProperty(
            ref,
            kExtAudioFileProperty_ClientDataFormat,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
            &clientFormat
        )
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to set client format: \(status)")
        }

        var frames: Int64 = 0
        var size = UInt32(MemoryLayout<Int64>.size)
        status = ExtAudioFileGetProperty(ref, kExtAudioFileProperty_FileLengthFrames, &size, &frames)
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to get file length: \(status)")
        }

        // The length is in the file's frames: scale it when the client rate differs
        if !RatePolicy.ratesMatch(format.mSampleRate, dataFormat.mSampleRate) {
            frames = Int64(Double(frames) * format.mSampleRate / dataFormat.mSampleRate)
        }
        clientFrames = frames
    }

    /// Moves the read position to `frame`, counted in the file's own frames.
    func seek(toFileFrame frame: Int64) throws {
        let status = ExtAudioFileSeek(ref, frame)
        guard status == noErr else {
            throw BitPerfectError.operationFailed("Failed to seek: \(status)")
        }
    }

    /// A short description of the file's format for logs, such as "96 kHz, 24-bit, 2 ch".
    var formatDescription: String {
        let bitDepth = SourceBitDepth.of(dataFormat).map { "\($0)-bit" } ?? "unknown depth"
        return "\(PlaybackStatus.formatRate(dataFormat.mSampleRate)), \(bitDepth), \(dataFormat.mChannelsPerFrame) ch"
    }
}
