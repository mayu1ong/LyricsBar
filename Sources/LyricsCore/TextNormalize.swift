import Foundation

public enum TextNormalize {
    private static let bracketPattern = try! NSRegularExpression(pattern: #"[\(（\[【][^\)）\]】]*[\)）\]】]"#)
    /// Spotify-style version suffix: "Song - Remastered 2011", "Song - Radio Edit", "Song - Live".
    private static let versionSuffixPattern = try! NSRegularExpression(
        pattern: #"\s[-–—]\s[^-–—]*\b(remaster(ed)?|live|version|edit|mix|mono|stereo|acoustic|demo|instrumental|bonus|single|deluxe)\b[^-–—]*$"#,
        options: .caseInsensitive)
    private static let featPattern = try! NSRegularExpression(pattern: #"\s(feat\.?|ft\.?|featuring)\s.*$"#, options: .caseInsensitive)

    /// Traditional→Simplified, full→half width, lowercase, strip brackets and "feat." tails, drop spaces & punctuation.
    public static func normalize(_ s: String) -> String {
        var str = s.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? s
        str = str.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? str
        str = str.lowercased()
        str = versionSuffixPattern.stringByReplacingMatches(in: str, range: NSRange(str.startIndex..., in: str), withTemplate: "")
        str = bracketPattern.stringByReplacingMatches(in: str, range: NSRange(str.startIndex..., in: str), withTemplate: "")
        str = featPattern.stringByReplacingMatches(in: str, range: NSRange(str.startIndex..., in: str), withTemplate: "")
        let kept = str.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        return String(String.UnicodeScalarView(kept))
    }

    /// "(feat. …)", "[ft. …]" and the like, one level of nested brackets allowed ("(feat. A (CV: B))").
    private static let featBracketPattern = try! NSRegularExpression(
        pattern: #"\s*[\(（\[【]\s*(?:feat|ft|featuring)(?:\.\s*|\s+)(?:[^\(\)（）\[\]【】]|[\(（][^\)）]*[\)）])*[\)）\]】]"#,
        options: .caseInsensitive)

    /// The title without its "(feat. …)" bracket, for searching: a list of singers drowns the song in the
    /// results. Other brackets (Live, Cover, …) tell versions apart and stay.
    static func withoutFeat(_ title: String) -> String {
        let short = featBracketPattern
            .stringByReplacingMatches(in: title, range: NSRange(title.startIndex..., in: title), withTemplate: "")
            .trimmingCharacters(in: .whitespaces)
        return short.isEmpty ? title : short
    }

    /// Kana or kanji (hangul is not Japanese).
    static func containsJapanese(_ s: String) -> Bool {
        s.unicodeScalars.contains { u in
            switch u.value {
            case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0xF900...0xFAFF, 0x3040...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F: true
            default: false
            }
        }
    }

    public static func containsCJK(_ s: String) -> Bool {
        s.unicodeScalars.contains { u in
            switch u.value {
            case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0xF900...0xFAFF, // CJK ideographs
                 0x3040...0x30FF, 0x31F0...0x31FF,                  // kana
                 0xAC00...0xD7AF, 0x1100...0x11FF, 0x3130...0x318F: // hangul
                true
            default: false
            }
        }
    }
}
