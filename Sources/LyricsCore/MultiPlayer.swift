import Foundation

/// Picks which running player the app follows.
public enum PlayerChooser {
    /// - The playing player wins; if several play, keep the current one (no flip-flopping).
    /// - If none play, keep the current one while it's still running with a track.
    /// - Otherwise the first running player that has a track.
    public static func choose(_ players: [(id: String, snapshot: PlayerSnapshot?)], previous: String?) -> String? {
        let running = players.filter { $0.snapshot?.track != nil }
        let playing = running.filter { $0.snapshot?.isPlaying == true }
        if !playing.isEmpty {
            if let previous, playing.contains(where: { $0.id == previous }) { return previous }
            return playing[0].id
        }
        if let previous, running.contains(where: { $0.id == previous }) { return previous }
        return running.first?.id
    }
}

/// Several players behind one reader/control: reads all, follows the chosen one, sends commands to it.
public final class MultiPlayer: PlayerReader, PlayerControl, @unchecked Sendable {
    public typealias Entry = (id: String, reader: PlayerReader, control: PlayerControl)
    private let entries: [Entry]
    private let lock = NSLock()
    private var currentID: String?

    public init(_ entries: [Entry]) { self.entries = entries }

    public func read() async -> PlayerSnapshot? {
        var snapshots: [(id: String, snapshot: PlayerSnapshot?)] = []
        for e in entries { snapshots.append((e.id, await e.reader.read())) }
        let previous = lock.withLock { currentID }
        let chosen = PlayerChooser.choose(snapshots, previous: previous)
        lock.withLock { currentID = chosen }
        guard let chosen else {
            // Nothing with a track: report "running, nothing loaded" if any player runs, else not running.
            return snapshots.contains { $0.snapshot != nil } ? PlayerSnapshot(track: nil, position: 0, isPlaying: false) : nil
        }
        return snapshots.first { $0.id == chosen }?.snapshot ?? nil
    }

    private var current: PlayerControl? {
        let id = lock.withLock { currentID }
        return entries.first { $0.id == id }?.control
    }

    public func playPause() async { await current?.playPause() }
    public func nextTrack() async { await current?.nextTrack() }
    public func previousTrack() async { await current?.previousTrack() }
    public func seek(to position: TimeInterval) async { await current?.seek(to: position) }
    public func artwork() async -> Data? { await current?.artwork() }
}
