import Foundation

extension Lyrics {
    /// How early a translation line may start and still belong to the line after it.
    static let joinTolerance: TimeInterval = 0.6
    /// Give up when more of the translation than this finds no line to go with.
    static let joinMaxUnplaced = 0.2

    /// These (original) lyrics with a translation-only version's lines attached as translations.
    /// The two are split differently (one original line may be two translation lines) and timed a little
    /// apart, so each translation line goes to the line being sung when it starts; several are joined
    /// with a space. A translation over a blank line or before the first line has nowhere to go.
    /// nil when too much of it has nowhere to go.
    public func mergingTranslation(from t: Lyrics) -> Lyrics? {
        let translations = t.lines.filter { !$0.text.isEmpty }
        guard !translations.isEmpty, !lines.isEmpty else { return nil }
        var joined: [Int: [String]] = [:]
        var unplaced = 0
        for tr in translations {
            guard let i = LyricsIndex.current(in: lines, at: tr.time + Self.joinTolerance), !lines[i].text.isEmpty else {
                unplaced += 1
                continue
            }
            joined[i, default: []].append(tr.text)
        }
        guard !joined.isEmpty, Double(unplaced) <= Double(translations.count) * Self.joinMaxUnplaced else { return nil }
        var out = self
        for (i, texts) in joined { out.lines[i].translation = texts.joined(separator: " ") }
        return out
    }
}
