import Foundation

public enum StatusDisplay: Equatable, Sendable {
    case icon
    case single(String)
    case double(String, String)
    /// "title – artist" during the intro or outro of a song that has lyrics.
    case info(String)
    /// "title – artist" because no lyrics are available (not found, or still loading).
    case noLyrics(String)
    /// Instrumental break of at least `interludeThreshold` seconds, in song time.
    case interlude(start: TimeInterval, end: TimeInterval)

    public static let interludeThreshold: TimeInterval = 8
    /// An unmarked outro switches back to the title if at least this much of the song is left.
    static let outroThreshold: TimeInterval = 5

    /// A paused song keeps showing its (frozen) line; only "no track" collapses to the icon.
    public static func make(track: Track?, lyrics: Lyrics?, position: TimeInterval, mode: LyricsMode) -> StatusDisplay {
        guard let track else { return .icon }
        let titleArtist = StatusDisplay.info("\(track.title) – \(track.artist)")
        guard let lyrics else { return .noLyrics("\(track.title) – \(track.artist)") }
        let lines = lyrics.lines
        let intro = Intro(lines: lines)
        guard let first = intro.firstLyric else { return titleArtist } // only credits / blanks
        if position < lines[first].time {
            return introDisplay(position: position, end: lines[first].time,
                                items: ["\(track.title) – \(track.artist)"] + intro.credits)
        }
        guard let i = LyricsIndex.current(in: lines, at: position) else { return titleArtist }
        let timing = LineTiming(lines: lines, trackDuration: track.duration)

        if !lines[i].text.isEmpty {
            let sungEnd = timing.end(of: i)
            if position < sungEnd { return render(lines[i], mode: mode, songHasTranslation: lyrics.hasTranslation) }
            // Past the estimated end of the line (no blank marker, or only a placeholder): the break lasts
            // until the next sung line.
            guard let next = lines[(i + 1)...].first(where: { !$0.text.isEmpty }) else { return titleArtist } // outro
            return .interlude(start: sungEnd, end: next.time)
        }

        // Blank line: an instrumental break marked in the LRC.
        let prev = lines[..<i].lastIndex { !$0.text.isEmpty }
        let next = lines[(i + 1)...].firstIndex { !$0.text.isEmpty }
        guard let prev, let next else { return titleArtist } // leading blank lines or outro
        // Several blanks in a row are one break, from the first of them.
        let start = lines[prev + 1].time, end = lines[next].time
        if end - start < interludeThreshold {
            // A placeholder after an estimated break: the dots are already up, don't flash the line back.
            if timing.isCut(prev) { return .interlude(start: timing.end(of: prev), end: end) }
            return render(lines[prev], mode: mode, songHasTranslation: lyrics.hasTranslation)
        }
        return .interlude(start: start, end: end)
    }

    /// Song-time span of the line currently on screen (the sung line, or the line held through a
    /// short break). nil when no lyric line is shown (intro, outro, interlude).
    public static func lineSpan(lyrics: Lyrics, position: TimeInterval, trackDuration: TimeInterval) -> ClosedRange<TimeInterval>? {
        let lines = lyrics.lines
        let intro = Intro(lines: lines)
        guard let first = intro.firstLyric else { return nil }
        if position < lines[first].time {
            // Intro: the current info item's time slot (nil in the dots half).
            return introSlot(position: position, end: lines[first].time, itemCount: 1 + intro.credits.count)
        }
        guard let i = LyricsIndex.current(in: lines, at: position) else { return nil }
        let timing = LineTiming(lines: lines, trackDuration: trackDuration)
        var shown = i
        if lines[i].text.isEmpty {
            guard let prev = lines[..<i].lastIndex(where: { !$0.text.isEmpty }),
                  let next = lines[(i + 1)...].firstIndex(where: { !$0.text.isEmpty }),
                  lines[next].time - lines[prev + 1].time < interludeThreshold,
                  !timing.isCut(prev) else { return nil }
            shown = prev
        } else if position >= timing.end(of: i) {
            return nil // estimated interlude / outro
        }
        let start = lines[shown].time
        return start...max(timing.end(of: shown), start)
    }

