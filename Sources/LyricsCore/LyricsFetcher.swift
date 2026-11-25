import Foundation

/// Finds lyrics for a track. Both sources are searched as soon as a track is first requested, so
/// switching between original and translated modes never waits on the network.
public actor LyricsFetcher {
    private let sources: [LyricsSourceID: LyricsSource]
    private let cache: LyricsCache
    private let nativeNames: NativeNameSource?
    private var renaming: [Track: Task<Bool, Never>] = [:]
    private var inflight: [Track: [LyricsSourceID: Task<SourceResult?, Never>]] = [:]
    static let durationTolerance: TimeInterval = 3

    public init(sources: [LyricsSource], cache: LyricsCache, nativeNames: NativeNameSource? = nil) {
        self.sources = Dictionary(sources.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        self.cache = cache
        self.nativeNames = nativeNames
    }

    /// Original lyrics → LRCLIB first; translated modes → NetEase first (the only source with translations).
    public func order(for t: Track, wantTranslation: Bool = false) -> [LyricsSourceID] {
        let base: [LyricsSourceID] = wantTranslation ? [.netease, .lrclib] : [.lrclib, .netease]
        return base.filter { sources[$0] != nil }
    }

    /// Best lyrics for the mode: a tier-1 match from the first source in `order` is returned without
    /// waiting for the other source; otherwise the best tier across both, `order` breaking ties.
    /// NetEase lyrics that are only a translation are never shown as is: in a translated mode they are
    /// joined to LRCLIB's tier-1 original (see `mergingTranslation`), otherwise skipped.
    public func lyrics(for t: Track, wantTranslation: Bool = false) async -> Lyrics? {
        let ids = order(for: t, wantTranslation: wantTranslation)
        var results = cache.results(for: t)
        // Prefetch everything missing. Keep the handles: a fast task removes itself from `inflight`.
        var tasks: [LyricsSourceID: Task<SourceResult?, Never>] = [:]
        for id in ids where results[id] == nil { tasks[id] = start(id, for: t) }
        for id in ids {
            if results[id] == nil { results[id] = await tasks[id]?.value ?? SourceResult.none }
            guard let r = results[id], r.tier == 1, let l = r.lyrics else { continue }
            guard l.isTranslationOnly else { return Self.borrowingBreaks(l, for: t, from: results) }
            guard wantTranslation, id != .lrclib else { continue }
            if results[.lrclib] == nil { results[.lrclib] = await tasks[.lrclib]?.value ?? SourceResult.none }
            if let original = results[.lrclib], original.isFullTierOne, let joined = original.lyrics?.mergingTranslation(from: l) {
                return Self.borrowingBreaks(joined, for: t, from: results)
            }
        }
        for tier in 2...3 {
            for id in ids { // no tier 1 to borrow from
                if let r = results[id], r.tier == tier, let l = r.lyrics, !l.isTranslationOnly { return l }
            }
        }
        return nil
    }

    /// `lyrics(for:)` doesn't wait for the other source. This does, to borrow its break markers; it
    /// only uses the search already running or cached, never starts one.
    public func refiningBreaks(of l: Lyrics, for t: Track) async -> Lyrics {
        var results = cache.results(for: t)
        for (id, task) in inflight[t] ?? [:] where id != l.source { results[id] = await task.value }
        return Self.borrowingBreaks(l, for: t, from: results)
    }

    /// Only a tier 1 result (right artist and duration) is trusted for timing.
    private static func borrowingBreaks(_ l: Lyrics, for t: Track, from results: [LyricsSourceID: SourceResult]) -> Lyrics {
        var l = l
        for (id, r) in results where id != l.source && r.isFullTierOne {
            if let other = r.lyrics { l = l.borrowingBreaks(from: other, trackDuration: t.duration) }
        }
        return l
    }

    /// Second stage, after `lyrics(for:)` (so cached lyrics are already on screen):
    /// 1. results cached before a newer search rule (titles also without "(feat. …)", translation-only
    ///    NetEase lyrics kept) are searched once more;
    /// 2. if an Apple Music song still has no good enough match, both sources are searched again by its
    ///    native name.
    /// A source's result is only replaced by a better tier. Returns whether `lyrics(for:)` would now
    /// answer differently.
    public func improveByNativeName(for t: Track, wantTranslation: Bool) async -> Bool {
        let rechecked = await recheckOldResults(t)
        let renamed = await searchAgainByNativeName(for: t, wantTranslation: wantTranslation)
        return rechecked || renamed
    }

    private func recheckOldResults(_ t: Track) async -> Bool {
        let ids = cache.sourcesToRecheck(for: t).filter { sources[$0] != nil }
        guard !ids.isEmpty else { return false }
        let before = cache.results(for: t)
        let tasks = ids.compactMap { start($0, for: t, rechecking: true) }
        for task in tasks { _ = await task.value }
        return cache.results(for: t) != before
    }

    private func searchAgainByNativeName(for t: Track, wantTranslation: Bool) async -> Bool {
        guard t.isAppleMusic, let nativeNames,
              !(TextNormalize.containsCJK(t.title) && TextNormalize.containsCJK(t.artist)) else { return false }
        if let running = renaming[t] { return await running.value }
        let known = cache.results(for: t)
        guard lacksGoodMatch(known, wantTranslation: wantTranslation), cache.nativeLookup(for: t)?.isFinished != true else { return false }

        let pending = Array((inflight[t] ?? [:]).values)
        let task = Task { [sources, cache] in
            for p in pending { _ = await p.value } // so a first-stage answer can't overwrite a better one
            let improved = await Self.searchByNativeName(t, names: nativeNames, sources: Array(sources.values), cache: cache)
            self.renaming[t] = nil
            return improved
        }
        renaming[t] = task
        return await task.value
    }

    /// Original: no source has a tier 1. Translated: NetEase (the only one with translations) hasn't.
    /// Only known answers count: after a failed request the normal retry comes first, not Apple.
    private func lacksGoodMatch(_ known: [LyricsSourceID: SourceResult], wantTranslation: Bool) -> Bool {
        if wantTranslation, sources[.netease] != nil {
            guard let r = known[.netease] else { return false }
            return !r.isFullTierOne
        }
        return sources.keys.allSatisfy { known[$0] != nil } && !known.values.contains { $0.isFullTierOne }
    }

    private static func searchByNativeName(_ t: Track, names: NativeNameSource, sources: [LyricsSource], cache: LyricsCache) async -> Bool {
        let name: NativeName?
        if let saved = cache.nativeLookup(for: t), !saved.needsAskingAgain {
            name = saved.name
        } else {
            do { name = try await names.nativeName(for: t) } catch { return false } // not cached: asked again next time
            cache.save(NativeLookup(name: name, done: name == nil, catalogRule: AppleCatalog.rule), for: t)
        }
        guard let name else { return false }

        var renamed = t
        renamed.title = name.title
        renamed.artist = name.artist
        renamed.duration = name.duration // Music's whole seconds are enough to rank a cover above the song
        let query = renamed
        return await withTaskGroup(of: (LyricsSourceID, (result: SourceResult, conclusive: Bool)?).self) { group in
            for src in sources { group.addTask { (src.id, await search(query, in: src, preferExactTitle: true)) } }
            var improved = false, complete = true
            for await (id, found) in group {
                guard let found, found.conclusive else { complete = false; continue }
                if let old = cache.results(for: t)[id] {
                    guard found.result.isBetter(than: old) else { continue }
                } else if found.result.tier != 1 {
                    continue // the first search by the original name hasn't succeeded yet: let it retry
                }
                cache.save(found.result, from: id, for: t)
                improved = true
            }
            if complete { cache.save(NativeLookup(name: name, done: true, triedWithoutFeat: true, catalogRule: AppleCatalog.rule), for: t) }
            return improved
        }
    }

    /// `rechecking`: the cached result is only replaced by a better one.
    private func start(_ id: LyricsSourceID, for t: Track, rechecking: Bool = false) -> Task<SourceResult?, Never>? {
        if let running = inflight[t]?[id] { return running }
        guard let src = sources[id] else { return nil }
        let task = Task { [cache] in
            let found = await Self.search(t, in: src)
            var best = found?.result
            if rechecking, let kept = cache.results(for: t)[id], best?.isBetter(than: kept) != true { best = kept }
            // Anything a failed request may have skewed isn't cached: retried next time.
            if let found, found.conclusive, let best { cache.save(best, from: id, for: t) }
            self.finished(id, t)
            return best
        }
        inflight[t, default: [:]][id] = task
        return task
    }

    private func finished(_ id: LyricsSourceID, _ t: Track) {
        inflight[t]?[id] = nil
        if inflight[t]?.isEmpty == true { inflight[t] = nil }
    }

    private struct Scored {
        var candidate: Candidate; var score: Double; var artistMatch: Bool; var durationClose: Bool
    }

    /// Best match within one source. When the full title gets no tier 1 and has a "(feat. …)", it is
    /// searched again without that, and only a tier 1 is taken from that second search.
    private static func search(_ t: Track, in src: LyricsSource, preferExactTitle: Bool = false) async -> (result: SourceResult, conclusive: Bool)? {
        guard let full = await searchOnce(t, in: src, preferExactTitle: preferExactTitle) else { return nil }
        var short = t
        short.title = TextNormalize.withoutFeat(t.title)
        guard !full.result.isFullTierOne, short.title != t.title else { return full }
        guard let retry = await searchOnce(short, in: src, preferExactTitle: preferExactTitle, tierOneOnly: true) else {
            return (full.result, false)
        }
        let better = retry.result.isBetter(than: full.result) ? retry.result : full.result
        return (better, full.conclusive && retry.conclusive)
    }

    /// Best match for one query, with its tier. Not `conclusive` when a lyrics request failed on
    /// the way to it. nil when the search itself failed.
    /// `preferExactTitle`: for a title straight from the catalogue, an exact one ranks above "(Cover)" and the like.
    private static func searchOnce(_ t: Track, in src: LyricsSource, preferExactTitle: Bool,
                                   tierOneOnly: Bool = false) async -> (result: SourceResult, conclusive: Bool)? {
        guard let cands = try? await src.search(t) else { return nil }
        let scored = cands.compactMap { c in
            Matcher.score(c, for: t).map {
                Scored(candidate: c, score: $0, artistMatch: Matcher.artistMatches(c, t),
                       durationClose: abs(c.duration - t.duration) <= durationTolerance)
            }
        }
        let tiers: [(Int, (Scored) -> Bool)] = [(1, { $0.artistMatch && $0.durationClose }), (2, { $0.artistMatch }), (3, { $0.durationClose })]
        var conclusive = true
        // Only a translation: kept in case nothing in any tier has the original (full lyrics win, as before).
        var translationOnly: Lyrics?
        for (tier, keep) in tiers.prefix(tierOneOnly ? 1 : tiers.count) {
            var ranked = scored.filter(keep).sorted(by: { $0.score > $1.score })
            if preferExactTitle {
                // Compared without "(feat. …)", which the sources write differently or not at all.
                let key = { (title: String) in AppleCatalog.key(TextNormalize.withoutFeat(title)) }
                let wanted = key(t.title)
                let exact = { (s: Scored) in key(s.candidate.title) == wanted }
                ranked = ranked.filter(exact) + ranked.filter { !exact($0) }
            }
            for s in ranked {
                do {
                    guard let l = try await src.lyrics(for: s.candidate) else { continue }
                    guard l.isTranslationOnly else { return (SourceResult(lyrics: l, tier: tier), conclusive) }
                    if tier == 1, translationOnly == nil { translationOnly = l }
                } catch {
                    conclusive = false
                }
            }
        }
        if let translationOnly { return (SourceResult(lyrics: translationOnly, tier: 1), conclusive) }
        return (SourceResult.none, conclusive)
    }
}
