import Foundation

/// When the panel needs redrawing. It shows the current lyric line with its neighbours and an "m:ss"
/// clock, so it changes only when a line starts and when the rounded second flips. Redrawing on a
/// fixed fast timer re-laid out and re-measured the whole popover each time (~18% CPU while open).
public enum PanelSchedule {
    /// Now, then each later line's start while playback advances.
    public static func lineChanges(lines: [LyricLine], position: TimeInterval, isAdvancing: Bool, now: Date) -> [Date] {
        guard isAdvancing else { return [now] }
        return [now] + lines.lazy.filter { $0.time > position }.map { now.addingTimeInterval($0.time - position) }
    }

    /// The next moment the rounded clock changes: the position reaching the next x.5.
    public static func secondFlip(position: TimeInterval, now: Date) -> Date {
        now.addingTimeInterval((position + 0.5).rounded(.down) + 0.5 - position)
    }
}