    /// The next moment after `position` at which `make` may answer differently: the next entry, or a
    /// computed one (intro slot, estimated or borrowed line end).
    static func nextChange(lyrics: Lyrics, position: TimeInterval, trackDuration: TimeInterval) -> TimeInterval? {
        let lines = lyrics.lines
        let current = LyricsIndex.current(in: lines, at: position)
        let nextEntry = (current ?? -1) + 1
        var moments: [TimeInterval] = []
        if nextEntry < lines.count { moments.append(lines[nextEntry].time) }
        let intro = Intro(lines: lines)
        if let first = intro.firstLyric {
            if position < lines[first].time {
                if let slot = introSlot(position: position, end: lines[first].time, itemCount: 1 + intro.credits.count) {
                    moments.append(slot.upperBound)
                }
            } else if let current {
                moments.append(LineTiming(lines: lines, trackDuration: trackDuration).end(of: current))
            }
        }
        return moments.filter { $0 > position }.min()
    }

    static let longIntro: TimeInterval = 10
    static let minInfoSlot: TimeInterval = 2.5

    /// Intro (before the first real lyric): song info items share the time, at least `minInfoSlot`
    /// each (later items are dropped if they don't fit). Intros over `longIntro` give the first half
    /// to the info and the second half to the interlude dots.
    private static func introDisplay(position: TimeInterval, end: TimeInterval, items: [String]) -> StatusDisplay {
        let infoSpan = end > longIntro ? end / 2 : end
        if position >= infoSpan { return .interlude(start: infoSpan, end: end) }
        let (index, _) = introSlotIndex(position: position, infoSpan: infoSpan, itemCount: items.count)
        return .info(items[index])
    }

    /// Which info item is showing and how long each slot is.
    private static func introSlotIndex(position: TimeInterval, infoSpan: TimeInterval, itemCount: Int) -> (Int, TimeInterval) {
        let count = max(1, min(itemCount, Int(infoSpan / minInfoSlot)))
        let slot = infoSpan / Double(count)
        return (min(max(Int(max(position, 0) / slot), 0), count - 1), slot)
    }

    /// Song-time slot of the intro info item at `position`, so its scrolling can finish inside it.
    private static func introSlot(position: TimeInterval, end: TimeInterval, itemCount: Int) -> ClosedRange<TimeInterval>? {
        let infoSpan = end > longIntro ? end / 2 : end
        guard position < infoSpan else { return nil }
        let (index, slot) = introSlotIndex(position: position, infoSpan: infoSpan, itemCount: itemCount)
        return (Double(index) * slot)...(Double(index + 1) * slot)
    }

    private static let creditKeywords = [
        "lyric", "words", "written", "compose", "music", "arrange", "produc", "mix", "master",
        "vocal", "chorus", "guitar", "bass", "drum", "piano", "keyboard", "string", "record", "engineer",
        "director",
    ]

    /// "作词 : 秋田ひろむ", "Composer: X" — a short label, a colon, a value. CJK labels up to 8 characters
    /// count; Latin labels must look like a credit (keyword list), so "Baby: …" lyrics don't.
    public static func isCredit(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard let colon = t.firstIndex(where: { $0 == ":" || $0 == "：" }) else { return false }
        let label = t[..<colon].trimmingCharacters(in: .whitespaces)
        let value = t[t.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        guard !label.isEmpty, !value.isEmpty, label.count <= 12 else { return false }
        if TextNormalize.containsCJK(label) { return label.count <= 8 }
        let lower = label.lowercased()
        guard lower.count <= 20 else { return false }
        return creditKeywords.contains { lower.hasPrefix($0) || lower.contains(" \($0)") }
    }

    private static func render(_ line: LyricLine, mode: LyricsMode, songHasTranslation: Bool) -> StatusDisplay {
        switch mode {
        case .original:
            return .single(line.text)
        case .translation:
            return .single(line.translation ?? line.text)
        case .both:
            guard songHasTranslation else { return .single(line.text) }
            // Translation on top, original below; a line without translation shows its original on top.
            guard let tr = line.translation else { return .double(line.text, "") }
            return .double(tr, line.text)
        }
    }

}

/// Scroll plan for a line that does not fit: rest at the start, then scroll so the end of the text
/// arrives just before the line ends.
public struct ScrollTiming: Equatable, Sendable {
    public let lineDuration: TimeInterval
    public let holdEnd: TimeInterval
    public let scrollEnd: TimeInterval

