import Foundation

/// An LRC without a blank marker doesn't say when the line before an instrumental break stops being
/// sung. Another source's timeline may: its blank marker is borrowed for those lines, and nothing else.
extension Lyrics {
    /// How far apart the two sources' line starts may be to count as the same line.
    static let anchorTolerance: TimeInterval = 0.5

    /// Sets `sungUntil` on every line whose end would be estimated, where `other` has both that line's
    /// and the next line's start, and a blank marker leading up to the next line.
    func borrowingBreaks(from other: Lyrics, trackDuration: TimeInterval) -> Lyrics {
        guard let first = Intro(lines: lines).firstLyric else { return self }
        let timing = LineTiming(lines: lines, trackDuration: trackDuration)
        var result = self
        for i in first..<(lines.count - 1) where lines[i].sungUntil == nil && !lines[i + 1].text.isEmpty {
            let start = lines[i].time, next = lines[i + 1].time
            guard timing.end(of: i) < next else { continue } // not estimated
            if let marker = other.breakStart(from: start, to: next) { result.lines[i].sungUntil = marker }
        }
        return result
    }

    /// The first of the blank lines directly before the line at `next`.
    private func breakStart(from start: TimeInterval, to next: TimeInterval) -> TimeInterval? {
        guard let from = sungLine(at: start), let to = sungLine(at: next), from < to else { return nil }
        var marker = to
        while marker - 1 > from, lines[marker - 1].text.isEmpty { marker -= 1 }
        guard marker < to, lines[marker].time > start, lines[marker].time < next else { return nil }
        let time = lines[marker].time
        // A placeholder only counts when the line before it is short enough to be sung right up to it.
        if lines[to].time - time < LineTiming.placeholderGap, time - lines[marker - 1].time > LineTiming.minGap { return nil }
        return time
    }

    private func sungLine(at time: TimeInterval) -> Int? {
        lines.indices
            .filter { !lines[$0].text.isEmpty && abs(lines[$0].time - time) <= Self.anchorTolerance }
            .min { abs(lines[$0].time - time) < abs(lines[$1].time - time) }
    }
}
