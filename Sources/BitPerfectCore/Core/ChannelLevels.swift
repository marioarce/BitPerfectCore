import Foundation

/// How loud the left and right channels are at the frame being played, as RMS levels
/// from 0 (silence) to 1 (a full-scale square wave).
///
/// Meant for a level display, not for measurement: each value is the RMS of about
/// 20 ms of audio, measured by the decoder thread (never the render
/// callback) and looked up at the frame the output is playing. A mono file gives the
/// same value on both sides; with more than two channels, the first two are used.
public struct ChannelLevels: Equatable, Sendable {
    public let left: Float
    public let right: Float

    public init(left: Float, right: Float) {
        self.left = left
        self.right = right
    }

    public static let silence = ChannelLevels(left: 0, right: 0)
}
