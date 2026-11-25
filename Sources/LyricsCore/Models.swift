import Foundation

public struct Track: Equatable, Hashable, Sendable {
    public var title: String
    public var artist: String
    public var album: String
    public var duration: TimeInterval
    /// A song from Apple's catalogue playing in Music: only then may it be looked up there.
    public var isAppleMusic: Bool

    public init(title: String, artist: String, album: String, duration: TimeInterval, isAppleMusic: Bool = false) {
        self.isAppleMusic = isAppleMusic
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
    }
}

public enum LyricsSourceID: String, Codable, CaseIterable, Sendable {
    case netease, lrclib

    public var displayName: String {
        switch self {
        case .netease: "网易云"
        case .lrclib: "LRCLIB"
        }
    }
}

public struct LyricLine: Equatable, Codable, Sendable {
    public var time: TimeInterval
    public var text: String
    public var translation: String?
    /// When this line stops being sung, if borrowed from another source (see BreakBorrowing). Never cached.
    var sungUntil: TimeInterval?

    public init(time: TimeInterval, text: String, translation: String? = nil) {
        self.time = time
        self.text = text
        self.translation = translation
    }
}

public struct Lyrics: Equatable, Codable, Sendable {
    public var lines: [LyricLine]
    public var source: LyricsSourceID
    /// NetEase sometimes has only the translation (the original was taken down): `lines` hold the
    /// translation as text. Never shown as is, only joined to another source's original. nil = false,
    /// so files written before this field stay the same.
    private var translationOnly: Bool?

    public init(lines: [LyricLine], source: LyricsSourceID, translationOnly: Bool = false) {
        self.lines = lines
        self.source = source
        self.translationOnly = translationOnly ? true : nil
    }

    public var isTranslationOnly: Bool { translationOnly == true }

    public var hasTranslation: Bool { lines.contains { $0.translation != nil } }
}
