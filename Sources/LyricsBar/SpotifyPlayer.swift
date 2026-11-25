import AppKit
import LyricsCore

/// Reads and controls Spotify through its AppleScript dictionary. Never launches Spotify.
/// Notes on Spotify's dictionary: `duration` is in milliseconds; artwork is a URL, not image data.
final class SpotifyPlayer: PlayerReader, PlayerControl, @unchecked Sendable {
    static let bundleID = "com.spotify.client"
    private var script: NSAppleScript?
    private var artworkURL: String?

    private static let source = """
    with timeout of 1 second
    tell application "Spotify"
        set pState to (player state as string)
        if pState is "stopped" then return {pState}
        try
            set pPos to player position
            set t to current track
            return {pState, pPos, (name of t), (artist of t), (album of t), (duration of t), (artwork url of t)}
        on error
            return {pState}
        end try
    end tell
    end timeout
    """

    /// Asks only about this app: scanning `runningApplications` and reading each one's `bundleIdentifier`
    /// costs a round trip to launchservicesd per app (~0.4 ms for every poll).
    static var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    @MainActor private lazy var light = LightRead(app: "Spotify")
    @MainActor private var planner = ReadPlanner()
    /// The song of the last full read, returned with light reads.
    @MainActor private var lastTrack: Track?

    func read() async -> PlayerSnapshot? {
        guard Self.isRunning else {
            await MainActor.run { self.planner.reset() }
            return nil
        }
        return await MainActor.run { self.run() } // NSAppleScript hangs off the main thread
    }

    /// No notification is used for Spotify: a new song is found by its position jumping back, or by the
    /// periodic full read.
    @MainActor private func run() -> PlayerSnapshot? {
        let now = Date()
        if let snap = light.snapshot(track: lastTrack, planner: &planner, now: now) {
            if snap.track == nil { lastTrack = nil }
            return snap
        }
        let snap = fullRead()
        lastTrack = snap.track
        planner.didFullRead(hasTrack: snap.track != nil, position: snap.position, at: now)
        return snap
    }

    @MainActor private func fullRead() -> PlayerSnapshot {
        let idle = PlayerSnapshot(track: nil, position: 0, isPlaying: false)
        if script == nil {
            let s = NSAppleScript(source: Self.source)
            var err: NSDictionary?
            s?.compileAndReturnError(&err)
            guard err == nil else { return idle }
            script = s
        }
        var err: NSDictionary?
        guard let r = script?.executeAndReturnError(&err), err == nil, r.numberOfItems >= 6 else { return idle }
        let track = Track(title: r.atIndex(3)?.stringValue ?? "",
                          artist: r.atIndex(4)?.stringValue ?? "",
                          album: r.atIndex(5)?.stringValue ?? "",
                          duration: (r.atIndex(6)?.doubleValue ?? 0) / 1000)
        artworkURL = r.numberOfItems >= 7 ? r.atIndex(7)?.stringValue : nil
        return PlayerSnapshot(track: track.title.isEmpty ? nil : track,
                              position: r.atIndex(2)?.doubleValue ?? 0,
                              isPlaying: r.atIndex(1)?.stringValue == "playing")
    }

    func playPause() async { await command("playpause") }
    func nextTrack() async { await command("next track") }
    func previousTrack() async { await command("previous track") }
    func seek(to position: TimeInterval) async {
        await command("set player position to (\(Int((max(position, 0) * 1000).rounded())) / 1000)")
    }

    func artwork() async -> Data? {
        // The URL is captured by the latest read(); fetch it over the network.
        guard let s = await MainActor.run(body: { artworkURL }), let url = URL(string: s),
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    private func command(_ line: String) async {
        guard Self.isRunning else { return }
        await MainActor.run {
            var err: NSDictionary?
            _ = NSAppleScript(source: "with timeout of 1 second\ntell application \"Spotify\" to \(line)\nend timeout")?
                .executeAndReturnError(&err)
        }
    }
}