    public init(lineDuration: TimeInterval) {
        self.lineDuration = lineDuration
        holdEnd = min(1, lineDuration * 0.15)
        scrollEnd = lineDuration - min(1.0, lineDuration * 0.2)
    }
}

/// When each lyric line stops being sung. LRC only stores start times, so a line normally lasts until
/// the next entry. If the file has no blank marker for a long instrumental break, the gap is cut:
/// a gap over 10 s and over 2.5× the song's median line length is treated as one median line
/// (at least 3 s) of singing followed by a break. An end borrowed from another source replaces that
/// estimate (see BreakBorrowing).
struct LineTiming {
    static let minGap: TimeInterval = 10
    static let gapFactor: Double = 2.5
    static let minSung: TimeInterval = 3
    /// A blank closer than this to what follows it is a placeholder: alone it doesn't show where a break starts.
    static let placeholderGap: TimeInterval = 1
    /// No line is sung this long: a blank after it too close to what follows to show dots marks no break.
    static let maxSungBeforeMarker: TimeInterval = 20

    let lines: [LyricLine]
    let trackDuration: TimeInterval
    let median: TimeInterval?

    init(lines: [LyricLine], trackDuration: TimeInterval) {
        self.lines = lines
        self.trackDuration = trackDuration
        let start = Intro(lines: lines).firstLyric ?? lines.count // credits don't count as sung lines
        let gaps = lines.indices.dropLast().compactMap { i -> TimeInterval? in
            i < start || lines[i].text.isEmpty ? nil : lines[i + 1].time - lines[i].time
        }.sorted()
        median = gaps.isEmpty ? nil : gaps[gaps.count / 2]
    }

    /// End of line `i` in song time (estimated when its gap looks like an unmarked break).
    func end(of i: Int) -> TimeInterval {
        let start = lines[i].time
        let natural = i + 1 < lines.count ? lines[i + 1].time : max(trackDuration, start)
        guard let median, !lines[i].text.isEmpty else { return natural }
        if endsAtOwnMarker(i) { return natural }
        if let end = lines[i].sungUntil {
            return natural - end >= StatusDisplay.interludeThreshold ? end : natural
        }
        // An outro runs to the end of the track, also with a placeholder in front of that.
        let isOutro = !lines[(i + 1)...].contains { !$0.text.isEmpty }
        let breakEnd = isOutro ? max(natural, trackDuration) : natural
        let gap = breakEnd - start
        guard gap > Self.minGap, gap > median * Self.gapFactor else { return natural }
        let sung = max(median, Self.minSung)
        // Only cut if what remains is a real break: long enough for dots, or for the title in the outro.
        let minBreak = isOutro ? StatusDisplay.outroThreshold : StatusDisplay.interludeThreshold
        return breakEnd - (start + sung) >= minBreak ? start + sung : natural
    }

    /// Whether line `i` stops being shown before the entry after it (an estimated or borrowed break).
    func isCut(_ i: Int) -> Bool {
        i + 1 < lines.count && end(of: i) < lines[i + 1].time
    }

    private func endsAtOwnMarker(_ i: Int) -> Bool {
        guard i + 1 < lines.count, lines[i + 1].text.isEmpty else { return false }
        let following = lines[(i + 1)...].first { !$0.text.isEmpty }?.time ?? trackDuration
        let markedBreak = following - lines[i + 1].time
        if markedBreak < Self.placeholderGap { return false }
        let lineLength = lines[i + 1].time - lines[i].time
        return !(lineLength > Self.maxSungBeforeMarker && markedBreak < StatusDisplay.interludeThreshold)
    }
}


/// The leading block of a lyric file: credit lines (作词/作曲/…) and blanks before the first real lyric.
struct Intro {
    let firstLyric: Int?
    let credits: [String]

    init(lines: [LyricLine]) {
        var credits: [String] = []
        var first: Int?
        for (i, line) in lines.enumerated() where !line.text.isEmpty {
            if StatusDisplay.isCredit(line.text) { credits.append(line.text) } else { first = i; break }
        }
        self.firstLyric = first
        self.credits = credits
    }
}
