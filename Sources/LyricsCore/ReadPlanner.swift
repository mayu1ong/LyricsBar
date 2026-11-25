import Foundation

/// Decides when a player read must ask for everything (state, position, title, artist, album, duration)
/// and when state + position is enough. Every property is a separate Apple Event: the full read costs
/// ~49 ms of blocked main thread and ~5 ms CPU on each side, state + position ~14 ms and ~1.3 ms.
///
/// The song only needs asking for when it may have changed:
/// - nothing known yet (start, player just opened, stopped, a read failed);
/// - the player said so (Music's playerInfo notification: song change, pause, play — not seeks), once
///   its burst has settled, since the first post often still carries the old state;
/// - the position jumped back (next song by hand or at the end, repeat), seen by a light read;
/// - every `fullReadEvery` seconds anyway, in case a notification was missed.
public struct ReadPlanner: Sendable {
    public static let fullReadEvery: TimeInterval = 10
    /// The player posts 2–3 notifications within ~1 s; read once they have stopped for this long.
    public static let settle: TimeInterval = 0.3
    /// Falling back further than this is not read jitter.
    public static let jumpBack: TimeInterval = 1

    private var lastFullRead: Date?
    private var hasTrack = false
    private var lastPosition: TimeInterval = 0
    private var notifiedAt: Date?

    public init() {}

    /// Forget the song: the player quit or a read failed.
    public mutating func reset() { self = ReadPlanner() }

    /// The player posted that something changed.
    public mutating func notified(at now: Date) { notifiedAt = now }

    public func wantsFullRead(at now: Date) -> Bool {
        guard hasTrack, let lastFullRead else { return true }
        if let notifiedAt, now.timeIntervalSince(notifiedAt) >= Self.settle { return true }
        return now.timeIntervalSince(lastFullRead) >= Self.fullReadEvery
    }

    /// Whether a light read's position fits the song read last (else read it all).
    public func lightReadIsEnough(position: TimeInterval) -> Bool {
        position >= lastPosition - Self.jumpBack
    }

    public mutating func didFullRead(hasTrack: Bool, position: TimeInterval, at now: Date) {
        self.hasTrack = hasTrack
        lastFullRead = now
        lastPosition = position
        // A read made before the burst settled may still show the old state: keep the notification.
        if let n = notifiedAt, now.timeIntervalSince(n) >= Self.settle { notifiedAt = nil }
    }

    public mutating func didLightRead(position: TimeInterval) { lastPosition = position }
}
