import Foundation

/// A track that started playing, and how it started.
public struct TrackChange: Equatable {

    /// How a track started.
    public enum Transition: Equatable {
        /// Started with `play(url:)`, or played again after it ended.
        case started
        /// Followed the previous track with no gap: both read into the same samples, so
        /// the output kept running and its first sample came right after the last one
        /// of the previous track.
        case gapless
        /// Followed the previous track after the output was reconfigured for its format
        /// (for example another sample rate or bit depth), with a short silence between
        /// the two. The playback status reports the new format.
        case reconfigured
    }

    public let url: URL
    public let transition: Transition

    public init(url: URL, transition: Transition) {
        self.url = url
        self.transition = transition
    }
}
