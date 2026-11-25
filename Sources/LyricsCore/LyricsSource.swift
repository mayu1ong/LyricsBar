import Foundation

public protocol LyricsSource: Sendable {
    var id: LyricsSourceID { get }
    func search(_ t: Track) async throws -> [Candidate]
    func lyrics(for c: Candidate) async throws -> Lyrics?
}

enum HTTP {
    static func get(_ url: URL, headers: [String: String], session: URLSession) async throws -> Data {
        var req = URLRequest(url: url, timeoutInterval: 8)
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    static func url(_ base: String, _ query: [String: String]) -> URL {
        var c = URLComponents(string: base)!
        c.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return c.url!
    }
}
