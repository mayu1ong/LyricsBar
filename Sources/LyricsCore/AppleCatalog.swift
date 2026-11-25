import Foundation

/// A song's title and artist as written in its own language.
public struct NativeName: Codable, Equatable, Sendable {
    var title: String
    var artist: String
    /// Exact length in the catalogue (Music reports whole seconds for streamed songs).
    var duration: TimeInterval
}

public protocol NativeNameSource: Sendable {
    /// nil: there is no other name worth searching with. Throws when that couldn't be found out.
    func nativeName(for t: Track) async throws -> NativeName?
}

/// Finds the Japanese name of a romanized song in Apple's public catalogue (iTunes Search API): its ID
/// from the US store, then the name that same ID has in the Japanese store. Choosing in the Japanese
/// store by duration alone picks covers, hence the ID.
///
/// Only title and artist, then the ID, are sent: no cookies, and generic headers.
public struct AppleCatalog: NativeNameSource {
    /// Don't lower it: with limit=1 the API answers "no results" for songs it has.
    private static let searchLimit = 50
    private static let durationTolerance: TimeInterval = 1
    /// More catalogue entries than this alike are not one song listed twice.
    private static let maxEntries = 5
    /// Raised when a change can turn an earlier "no name" into a name: those lookups are asked again once.
    /// 2: one song listed under two IDs (same title, artist, album, length) used to mean "no name".
    static let rule = 2
    /// Accept-Language is set because URLSession would otherwise send the user's languages.
    private static let headers = ["User-Agent": "Mozilla/5.0", "Accept-Language": "en"]

    private let get: @Sendable (URL) async throws -> Data

    public init() {
        let session = Self.makeSession()
        self.init(get: { try await HTTP.get($0, headers: Self.headers, session: session) })
    }

    init(get: @escaping @Sendable (URL) async throws -> Data) { self.get = get }

    /// Whether a track in Music comes from Apple's catalogue. The user's own imported or uploaded files
    /// don't, and their names are never sent to Apple.
    public static func lists(isURLTrack: Bool, cloudStatus: String) -> Bool {
        isURLTrack || ["subscription", "matched", "purchased", "prerelease", "no longer available"].contains(cloudStatus)
    }

    static func makeSession() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieStorage = nil
        c.urlCache = nil
        return URLSession(configuration: c)
    }

    private struct Response: Decodable {
        struct Song: Decodable {
            var trackId: Int?; var trackName: String?; var artistName: String?
            var collectionName: String?; var trackTimeMillis: Double?
        }
        var results: [Song] // not optional: an error body must not read as "no results"
    }

    private func songs(_ path: String, _ q: [String: String]) async throws -> [Response.Song] {
        let data = try await get(HTTP.url("https://itunes.apple.com/" + path, q))
        return try JSONDecoder().decode(Response.self, from: data).results
    }

    public func nativeName(for t: Track) async throws -> NativeName? {
        let found = try await songs("search", ["term": "\(t.title) \(t.artist)", "country": "us",
                                               "entity": "song", "limit": String(Self.searchLimit)])
        var same = found.filter { s in
            guard let title = s.trackName, let artist = s.artistName, let ms = s.trackTimeMillis else { return false }
            return Self.key(title) == Self.key(t.title) && Self.key(artist) == Self.key(t.artist)
                && abs(ms / 1000 - t.duration) <= Self.durationTolerance
        }
        if same.count > 1 { same = same.filter { $0.collectionName.map(Self.key) == Self.key(t.album) } }
        // Apple sometimes lists one single twice: entries this alike are the same song if Japan names them alike.
        let ids = Set(same.compactMap(\.trackId)).sorted()
        guard !ids.isEmpty, ids.count <= Self.maxEntries,
              let ms = same.compactMap(\.trackTimeMillis).min(by: { abs($0 / 1000 - t.duration) < abs($1 / 1000 - t.duration) })
        else { return nil }

        let jp = try await songs("lookup", ["id": ids.map(String.init).joined(separator: ","), "country": "jp"])
        let names = jp.map { ($0.trackName ?? "", $0.artistName ?? "") }
        guard let (title, artist) = names.first, !title.isEmpty, !artist.isEmpty,
              names.allSatisfy({ Self.key($0.0) == Self.key(title) && Self.key($0.1) == Self.key(artist) }),
              Self.key(title) != Self.key(t.title) || Self.key(artist) != Self.key(t.artist),
              TextNormalize.containsJapanese(title + artist) else { return nil }
        return NativeName(title: title, artist: artist, duration: ms / 1000)
    }

    /// Ignores case, width and spaces. Unlike `TextNormalize.normalize` it keeps brackets: "(Live)" is another song.
    static func key(_ s: String) -> String {
        (s.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? s).lowercased().filter { !$0.isWhitespace }
    }
}
