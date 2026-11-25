import Foundation

public struct Candidate: Equatable, Sendable {
    public var id: String
    public var title: String
    public var artists: [String]
    public var duration: TimeInterval
    public var source: LyricsSourceID

    public init(id: String, title: String, artists: [String], duration: TimeInterval, source: LyricsSourceID) {
        self.id = id
        self.title = title
        self.artists = artists
        self.duration = duration
        self.source = source
    }
}

public enum Matcher {
    private static let artistSeparators = try! NSRegularExpression(
        pattern: #"\s*(?:&|,|，|、|/|;|\sand\s|\sx\s|\sfeat\.?\s|\sft\.?\s)\s*"#, options: .caseInsensitive)

    static func splitArtists(_ s: String) -> [String] {
        let marker = "\u{1F}"
        let replaced = artistSeparators.stringByReplacingMatches(
            in: s, range: NSRange(s.startIndex..., in: s), withTemplate: marker)
        return replaced.components(separatedBy: marker).map(TextNormalize.normalize).filter { !$0.isEmpty }
    }

    public static func artistMatches(_ c: Candidate, _ t: Track) -> Bool {
        let trackArtists = splitArtists(t.artist)
        let candArtists = c.artists.flatMap(splitArtists)
        return trackArtists.contains { a in
            candArtists.contains { b in a.contains(b) || b.contains(a) }
        }
    }

    /// nil means the candidate is rejected (title does not match).
    public static func score(_ c: Candidate, for t: Track) -> Double? {
        let ct = TextNormalize.normalize(c.title)
        let tt = TextNormalize.normalize(t.title)
        guard !ct.isEmpty, !tt.isEmpty else { return nil }
        var score: Double
        if ct == tt { score = 3 } else if ct.contains(tt) || tt.contains(ct) { score = 2 } else { return nil }
        if artistMatches(c, t) { score += 3 }
        let delta = abs(c.duration - t.duration)
        if delta > 3 { score -= 5 }
        score -= delta * 0.1
        return score
    }
}
