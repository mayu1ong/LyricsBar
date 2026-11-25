import AppKit
import LyricsCore

/// Player state and position only: two Apple Events instead of the full read's seven (see `ReadPlanner`).
@MainActor final class LightRead {
    private let script: NSAppleScript?

    init(app: String) {
        let s = NSAppleScript(source: """
        with timeout of 1 second
        tell application "\(app)"
            set pState to (player state as string)
            if pState is "stopped" then return {pState}
            return {pState, player position}
        end tell
        end timeout
        """)
        var err: NSDictionary?
        s?.compileAndReturnError(&err)
        script = err == nil ? s : nil
    }

    /// nil when the read failed; position nil when stopped.
    func run() -> (state: String, position: TimeInterval?)? {
        var err: NSDictionary?
        guard let r = script?.executeAndReturnError(&err), err == nil, r.numberOfItems >= 1,
              let state = r.atIndex(1)?.stringValue else { return nil }
        return (state, r.numberOfItems >= 2 ? r.atIndex(2)?.doubleValue : nil)
    }

    /// The snapshot to return without a full read, or nil when a full read is needed.
    /// Stopped is answered here too: a full read would say the same.
    func snapshot(track: Track?, planner: inout ReadPlanner, now: Date) -> PlayerSnapshot? {
        guard let track, !planner.wantsFullRead(at: now), let light = run() else { return nil }
        guard let position = light.position else {
            planner.reset()
            return PlayerSnapshot(track: nil, position: 0, isPlaying: false)
        }
        guard planner.lightReadIsEnough(position: position) else { return nil }
        planner.didLightRead(position: position)
        return PlayerSnapshot(track: track, position: position, isPlaying: light.state == "playing")
    }
}
