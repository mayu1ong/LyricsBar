import AppKit
import LyricsCore

/// Reads Music.app via AppleScript. NSAppleScript must run on the main thread (it hangs on background queues).
final class MusicReader: PlayerReader, @unchecked Sendable {
    static let bundleID = "com.apple.Music"
    private var script: NSAppleScript?

    private static let source = """
    with timeout of 1 second
    tell application "Music"
        set pState to (player state as string)
        if pState is "stopped" then return {pState}
        try
            set pPos to player position
            set t to current track
            return {pState, pPos, (name of t), (artist of t), (album of t), (duration of t)}
        on error
            return {pState}
        end try
    end tell
    end timeout
    """

    /// Where the current track comes from. Asked once per song: it costs two Apple Events on the main thread.
    private static let originSource = """
    with timeout of 1 second
    tell application "Music"
        set t to current track
        set cStatus to ""
        set isURL to (class of t is URL track)
        try
            if not isURL then set cStatus to (cloud status of t as string)
        end try
        return {(name of t), isURL, cStatus}
    end tell
    end timeout
    """
    private var originScript: NSAppleScript?
    private var origin: (song: [String], fromCatalogue: Bool)?

    /// false for the user's own files, and when Music couldn't tell.
    @MainActor private func isFromCatalogue(title: String, artist: String, album: String) -> Bool {
        let song = [title, artist, album]
        if let origin, origin.song == song { return origin.fromCatalogue }
        if originScript == nil { originScript = NSAppleScript(source: Self.originSource) }
        var err: NSDictionary?
        guard let r = originScript?.executeAndReturnError(&err), err == nil, r.numberOfItems >= 3,
              r.atIndex(1)?.stringValue == title else { return false } // failed or the song just changed: ask again
        let fromCatalogue = AppleCatalog.lists(isURLTrack: r.atIndex(2)?.booleanValue ?? false,
                                               cloudStatus: r.atIndex(3)?.stringValue ?? "")
        origin = (song, fromCatalogue)
        return fromCatalogue
    }

    @MainActor private lazy var light = LightRead(app: "Music")
    @MainActor private var planner = ReadPlanner()
    /// The song of the last full read, returned with light reads.
    @MainActor private var lastTrack: Track?

    /// Music posted `com.apple.Music.playerInfo` (song changed, paused or resumed).
    @MainActor func notified() { planner.notified(at: Date()) }

    func read() async -> PlayerSnapshot? {
        // Never send Apple Events when Music is not running — that would relaunch it.
        guard Self.isRunning else {
            await MainActor.run { self.planner.reset() }
            return nil
        }
        return await MainActor.run { self.run() }
    }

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
        if script == nil {
            let s = NSAppleScript(source: Self.source)
            var err: NSDictionary?
            s?.compileAndReturnError(&err)
            guard err == nil else { return PlayerSnapshot(track: nil, position: 0, isPlaying: false) }
            script = s
        }
        var err: NSDictionary?
        guard let result = script?.executeAndReturnError(&err), err == nil else {
            return PlayerSnapshot(track: nil, position: 0, isPlaying: false)
        }
        let state = result.atIndex(1)?.stringValue ?? "stopped"
        let isPlaying = state == "playing"
        guard result.numberOfItems >= 6 else {
            return PlayerSnapshot(track: nil, position: 0, isPlaying: false)
        }
        let title = result.atIndex(3)?.stringValue ?? ""
        let artist = result.atIndex(4)?.stringValue ?? ""
        let album = result.atIndex(5)?.stringValue ?? ""
        let track = Track(title: title, artist: artist, album: album,
                          duration: result.atIndex(6)?.doubleValue ?? 0,
                          isAppleMusic: !title.isEmpty && isFromCatalogue(title: title, artist: artist, album: album))
        return PlayerSnapshot(track: track.title.isEmpty ? nil : track,
                              position: result.atIndex(2)?.doubleValue ?? 0, isPlaying: isPlaying)
    }
}

extension MusicReader: PlayerControl {
    func playPause() async { await command("playpause") }
    func nextTrack() async { await command("next track") }
    func previousTrack() async { await command("previous track") }

    func seek(to position: TimeInterval) async {
        // Milliseconds as an integer: a decimal literal would depend on locale-free formatting.
        await command("set player position to (\(Int((max(position, 0) * 1000).rounded())) / 1000)")
    }

    func artwork() async -> Data? {
        guard Self.isRunning else { return nil }
        return await MainActor.run {
            let source = """
            with timeout of 2 seconds
            tell application "Music"
                if (count of artworks of current track) is 0 then return missing value
                return raw data of artwork 1 of current track
            end tell
            end timeout
            """
            var err: NSDictionary?
            guard let result = NSAppleScript(source: source)?.executeAndReturnError(&err), err == nil,
                  result.descriptorType != typeType /* missing value */ else { return nil }
            let data = result.data
            return data.isEmpty ? nil : data
        }
    }

    /// Asks only about this app: scanning `runningApplications` and reading each one's `bundleIdentifier`
    /// costs a round trip to launchservicesd per app (~0.4 ms for every poll).
    static var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    /// Sends a one-line command to Music (never launches it).
    private func command(_ line: String) async {
        guard Self.isRunning else { return }
        await MainActor.run {
            var err: NSDictionary?
            _ = NSAppleScript(source: "with timeout of 1 second\ntell application \"Music\" to \(line)\nend timeout")?
                .executeAndReturnError(&err)
        }
    }
}
