import Foundation

/// Best match one source found for a track. `tier`: 1 = right artist and duration, 2 = right artist,
/// 3 = duration only, 0 = nothing found.
public struct SourceResult: Codable, Equatable, Sendable {
    public var lyrics: Lyrics?
    public var tier: Int

    public init(lyrics: Lyrics?, tier: Int) {
        self.lyrics = lyrics.flatMap { $0.lines.isEmpty ? nil : $0 }
        self.tier = self.lyrics == nil ? 0 : tier
    }

    public static let none = SourceResult(lyrics: nil, tier: 0)

    /// A translation-only result only beats nothing; full lyrics beat it at any tier.
    func isBetter(than other: SourceResult) -> Bool {
        guard tier != 0 else { return false }
        if other.tier == 0 { return true }
        if isTranslationOnly != other.isTranslationOnly { return other.isTranslationOnly }
        return tier < other.tier
    }

    var isTranslationOnly: Bool { lyrics?.isTranslationOnly == true }

    /// Tier 1 with lyrics that can be shown on their own.
    var isFullTierOne: Bool { tier == 1 && !isTranslationOnly }
}

/// What the catalogue said about a track's native name. `done`: nothing is left to try for it.
struct NativeLookup: Codable, Equatable, Sendable {
    var name: NativeName?
    var done: Bool
    /// Whether `done` includes searching the name without its "(feat. …)".
    var triedWithoutFeat: Bool?
    /// `AppleCatalog.rule` when Apple was asked (nil: before rules were recorded).
    var catalogRule: Int?

    /// No name, found under an older rule that may have missed it: ask Apple again.
    var needsAskingAgain: Bool { name == nil && (catalogRule ?? 1) < AppleCatalog.rule }

    var isFinished: Bool {
        guard done, !needsAskingAgain else { return false }
        guard let title = name?.title, TextNormalize.withoutFeat(title) != title else { return true }
        return triedWithoutFeat == true
    }
}

/// One JSON file per track holding each source's result. Keeps at most `limit` songs, evicting the
/// least recently used; a file's modification date is its last use (reads touch it).
public final class LyricsCache: @unchecked Sendable {
    public static let defaultLimit = 500

    private let directory: URL
    private let limit: Int
    private let lock = NSLock()

    /// 1: "not found" is only saved when no request failed.
    private static let currentVersion = 1

    private struct Entry: Codable {
        var version: Int?
        var results: [String: SourceResult]?
        /// Pre-1.0 format: a single chosen lyrics. Read as that source's tier-1 result.
        var lyrics: Lyrics?
        var nativeLookup: NativeLookup?
        /// Sources whose result was saved since titles are also searched without "(feat. …)".
        var triedWithoutFeat: [String]?
        /// NetEase's result was saved since translation-only lyrics are kept. Before, a NetEase
        /// "not found" may have been a translation-only song: rechecked once after the cached lyrics are
        /// shown, and by the saved native name too.
        var triedTranslationOnly: Bool?

        var hasOldNeteaseNotFound: Bool {
            triedTranslationOnly != true && results?[LyricsSourceID.netease.rawValue]?.tier == 0
        }

        /// Unversioned entries may have saved a failed request as "not found".
        var isUntrustedNotFound: Bool {
            guard version == nil, let results, !results.isEmpty else { return false }
            return results.values.allSatisfy { $0.tier == 0 }
        }
    }

    public init(directory: URL, limit: Int = LyricsCache.defaultLimit) {
        self.directory = directory
        self.limit = max(limit, 1)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LyricsBar", isDirectory: true)
    }

    private func file(for t: Track) -> URL {
        let key = "\(TextNormalize.normalize(t.artist))-\(TextNormalize.normalize(t.title))-\(Int(t.duration.rounded()))"
        let safe = key.replacingOccurrences(of: "/", with: "_")
        return directory.appendingPathComponent(String(safe.prefix(200)) + ".json")
    }

    private func read(_ t: Track) -> Entry {
        guard let data = try? Data(contentsOf: file(for: t)),
              let e = try? JSONDecoder().decode(Entry.self, from: data),
              !e.isUntrustedNotFound else { return Entry() }
        return e
    }

    private func update(_ t: Track, _ change: (inout Entry) -> Void) {
        lock.withLock {
            var e = read(t)
            change(&e)
            if let data = try? JSONEncoder().encode(e) { try? data.write(to: file(for: t), options: .atomic) }
        }
    }

    /// Known per-source results (sources not yet searched are absent).
    public func results(for t: Track) -> [LyricsSourceID: SourceResult] {
        let e = lock.withLock {
            let entry = read(t)
            // Mark as recently used.
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file(for: t).path)
            return entry
        }
        var out: [LyricsSourceID: SourceResult] = [:]
        for (k, v) in e.results ?? [:] { if let id = LyricsSourceID(rawValue: k) { out[id] = v } }
        if out.isEmpty, let legacy = e.lyrics, !legacy.lines.isEmpty {
            out[legacy.source] = SourceResult(lyrics: legacy, tier: 1)
        }
        return out
    }

    public func save(_ r: SourceResult, from source: LyricsSourceID, for t: Track) {
        update(t) { e in
            var all = e.results ?? [:]
            if all.isEmpty, let legacy = e.lyrics { all[legacy.source.rawValue] = SourceResult(lyrics: legacy, tier: 1) }
            if source == .netease, e.hasOldNeteaseNotFound, var lookup = e.nativeLookup, lookup.name != nil {
                lookup.done = false // search the saved native name again (Apple isn't asked again)
                e.nativeLookup = lookup
            }
            if source == .netease { e.triedTranslationOnly = true }
            all[source.rawValue] = r
            e.results = all
            e.version = Self.currentVersion
            e.triedWithoutFeat = Array(Set(e.triedWithoutFeat ?? []).union([source.rawValue])).sorted()
            e.lyrics = nil
        }
        evictIfNeeded()
    }

    /// Sources whose cached result predates a search rule that might do better: less than a tier 1
    /// before titles were searched without "(feat. …)", or NetEase "not found" before translation-only
    /// lyrics were kept.
    func sourcesToRecheck(for t: Track) -> Set<LyricsSourceID> {
        let e = lock.withLock { read(t) }
        var ids = Set<LyricsSourceID>()
        if e.hasOldNeteaseNotFound { ids.insert(.netease) }
        guard TextNormalize.withoutFeat(t.title) != t.title else { return ids }
        for (key, r) in e.results ?? [:] where r.tier != 1 && e.triedWithoutFeat?.contains(key) != true {
            if let id = LyricsSourceID(rawValue: key) { ids.insert(id) }
        }
        return ids
    }

    func nativeLookup(for t: Track) -> NativeLookup? {
        lock.withLock { read(t).nativeLookup }
    }

    func save(_ lookup: NativeLookup, for t: Track) {
        update(t) { $0.nativeLookup = lookup }
    }

    /// Deletes the least recently used files until at most `limit` remain.
    private func evictIfNeeded() {
        lock.withLock {
            let fm = FileManager.default
            guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]),
                  files.count > limit else { return }
            let byAge = files.filter { $0.pathExtension == "json" }.sorted {
                let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return a < b
            }
            for f in byAge.prefix(max(byAge.count - limit, 0)) { try? fm.removeItem(at: f) }
        }
    }
}
