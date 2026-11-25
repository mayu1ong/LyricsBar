import Foundation

public final class LRCLIBSource: LyricsSource, @unchecked Sendable {
    public let id = LyricsSourceID.lrclib
    private let session: URLSession
    private let lock = NSLock()
    private var synced: [String: String] = [:]
    private static let headers = ["User-Agent": "LyricsBar/1.0"]

    public init(session: URLSession = .shared) { self.session = session }

    public func search(_ t: Track) async throws -> [Candidate] {
        let url = HTTP.url("https://lrclib.net/api/search", ["track_name": t.title, "artist_name": t.artist])
        let results = try Self.parseSearch(try await HTTP.get(url, headers: Self.headers, session: session))
        lock.withLock {
            for r in results { synced[r.candidate.id] = r.synced }
        }
        return results.map(\.candidate)
    }

    public func lyrics(for c: Candidate) async throws -> Lyrics? {
        guard let text = lock.withLock({ synced[c.id] }) else { return nil }
        let lines = LRCParser.parse(text)
        return lines.isEmpty ? nil : Lyrics(lines: lines, source: .lrclib)
    }

    private struct Item: Decodable {
        var id: Int?; var trackName: String?; var artistName: String?; var duration: Double?; var syncedLyrics: String?
    }

    public static func parseSearch(_ data: Data) throws -> [(candidate: Candidate, synced: String)] {
        let items = try JSONDecoder().decode([Item].self, from: data)
        return items.enumerated().compactMap { i, item in
            guard let s = item.syncedLyrics, !s.isEmpty else { return nil }
            let c = Candidate(id: item.id.map(String.init) ?? "idx\(i)", title: item.trackName ?? "", artists: [item.artistName ?? ""],
                              duration: item.duration ?? 0, source: .lrclib)
            return (c, s)
        }
    }
}
