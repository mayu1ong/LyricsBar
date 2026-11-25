import Foundation

public struct NetEaseSource: LyricsSource {
    public let id = LyricsSourceID.netease
    private let session: URLSession
    private static let headers = ["Referer": "https://music.163.com", "User-Agent": "Mozilla/5.0"]

    public init(session: URLSession = .shared) { self.session = session }

    public func search(_ t: Track) async throws -> [Candidate] {
        let url = HTTP.url("https://music.163.com/api/cloudsearch/pc",
                           ["s": "\(t.title) \(t.artist)", "type": "1", "limit": "20"])
        return try Self.parseSearch(try await HTTP.get(url, headers: Self.headers, session: session))
    }

    public func lyrics(for c: Candidate) async throws -> Lyrics? {
        let url = HTTP.url("https://music.163.com/api/song/lyric", ["id": c.id, "lv": "1", "tv": "-1"])
        return try Self.parseLyrics(try await HTTP.get(url, headers: Self.headers, session: session))
    }

    private struct SearchResponse: Decodable {
        struct Result: Decodable { var songs: [Song]? }
        struct Song: Decodable {
            struct Artist: Decodable { var name: String }
            var id: Int; var name: String; var ar: [Artist]?; var dt: Double?
        }
        var code: Int?
        var result: Result?
    }

    private struct LyricResponse: Decodable {
        struct Body: Decodable { var lyric: String? }
        var code: Int?
        var lrc: Body?; var tlyric: Body?
    }

    /// NetEase reports failures (rate limit, bad request) as HTTP 200 with another `code` in the body.
    private static func check(code: Int?) throws {
        if let code, code != 200 { throw URLError(.badServerResponse) }
    }

    public static func parseSearch(_ data: Data) throws -> [Candidate] {
        let r = try JSONDecoder().decode(SearchResponse.self, from: data)
        try check(code: r.code)
        return (r.result?.songs ?? []).map {
            Candidate(id: String($0.id), title: $0.name, artists: ($0.ar ?? []).map(\.name),
                      duration: ($0.dt ?? 0) / 1000, source: .netease)
        }
    }

    public static func parseLyrics(_ data: Data) throws -> Lyrics? {
        let r = try JSONDecoder().decode(LyricResponse.self, from: data)
        try check(code: r.code)
        guard let lrc = r.lrc?.lyric, !lrc.isEmpty else {
            // Original taken down, translation kept: usable only joined to LRCLIB's original.
            let translated = LRCParser.parse(r.tlyric?.lyric ?? "").filter { !$0.text.isEmpty }
            return translated.isEmpty ? nil : Lyrics(lines: translated, source: .netease, translationOnly: true)
        }
        let lines = LRCParser.parse(lrc, translation: r.tlyric?.lyric)
        return lines.isEmpty ? nil : Lyrics(lines: lines, source: .netease)
    }
}
