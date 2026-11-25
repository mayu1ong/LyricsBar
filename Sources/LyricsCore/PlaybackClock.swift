import Foundation

public struct PlaybackSample: Equatable, Sendable {
    public var position: TimeInterval
    public var sampledAt: Date
    public var isPlaying: Bool

    public init(position: TimeInterval, sampledAt: Date, isPlaying: Bool) {
        self.position = position
        self.sampledAt = sampledAt
        self.isPlaying = isPlaying
    }

    public func position(at now: Date) -> TimeInterval {
        isPlaying ? position + max(0, now.timeIntervalSince(sampledAt)) : position
    }
}

/// Decides whether a song is really playing. "Playing" from the player is only a claim (Music says so while
/// still buffering, with the position stuck, creeping or hopping once), so nothing is extrapolated until
/// the position has advanced at playback speed in two reads.
struct PlaybackVerifier {
    /// Reads closer together than this can't show whether the song moves.
    static let minInterval: TimeInterval = 0.15
    /// Position unchanged for this long: not playing (shorter is just a coarse or repeated read).
    static let stallAfter: TimeInterval = 0.4
    /// Poll faster while waiting, but not forever (e.g. a stream that never reports a position).
    static let fastPollInterval: TimeInterval = 0.25
    static let fastPollPeriod: TimeInterval = 5

    private var last: (track: Track?, position: TimeInterval, at: Date)?
    private var waitingSince: Date?
    private var advances = 0

    var isVerified: Bool { advances >= 2 }

    /// Forget everything: paused, seeked, or playback was just requested.
    mutating func reset() { self = PlaybackVerifier() }

    /// Feeds one read of the player; returns whether playback is verified.
    mutating func observe(track: Track?, position: TimeInterval, isPlaying: Bool, at now: Date) -> Bool {
        guard isPlaying else { reset(); return false }
        guard let last, last.track == track else {
            reset()
            self.last = (track, position, now)
            waitingSince = now
            return false
        }
        let wall = now.timeIntervalSince(last.at)
        let moved = position - last.position
        if abs(moved) < 0.02 {
            if wall < Self.stallAfter { return isVerified }
        } else if moved > 0, wall < Self.minInterval, moved <= wall + 0.5 {
            return isVerified
        } else if moved >= wall * 0.5, moved <= wall + 0.5 {
            advances += 1
            self.last = (track, position, now)
            return isVerified
        }
        // Stuck, creeping, or jumped (seek, repeat): start over from here.
        if isVerified { waitingSince = now }
        advances = 0
        self.last = (track, position, now)
        return false
    }

    func wantsFastPolling(at now: Date) -> Bool {
        guard !isVerified, let waitingSince else { return false }
        return now.timeIntervalSince(waitingSince) < Self.fastPollPeriod
    }
}

public enum LyricsIndex {
    /// Index of the last line whose time is <= t, or nil if t is before the first line.
    public static func current(in lines: [LyricLine], at t: TimeInterval) -> Int? {
        var lo = 0, hi = lines.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if lines[mid].time <= t { lo = mid + 1 } else { hi = mid }
        }
        return lo == 0 ? nil : lo - 1
    }
}
