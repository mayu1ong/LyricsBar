import Testing
@testable import LyricsCore

@Test func parsesBasicLines() {
    let l = LRCParser.parse("[00:01.50]A\n[00:03.123]B\n[00:05]C")
    #expect(l.map(\.time) == [1.5, 3.123, 5])
    #expect(l.map(\.text) == ["A", "B", "C"])
}

@Test func multipleTimestampsPerLine() {
    let l = LRCParser.parse("[00:12.00][01:30.00]副歌\n[00:20.00]X")
    #expect(l.map(\.time) == [12, 20, 90])
    #expect(l[2].text == "副歌")
}

@Test func offsetTagShiftsEarlier() {
    #expect(LRCParser.parse("[offset:+500]\n[00:02.00]A")[0].time == 1.5)
}

@Test func metadataTagsIgnored() {
    #expect(LRCParser.parse("[ar:周杰伦]\n[ti:晴天]\n[00:01.00]A").count == 1)
}

@Test func emptyTextKeptAsInstrumentalGap() {
    #expect(LRCParser.parse("[00:01.00]A\n[00:04.00]")[1].text == "")
}

@Test func translationAttachedByTime() {
    let l = LRCParser.parse("[00:01.00]Hello\n[00:02.00]World",
                            translation: "[00:01.00]你好\n[00:02.02]世界")
    #expect(l.map(\.translation) == ["你好", "世界"])
}

@Test func blankTranslationIsNil() {
    let l = LRCParser.parse("[00:01.00]晴天", translation: "[00:01.00]\n")
    #expect(l[0].translation == nil)
    #expect(Lyrics(lines: l, source: .netease).hasTranslation == false)
}

// MARK: - Task 2 Matcher

private let qingtian = Track(title: "晴天", artist: "周杰倫", album: "葉惠美", duration: 269)

@Test func traditionalAndSimplifiedMatch() {
    #expect(Matcher.artistMatches(Candidate(id: "1", title: "晴天", artists: ["周杰伦"], duration: 269, source: .netease), qingtian))
}

@Test func bracketSuffixIgnoredInTitle() {
    let c = Candidate(id: "1", title: "晴天 (Live)", artists: ["周杰伦"], duration: 269, source: .netease)
    #expect(Matcher.score(c, for: qingtian) != nil)
}

@Test func unrelatedTitleRejected() {
    #expect(Matcher.score(Candidate(id: "1", title: "七里香", artists: ["周杰伦"], duration: 269, source: .netease), for: qingtian) == nil)
}

@Test func durationFarOffRanksBelowClose() {
    let near = Candidate(id: "1", title: "晴天", artists: ["周杰伦"], duration: 270, source: .lrclib)
    let far = Candidate(id: "2", title: "晴天", artists: ["周杰伦"], duration: 182, source: .lrclib)
    #expect(Matcher.score(near, for: qingtian)! > Matcher.score(far, for: qingtian)!)
}

@Test func multiArtistSplit() {
    let tr = Track(title: "Shallow", artist: "Lady Gaga & Bradley Cooper", album: "", duration: 215)
    #expect(Matcher.artistMatches(Candidate(id: "1", title: "Shallow", artists: ["Bradley Cooper"], duration: 215, source: .lrclib), tr))
}

@Test func cjkDetection() {
    #expect(TextNormalize.containsCJK("Lemon 米津玄師"))
    #expect(TextNormalize.containsCJK("방탄소년단"))
    #expect(!TextNormalize.containsCJK("Shape of You"))
}

@Test func featSuffixIgnored() {
    #expect(TextNormalize.normalize("Song (feat. X)") == TextNormalize.normalize("song"))
    #expect(TextNormalize.normalize("Song ft. Y") == "song")
}

// MARK: - Task 3 Sources
import Foundation

@Test func neteaseSearchParsed() throws {
    let json = #"{"result":{"songs":[{"id":186016,"name":"晴天","ar":[{"name":"周杰伦"}],"dt":269000}]}}"#
    let c = try NetEaseSource.parseSearch(Data(json.utf8))
    #expect(c == [Candidate(id: "186016", title: "晴天", artists: ["周杰伦"], duration: 269, source: .netease)])
}

@Test func neteaseEmptyResultIsEmpty() throws {
    #expect(try NetEaseSource.parseSearch(Data(#"{"result":{}}"#.utf8)).isEmpty)
}

@Test func neteaseLyricsWithTranslation() throws {
    let json = #"{"lrc":{"lyric":"[00:01.00]Hello"},"tlyric":{"lyric":"[00:01.00]你好"}}"#
    let l = try #require(try NetEaseSource.parseLyrics(Data(json.utf8)))
    #expect(l.lines[0].translation == "你好")
    #expect(l.source == .netease)
}

@Test func neteaseNoLyricsIsNil() throws {
    #expect(try NetEaseSource.parseLyrics(Data(#"{"nolyric":true}"#.utf8)) == nil)
}

@Test func lrclibSkipsUnsynced() throws {
    let json = #"[{"trackName":"A","artistName":"X","duration":200,"syncedLyrics":null},{"trackName":"A","artistName":"X","duration":201,"syncedLyrics":"[00:01.00]a"}]"#
    #expect(try LRCLIBSource.parseSearch(Data(json.utf8)).map(\.candidate.duration) == [201])
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["LIVE"] != nil))
func liveSearchBothSources() async throws {
    let lemon = Track(title: "Lemon", artist: "米津玄師", album: "", duration: 255)
    let shape = Track(title: "Shape of You", artist: "Ed Sheeran", album: "", duration: 234)
    #expect(try await !NetEaseSource().search(lemon).isEmpty)
    #expect(try await !LRCLIBSource().search(shape).isEmpty)
}

// MARK: - Task 4 Fetcher & cache

final class FakeSource: LyricsSource, @unchecked Sendable {
    let id: LyricsSourceID
    var candidates: [Candidate]
    var lyricsByID: [String: Lyrics]
    var error: Error?
    var delay: Double = 0
    /// Candidates whose lyrics request fails (the search itself still works).
    var failingIDs: Set<String> = []
    private(set) var searchCalls = 0

    init(_ id: LyricsSourceID, _ candidates: [Candidate] = [], lyrics: [String: Lyrics] = [:], error: Error? = nil) {
        self.id = id; self.candidates = candidates; self.lyricsByID = lyrics; self.error = error
    }

    func search(_ t: Track) async throws -> [Candidate] {
        searchCalls += 1
        if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
        if let error { throw error }
        return candidates.filter { TextNormalize.normalize($0.title).contains(TextNormalize.normalize(t.title)) }
    }

    func lyrics(for c: Candidate) async throws -> Lyrics? {
        if failingIDs.contains(c.id) { throw URLError(.timedOut) }
        return lyricsByID[c.id]
    }
}

func tempDir() -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("lyricsbar-test-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

/// Empty defaults for one test. A path as suite name keeps the plist out of ~/Library/Preferences,
/// where a named suite leaves a file behind on every run.
func testDefaults() -> UserDefaults {
    UserDefaults(suiteName: tempDir().appendingPathComponent("settings").path)!
}

func lyr(_ text: String, _ src: LyricsSourceID) -> Lyrics {
    Lyrics(lines: [LyricLine(time: 1, text: text)], source: src)
}

private let shape = Track(title: "Shape of You", artist: "Ed Sheeran", album: "", duration: 234)

// Source order depends only on the display mode: original → LRCLIB first, translated → NetEase first.
@Test func originalModeQueriesLrclibFirstEvenForCJK() async {
    let f = LyricsFetcher(sources: [FakeSource(.lrclib), FakeSource(.netease)], cache: LyricsCache(directory: tempDir()))
    #expect(await f.order(for: qingtian) == [.lrclib, .netease])
    #expect(await f.order(for: qingtian, wantTranslation: true) == [.netease, .lrclib])
}

@Test func latinTrackQueriesLrclibFirst() async {
    let f = LyricsFetcher(sources: [FakeSource(.netease), FakeSource(.lrclib)], cache: LyricsCache(directory: tempDir()))
    #expect(await f.order(for: shape) == [.lrclib, .netease])
}

@Test func artistMatchInSecondSourceBeatsCoverInFirst() async {
    let ne = FakeSource(.netease, [Candidate(id: "n1", title: "晴天 (原唱 周杰伦)", artists: ["RyaVocal"], duration: 270.7, source: .netease)],
                        lyrics: ["n1": lyr("cover", .netease)])
    let lr = FakeSource(.lrclib, [Candidate(id: "l1", title: "晴天", artists: ["周杰倫"], duration: 270, source: .lrclib)],
                        lyrics: ["l1": lyr("orig", .lrclib)])
    let f = LyricsFetcher(sources: [ne, lr], cache: LyricsCache(directory: tempDir()))
    let l = await f.lyrics(for: qingtian)
    #expect(l?.source == .lrclib)
    #expect(l?.lines.first?.text == "orig")
}

@Test func fallsBackToAnyScoredCandidateWhenNoArtistMatches() async {
    let ne = FakeSource(.netease, [Candidate(id: "n1", title: "晴天", artists: ["Someone"], duration: 269, source: .netease)],
                        lyrics: ["n1": lyr("cover", .netease)])
    let f = LyricsFetcher(sources: [ne, FakeSource(.lrclib)], cache: LyricsCache(directory: tempDir()))
    #expect(await f.lyrics(for: qingtian)?.lines.first?.text == "cover")
}

@Test func sourceErrorFallsThrough() async {
    let ne = FakeSource(.netease, error: URLError(.timedOut))
    let lr = FakeSource(.lrclib, [Candidate(id: "l1", title: "晴天", artists: ["周杰倫"], duration: 269, source: .lrclib)],
                        lyrics: ["l1": lyr("orig", .lrclib)])
    let f = LyricsFetcher(sources: [ne, lr], cache: LyricsCache(directory: tempDir()))
    #expect(await f.lyrics(for: qingtian)?.source == .lrclib)
}

@Test func cacheHitSkipsNetwork() async {
    let lr = FakeSource(.lrclib, [Candidate(id: "l1", title: "Shape of You", artists: ["Ed Sheeran"], duration: 234, source: .lrclib)],
                        lyrics: ["l1": lyr("x", .lrclib)])
    let dir = tempDir()
    _ = await LyricsFetcher(sources: [lr, FakeSource(.netease)], cache: LyricsCache(directory: dir)).lyrics(for: shape)
    let calls = lr.searchCalls
    let again = await LyricsFetcher(sources: [lr, FakeSource(.netease)], cache: LyricsCache(directory: dir)).lyrics(for: shape)
    #expect(again?.lines.first?.text == "x")
    #expect(lr.searchCalls == calls)
}


@Test func noResultsReturnsNil() async {
    let f = LyricsFetcher(sources: [FakeSource(.netease), FakeSource(.lrclib)], cache: LyricsCache(directory: tempDir()))
    #expect(await f.lyrics(for: qingtian) == nil)
}

// MARK: - Task 5 Clock & display

private let t0 = Date(timeIntervalSinceReferenceDate: 1000)
private let three = [LyricLine(time: 1, text: "a"), LyricLine(time: 3, text: "b"), LyricLine(time: 5, text: "c")]

@Test func extrapolatesWhilePlaying() {
    #expect(PlaybackSample(position: 10, sampledAt: t0, isPlaying: true).position(at: t0 + 0.5) == 10.5)
}

@Test func frozenWhilePaused() {
    #expect(PlaybackSample(position: 10, sampledAt: t0, isPlaying: false).position(at: t0 + 0.5) == 10)
}

@Test func indexBeforeFirstLineIsNil() {
    #expect(LyricsIndex.current(in: three, at: 0.5) == nil)
    #expect(LyricsIndex.current(in: [], at: 3) == nil)
}

@Test func indexPicksLastLineNotAfter() {
    #expect(LyricsIndex.current(in: three, at: 3) == 1)
    #expect(LyricsIndex.current(in: three, at: 4.9) == 1)
    #expect(LyricsIndex.current(in: three, at: 99) == 2)
}

private let withTrans = Lyrics(lines: [LyricLine(time: 1, text: "Hello", translation: "你好"),
                                       LyricLine(time: 5, text: "")], source: .netease)
private let noTrans = Lyrics(lines: [LyricLine(time: 1, text: "晴天")], source: .netease)

// Pausing freezes the current line in place; only "no track" (stopped / Music closed) collapses to ♪.
@Test func pausedFreezesLine() {
    #expect(StatusDisplay.make(track: qingtian, lyrics: noTrans, position: 2, mode: .original) == .single("晴天"))
    #expect(StatusDisplay.make(track: nil, lyrics: nil, position: 2, mode: .original) == .icon)
}

@Test func noLyricsShowsTitleArtist() {
    #expect(StatusDisplay.make(track: qingtian, lyrics: nil, position: 2, mode: .original) == .noLyrics("晴天 – 周杰倫"))
}

// Gaps: intro and outro show "title – artist" (dimmed), short breaks keep the previous line,
// breaks of 8 s or more show the interlude dots.
private let gappy = Lyrics(lines: [
    LyricLine(time: 2, text: "A"), LyricLine(time: 4, text: ""),   // 4→7: 3 s break
    LyricLine(time: 7, text: "B", translation: "乙"), LyricLine(time: 9, text: ""), // 9→20: 11 s break
    LyricLine(time: 20, text: "C"), LyricLine(time: 23, text: ""), // outro
], source: .netease)

@Test func introShowsTitleArtist() {
    #expect(StatusDisplay.make(track: qingtian, lyrics: gappy, position: 1, mode: .original) == .info("晴天 – 周杰倫"))
}

@Test func shortBreakKeepsPreviousLine() {
    #expect(StatusDisplay.make(track: qingtian, lyrics: gappy, position: 5, mode: .original) == .single("A"))
}

@Test func longBreakShowsInterludeDots() {
    #expect(StatusDisplay.make(track: qingtian, lyrics: gappy, position: 12, mode: .original) == .interlude(start: 9, end: 20))
    #expect(StatusDisplay.make(track: qingtian, lyrics: gappy, position: 12, mode: .both) == .interlude(start: 9, end: 20))
}

@Test func outroShowsTitleArtist() {
    #expect(StatusDisplay.make(track: qingtian, lyrics: gappy, position: 30, mode: .original) == .info("晴天 – 周杰倫"))
}

@Test func shortBreakKeepsPreviousLineInBothMode() {
    let l = Lyrics(lines: [LyricLine(time: 2, text: "A", translation: "甲"), LyricLine(time: 4, text: ""),
                           LyricLine(time: 6, text: "B", translation: "乙")], source: .netease)
    #expect(StatusDisplay.make(track: qingtian, lyrics: l, position: 5, mode: .both) == .double("甲", "A"))
}

@Test func bothModeShowsTranslationAboveOriginal() {
    #expect(StatusDisplay.make(track: qingtian, lyrics: withTrans, position: 2, mode: .both) == .double("你好", "Hello"))
}

@Test func translationModeShowsTranslationOnly() {
    #expect(StatusDisplay.make(track: qingtian, lyrics: withTrans, position: 2, mode: .translation) == .single("你好"))
    #expect(StatusDisplay.make(track: qingtian, lyrics: noTrans, position: 2, mode: .translation) == .single("晴天"))
    let untranslated = Lyrics(lines: [LyricLine(time: 0, text: "Hello", translation: "你好"), LyricLine(time: 2, text: "Ooh")], source: .netease)
    #expect(StatusDisplay.make(track: qingtian, lyrics: untranslated, position: 2.5, mode: .translation) == .single("Ooh"))
}

@Test func translationOnButMissingStaysSingle() {
    #expect(StatusDisplay.make(track: qingtian, lyrics: noTrans, position: 2, mode: .both) == .single("晴天"))
}

@Test func translationOffIsSingle() {
    #expect(StatusDisplay.make(track: qingtian, lyrics: withTrans, position: 2, mode: .original) == .single("Hello"))
}

// MARK: - Task 6 Settings

@Test @MainActor func settingsDefaults() {
    let s = AppSettings(defaults: testDefaults())
    #expect(s.fontName == "")
    #expect(s.fontSize == 13)
    #expect(s.width == 300)
    #expect(s.lyricsMode == .original)
}

@Test @MainActor func settingsPersist() {
    let d = testDefaults()
    let s = AppSettings(defaults: d)
    s.fontName = "Menlo"; s.fontSize = 15; s.width = 420; s.lyricsMode = .both
    let s2 = AppSettings(defaults: d)
    #expect(s2.fontName == "Menlo")
    #expect(s2.fontSize == 15)
    #expect(s2.width == 420)
    #expect(s2.lyricsMode == .both)
}

@Test @MainActor func settingsClampFontSize() {
    let s = AppSettings(defaults: testDefaults())
    s.fontSize = 20
    #expect(s.fontSize == 16)
    s.fontSize = 5
    #expect(s.fontSize == 10)
    s.width = 5000
    #expect(s.width == 800)
}

// MARK: - Task 7 AppModel

final class FakeReader: PlayerReader, @unchecked Sendable {
    var snapshot: PlayerSnapshot?
    init(_ s: PlayerSnapshot?) { snapshot = s }
    func read() async -> PlayerSnapshot? { snapshot }
}

private let perfect = Track(title: "Perfect", artist: "Ed Sheeran", album: "", duration: 263)

@MainActor private func makeModel(_ reader: FakeReader, delay: Double = 0) -> AppModel {
    let lr = FakeSource(.lrclib, [
        Candidate(id: "a", title: "Shape of You", artists: ["Ed Sheeran"], duration: 234, source: .lrclib),
        Candidate(id: "b", title: "Perfect", artists: ["Ed Sheeran"], duration: 263, source: .lrclib),
    ], lyrics: ["a": lyr("A-line", .lrclib), "b": lyr("B-line", .lrclib)])
    lr.delay = delay
    let fetcher = LyricsFetcher(sources: [lr, FakeSource(.netease)], cache: LyricsCache(directory: tempDir()))
    return AppModel(reader: reader, fetcher: fetcher, settings: AppSettings(defaults: testDefaults()))
}

@Test @MainActor func loadsLyricsForNewTrack() async throws {
    let reader = FakeReader(PlayerSnapshot(track: shape, position: 2, isPlaying: true))
    let model = makeModel(reader)
    await model.poll()
    try await Task.sleep(for: .milliseconds(200))
    #expect(model.track == shape)
    #expect(model.lyrics?.lines.first?.text == "A-line")
    #expect(model.display(now: Date()) == .single("A-line"))
}

@Test @MainActor func staleResultIsDiscarded() async throws {
    let reader = FakeReader(PlayerSnapshot(track: shape, position: 2, isPlaying: true))
    let model = makeModel(reader, delay: 0.3)
    await model.poll()
    reader.snapshot = PlayerSnapshot(track: perfect, position: 2, isPlaying: true)
    await model.poll()
    try await Task.sleep(for: .milliseconds(450))
    #expect(model.track == perfect)
    #expect(model.lyrics?.lines.first?.text != "A-line")
    try await Task.sleep(for: .milliseconds(400))
    #expect(model.lyrics?.lines.first?.text == "B-line")
}

@Test @MainActor func musicNotRunningClearsTrack() async {
    let reader = FakeReader(PlayerSnapshot(track: shape, position: 2, isPlaying: true))
    let model = makeModel(reader)
    await model.poll()
    reader.snapshot = nil
    await model.poll()
    #expect(model.track == nil)
    #expect(model.display(now: Date()) == .icon)
}

// MARK: - Task 8 perf: avoid redundant observation churn

@Test @MainActor func sampleKeptWhenPlaybackOnSchedule() async {
    let reader = FakeReader(PlayerSnapshot(track: shape, position: 10, isPlaying: true))
    let model = makeModel(reader)
    await model.poll()
    let first = model.sample
    reader.snapshot = PlayerSnapshot(track: shape, position: 10.05, isPlaying: true)
    await model.poll()
    #expect(model.sample == first)
    reader.snapshot = PlayerSnapshot(track: shape, position: 60, isPlaying: true) // seek
    await model.poll()
    #expect(model.sample?.position == 60)
    reader.snapshot = PlayerSnapshot(track: shape, position: 60, isPlaying: false) // pause
    await model.poll()
    #expect(model.sample?.isPlaying == false)
}

@Test @MainActor func tickPublishesDisplayOnlyOnChange() async throws {
    let reader = FakeReader(PlayerSnapshot(track: shape, position: 2, isPlaying: true))
    let model = makeModel(reader)
    await model.poll()
    try await Task.sleep(for: .milliseconds(200))
    #expect(model.currentDisplay == .noLyrics("Shape of You – Ed Sheeran")) // set by poll, before lyrics arrived
    model.tick(now: Date())
    #expect(model.currentDisplay == .single("A-line"))
}

@Test @MainActor func nextTickWaitsUntilNextLine() async throws {
    let reader = FakeReader(nil)
    let model = makeModel(reader)
    try await playFor(0.7, from: 0, model, reader, track: shape)
    let sample = try #require(model.sample)
    try #require(sample.isPlaying)
    let now = sample.sampledAt.addingTimeInterval(0.7 - sample.position) // when the song is at 0.7
    #expect(abs(model.nextTickDelay(now: now) - 0.3) < 0.01) // A-line starts at 1.0
    reader.snapshot = PlayerSnapshot(track: shape, position: 5, isPlaying: true)
    await model.poll()
    #expect(model.nextTickDelay(now: model.sample!.sampledAt) == 0.5) // no more lines: cap
}

// MARK: - Final review fixes

@Test @MainActor func pollUpdatesDisplayImmediatelyOnTrackChange() async throws {
    let reader = FakeReader(PlayerSnapshot(track: shape, position: 2, isPlaying: true))
    let model = makeModel(reader, delay: 0.3)
    await model.poll()
    try await Task.sleep(for: .milliseconds(500))
    model.tick(now: Date())
    #expect(model.currentDisplay == .single("A-line"))
    reader.snapshot = PlayerSnapshot(track: perfect, position: 2, isPlaying: true)
    await model.poll()
    #expect(model.currentDisplay == .noLyrics("Perfect – Ed Sheeran"))
    reader.snapshot = PlayerSnapshot(track: perfect, position: 2, isPlaying: false)
    await model.poll()
    #expect(model.currentDisplay == .noLyrics("Perfect – Ed Sheeran")) // paused: frozen, not collapsed
    reader.snapshot = nil // Music quit
    await model.poll()
    #expect(model.currentDisplay == .icon)
}

@Test @MainActor func zeroDurationTrackSkipsLookup() async throws {
    let radio = Track(title: "Shape of You", artist: "Ed Sheeran", album: "", duration: 0)
    let lr = FakeSource(.lrclib, [Candidate(id: "a", title: "Shape of You", artists: ["Ed Sheeran"], duration: 234, source: .lrclib)],
                        lyrics: ["a": lyr("A-line", .lrclib)])
    let model = AppModel(reader: FakeReader(PlayerSnapshot(track: radio, position: 2, isPlaying: true)),
                         fetcher: LyricsFetcher(sources: [lr], cache: LyricsCache(directory: tempDir())),
                         settings: AppSettings(defaults: testDefaults()))
    await model.poll()
    try await Task.sleep(for: .milliseconds(200))
    #expect(lr.searchCalls == 0)
    #expect(model.lyrics == nil)
    #expect(model.isLoading == false)
}

@Test func fallbackRejectsFarDuration() async {
    let ne = FakeSource(.netease, [Candidate(id: "n1", title: "晴天", artists: ["Someone"], duration: 329, source: .netease)],
                        lyrics: ["n1": lyr("wrong", .netease)])
    let f = LyricsFetcher(sources: [ne, FakeSource(.lrclib)], cache: LyricsCache(directory: tempDir()))
    #expect(await f.lyrics(for: qingtian) == nil)
}

@Test func closeDurationInSecondSourceBeatsFarInFirst() async {
    let lr = FakeSource(.lrclib, [Candidate(id: "l1", title: "Shape of You (Live)", artists: ["Ed Sheeran"], duration: 274, source: .lrclib)],
                        lyrics: ["l1": lyr("live", .lrclib)])
    let ne = FakeSource(.netease, [Candidate(id: "n1", title: "Shape of You", artists: ["Ed Sheeran"], duration: 234, source: .netease)],
                        lyrics: ["n1": lyr("studio", .netease)])
    let f = LyricsFetcher(sources: [lr, ne], cache: LyricsCache(directory: tempDir()))
    #expect(await f.lyrics(for: shape)?.lines.first?.text == "studio")
}


@Test func translatedSongStaysDoubleOnUntranslatedLine() {
    let l = Lyrics(lines: [LyricLine(time: 0, text: "Hello", translation: "你好"), LyricLine(time: 2, text: "Ooh")], source: .netease)
    #expect(StatusDisplay.make(track: qingtian, lyrics: l, position: 2.5, mode: .both) == .double("Ooh", ""))
}

@Test func cacheIgnoresEmptyLyrics() {
    let c = LyricsCache(directory: tempDir())
    c.save(SourceResult(lyrics: Lyrics(lines: [], source: .lrclib), tier: 1), from: .lrclib, for: shape)
    #expect(c.results(for: shape)[.lrclib] == SourceResult.none)
}

// MARK: - Source dropdown




// MARK: - Translation-first lookup

private func translated(_ text: String) -> Lyrics {
    Lyrics(lines: [LyricLine(time: 1, text: text, translation: "译")], source: .netease)
}

@Test func translationOnQueriesNeteaseFirst() async {
    let f = LyricsFetcher(sources: [FakeSource(.netease), FakeSource(.lrclib)], cache: LyricsCache(directory: tempDir()))
    #expect(await f.order(for: shape, wantTranslation: true) == [.netease, .lrclib])
    #expect(await f.order(for: shape, wantTranslation: false) == [.lrclib, .netease])
}

@Test func translationOnFallsBackToLrclib() async {
    let lr = FakeSource(.lrclib, [Candidate(id: "l1", title: "Shape of You", artists: ["Ed Sheeran"], duration: 234, source: .lrclib)],
                        lyrics: ["l1": lyr("lr", .lrclib)])
    let f = LyricsFetcher(sources: [FakeSource(.netease), lr], cache: LyricsCache(directory: tempDir()))
    #expect(await f.lyrics(for: shape, wantTranslation: true)?.source == .lrclib)
}

@Test func translationOnUpgradesCachedLrclibLyrics() async {
    let lr = FakeSource(.lrclib, [Candidate(id: "l1", title: "Shape of You", artists: ["Ed Sheeran"], duration: 234, source: .lrclib)],
                        lyrics: ["l1": lyr("lr", .lrclib)])
    let ne = FakeSource(.netease, [Candidate(id: "n1", title: "Shape of You", artists: ["Ed Sheeran"], duration: 234, source: .netease)],
                        lyrics: ["n1": translated("ne")])
    let dir = tempDir()
    let f = LyricsFetcher(sources: [ne, lr], cache: LyricsCache(directory: dir))
    #expect(await f.lyrics(for: shape)?.source == .lrclib)
    let upgraded = await f.lyrics(for: shape, wantTranslation: true)
    #expect(upgraded?.source == .netease)
    #expect(upgraded?.hasTranslation == true)
    // Both results are kept: after a restart, original mode is LRCLIB again and translated mode NetEase.
    let restarted = LyricsFetcher(sources: [ne, lr], cache: LyricsCache(directory: dir))
    #expect(await restarted.lyrics(for: shape)?.source == .lrclib)
    #expect(await restarted.lyrics(for: shape, wantTranslation: true)?.source == .netease)
}

@Test func translationOnKeepsCachedWhenNeteaseHasNoTranslation() async {
    let lr = FakeSource(.lrclib, [Candidate(id: "l1", title: "Shape of You", artists: ["Ed Sheeran"], duration: 234, source: .lrclib)],
                        lyrics: ["l1": lyr("lr", .lrclib)])
    let ne = FakeSource(.netease, [Candidate(id: "n1", title: "Shape of You", artists: ["Ed Sheeran"], duration: 234, source: .netease)],
                        lyrics: ["n1": lyr("ne-plain", .netease)])
    let f = LyricsFetcher(sources: [ne, lr], cache: LyricsCache(directory: tempDir()))
    #expect(await f.lyrics(for: shape)?.source == .lrclib)
    // Translated modes use NetEase even when it has no translation for this song.
    #expect(await f.lyrics(for: shape, wantTranslation: true)?.source == .netease)
    let calls = ne.searchCalls
    _ = await f.lyrics(for: shape, wantTranslation: true) // tried once already: no repeat lookups
    #expect(ne.searchCalls == calls)
}


@Test @MainActor func turningTranslationOnRefetchesCurrentSong() async throws {
    let lr = FakeSource(.lrclib, [Candidate(id: "l1", title: "Shape of You", artists: ["Ed Sheeran"], duration: 234, source: .lrclib)],
                        lyrics: ["l1": lyr("lr", .lrclib)])
    let ne = FakeSource(.netease, [Candidate(id: "n1", title: "Shape of You", artists: ["Ed Sheeran"], duration: 234, source: .netease)],
                        lyrics: ["n1": translated("ne")])
    let settings = AppSettings(defaults: testDefaults())
    let model = AppModel(reader: FakeReader(PlayerSnapshot(track: shape, position: 2, isPlaying: true)),
                         fetcher: LyricsFetcher(sources: [ne, lr], cache: LyricsCache(directory: tempDir())), settings: settings)
    await model.poll()
    try await Task.sleep(for: .milliseconds(200))
    #expect(model.lyrics?.source == .lrclib)
    #expect(model.translationMissing == false) // toggle off: no note
    settings.lyricsMode = .translation
    #expect(model.translationMissing == true)
    await model.translationSettingChanged()
    #expect(model.lyrics?.source == .netease)
    #expect(model.translationMissing == false)
}

@Test @MainActor func legacyShowTranslationMigratesToBoth() {
    let d = testDefaults()
    d.set(true, forKey: "showTranslation")
    #expect(AppSettings(defaults: d).lyricsMode == .both)
}

// MARK: - Line timing for scroll speed

@Test func lineSpanForSungLine() {
    #expect(StatusDisplay.lineSpan(lyrics: gappy, position: 8, trackDuration: 30) == 7...9)
}

@Test func lineSpanForLineHeldThroughShortBreak() {
    #expect(StatusDisplay.lineSpan(lyrics: gappy, position: 5, trackDuration: 30) == 2...4)
}

@Test func lineSpanForLastLineUsesTrackEnd() {
    let l = Lyrics(lines: [LyricLine(time: 2, text: "A"), LyricLine(time: 5, text: "Z")], source: .lrclib)
    #expect(StatusDisplay.lineSpan(lyrics: l, position: 6, trackDuration: 9) == 5...9)
}

@Test func lineSpanForIntroSlotAndNilInInterlude() {
    #expect(StatusDisplay.lineSpan(lyrics: gappy, position: 1, trackDuration: 30) == 0...2) // intro: the title's slot
    #expect(StatusDisplay.lineSpan(lyrics: gappy, position: 12, trackDuration: 30) == nil)
}

@Test func scrollTimingHoldsThenFinishesBeforeLineEnds() {
    let long = ScrollTiming(lineDuration: 10)
    #expect(long.holdEnd == 1)          // capped at 1 s
    #expect(long.scrollEnd == 9.0)      // finishes 1 s early
    let short = ScrollTiming(lineDuration: 2)
    #expect(abs(short.holdEnd - 0.3) < 1e-9)   // 15 %
    #expect(abs(short.scrollEnd - 1.6) < 1e-9) // 20 % early for short lines
}

// MARK: - Estimated breaks when the LRC has no blank marker lines

// Lines every 3 s, then "D" at 9 s is followed by nothing until "E" at 30 s.
private let noBlank = Lyrics(lines: [
    LyricLine(time: 0, text: "A"), LyricLine(time: 3, text: "B"), LyricLine(time: 6, text: "C"),
    LyricLine(time: 9, text: "D"), LyricLine(time: 30, text: "E"), LyricLine(time: 33, text: "F"),
], source: .lrclib)
private let song40 = Track(title: "T", artist: "X", album: "", duration: 40)

@Test func longUnmarkedGapShowsDotsAfterEstimatedLine() {
    #expect(StatusDisplay.make(track: song40, lyrics: noBlank, position: 10, mode: .original) == .single("D"))
    #expect(StatusDisplay.make(track: song40, lyrics: noBlank, position: 13, mode: .original) == .interlude(start: 12, end: 30))
    #expect(StatusDisplay.lineSpan(lyrics: noBlank, position: 10, trackDuration: 40) == 9...12)
}

@Test func evenlySpacedLinesAreNotCut() {
    let even = Lyrics(lines: (0..<8).map { LyricLine(time: Double($0) * 4, text: "L\($0)") }, source: .lrclib)
    #expect(StatusDisplay.make(track: song40, lyrics: even, position: 11.5, mode: .original) == .single("L2"))
}

@Test func slowSongWithLongLinesIsNotCut() {
    let slow = Lyrics(lines: [LyricLine(time: 0, text: "A"), LyricLine(time: 12, text: "B"),
                              LyricLine(time: 24, text: "C"), LyricLine(time: 38, text: "D")], source: .lrclib)
    #expect(StatusDisplay.make(track: song40, lyrics: slow, position: 35, mode: .original) == .single("C"))
}

@Test func unmarkedLongOutroShowsTitleArtist() {
    let l = Lyrics(lines: [LyricLine(time: 0, text: "A"), LyricLine(time: 3, text: "B"), LyricLine(time: 6, text: "C")], source: .lrclib)
    #expect(StatusDisplay.make(track: song40, lyrics: l, position: 7, mode: .original) == .single("C"))
    #expect(StatusDisplay.make(track: song40, lyrics: l, position: 20, mode: .original) == .info("T – X"))
}

// MARK: - Entrance animation choice

@Test @MainActor func modelRemembersPreviousDisplay() async throws {
    let reader = FakeReader(PlayerSnapshot(track: shape, position: 2, isPlaying: true))
    let model = makeModel(reader)
    await model.poll()
    try await Task.sleep(for: .milliseconds(200))
    model.tick(now: Date())
    #expect(model.currentDisplay == .single("A-line"))
    #expect(model.previousDisplay == .noLyrics("Shape of You – Ed Sheeran"))
    model.tick(now: Date()) // unchanged display must not overwrite previousDisplay
    #expect(model.previousDisplay == .noLyrics("Shape of You – Ed Sheeran"))
}

// MARK: - Playback controls & artwork

/// Fake Music.app: records commands and changes its snapshot like the real player would.
final class FakePlayer: PlayerControl, @unchecked Sendable {
    let reader: FakeReader
    var commands: [String] = []
    var artworkByTitle: [String: Data] = [:]
    var artworkDelay: Double = 0
    var nextSnapshot: PlayerSnapshot?

    init(_ reader: FakeReader) { self.reader = reader }

    func playPause() async {
        commands.append("playPause")
        if var s = reader.snapshot { s.isPlaying.toggle(); reader.snapshot = s }
    }
    func nextTrack() async { commands.append("next"); if let n = nextSnapshot { reader.snapshot = n } }
    func previousTrack() async { commands.append("previous") }
    func seek(to position: TimeInterval) async {
        commands.append("seek \(position)")
        reader.snapshot?.position = position
    }
    func artwork() async -> Data? {
        let title = reader.snapshot?.track?.title ?? ""
        if artworkDelay > 0 { try? await Task.sleep(for: .seconds(artworkDelay)) }
        return artworkByTitle[title]
    }
}

@MainActor private func makeControlledModel(_ reader: FakeReader, _ player: FakePlayer) -> AppModel {
    let lr = FakeSource(.lrclib, [
        Candidate(id: "a", title: "Shape of You", artists: ["Ed Sheeran"], duration: 234, source: .lrclib),
        Candidate(id: "b", title: "Perfect", artists: ["Ed Sheeran"], duration: 263, source: .lrclib),
    ], lyrics: ["a": Lyrics(lines: [LyricLine(time: 1, text: "A1"), LyricLine(time: 60, text: "A60")], source: .lrclib),
                "b": lyr("B-line", .lrclib)])
    return AppModel(reader: reader, fetcher: LyricsFetcher(sources: [lr, FakeSource(.netease)], cache: LyricsCache(directory: tempDir())),
                    settings: AppSettings(defaults: testDefaults()), control: player)
}

@Test @MainActor func seekMovesLyricsImmediately() async throws {
    let reader = FakeReader(PlayerSnapshot(track: shape, position: 2, isPlaying: true))
    let player = FakePlayer(reader)
    let model = makeControlledModel(reader, player)
    await model.poll()
    try await Task.sleep(for: .milliseconds(200))
    await model.seek(to: 61)
    #expect(player.commands == ["seek 61.0"])
    #expect(abs(model.position(now: Date()) - 61) < 0.2)
    #expect(model.currentDisplay == .single("A60"))
}

@Test @MainActor func playPauseRepollsAtOnce() async {
    let reader = FakeReader(PlayerSnapshot(track: shape, position: 2, isPlaying: true))
    let player = FakePlayer(reader)
    let model = makeControlledModel(reader, player)
    await model.poll()
    await model.playPause()
    #expect(player.commands == ["playPause"])
    #expect(model.isPlaying == false)
}

@Test @MainActor func nextTrackSwitchesSongAtOnce() async {
    let reader = FakeReader(PlayerSnapshot(track: shape, position: 2, isPlaying: true))
    let player = FakePlayer(reader)
    player.nextSnapshot = PlayerSnapshot(track: perfect, position: 0, isPlaying: true)
    let model = makeControlledModel(reader, player)
    await model.poll()
    await model.nextTrack()
    #expect(player.commands == ["next"])
    #expect(model.track == perfect)
}

@Test @MainActor func artworkLoadsForNewTrackAndStaleOneIsDropped() async throws {
    let reader = FakeReader(PlayerSnapshot(track: shape, position: 2, isPlaying: true))
    let player = FakePlayer(reader)
    player.artworkByTitle = ["Shape of You": Data([1]), "Perfect": Data([2])]
    let model = makeControlledModel(reader, player)
    await model.poll()
    try await Task.sleep(for: .milliseconds(150))
    #expect(model.artwork == Data([1]))
    player.artworkDelay = 0.3
    reader.snapshot = PlayerSnapshot(track: perfect, position: 0, isPlaying: true)
    await model.poll()
    #expect(model.artwork == nil) // old cover cleared right away
    try await Task.sleep(for: .milliseconds(500))
    #expect(model.artwork == Data([2]))
}

// MARK: - Intro: song info first, then dots

private let amaz = Track(title: "季節は次々死んでいく", artist: "amazarashi", album: "", duration: 339)
// NetEase style: credits stacked at 0 s, a blank line, first real lyric at 21.49 s.
private let creditsIntro = Lyrics(lines: [
    LyricLine(time: 0, text: "作词 : 秋田ひろむ"), LyricLine(time: 0, text: "作曲 : 秋田ひろむ"),
    LyricLine(time: 0, text: "编曲 : 出羽良彰/amazarashi"), LyricLine(time: 0, text: ""),
    LyricLine(time: 21.49, text: "季節は次々死んでいく"), LyricLine(time: 26.53, text: "絶命の声が風になる"),
], source: .netease)

@Test func creditLinesAreRecognized() {
    #expect(StatusDisplay.isCredit("作词 : 秋田ひろむ"))
    #expect(StatusDisplay.isCredit("作曲：周杰伦"))
    #expect(StatusDisplay.isCredit("Composer: John"))
    #expect(!StatusDisplay.isCredit("季節は次々死んでいく"))
    #expect(!StatusDisplay.isCredit("Baby: I love you so much tonight and forever"))
}

@Test func longIntroFirstHalfCyclesSongInfo() {
    // First half = 10.745 s shared by 4 items (title + 3 credits) ≈ 2.69 s each.
    #expect(StatusDisplay.make(track: amaz, lyrics: creditsIntro, position: 1, mode: .original) == .info("季節は次々死んでいく – amazarashi"))
    #expect(StatusDisplay.make(track: amaz, lyrics: creditsIntro, position: 3, mode: .original) == .info("作词 : 秋田ひろむ"))
    #expect(StatusDisplay.make(track: amaz, lyrics: creditsIntro, position: 10.5, mode: .original) == .info("编曲 : 出羽良彰/amazarashi"))
}

@Test func longIntroSecondHalfShowsDots() {
    #expect(StatusDisplay.make(track: amaz, lyrics: creditsIntro, position: 12, mode: .original) == .interlude(start: 10.745, end: 21.49))
    #expect(StatusDisplay.make(track: amaz, lyrics: creditsIntro, position: 22, mode: .original) == .single("季節は次々死んでいく"))
}

@Test func shortIntroCyclesInfoWithMinimumSlot() {
    // 6 s intro: room for only 2 items of ≥ 2.5 s → title, then the first credit.
    let l = Lyrics(lines: [LyricLine(time: 0, text: "作词 : A"), LyricLine(time: 0, text: "作曲 : B"),
                           LyricLine(time: 0, text: "编曲 : C"), LyricLine(time: 6, text: "First")], source: .netease)
    #expect(StatusDisplay.make(track: qingtian, lyrics: l, position: 1, mode: .original) == .info("晴天 – 周杰倫"))
    #expect(StatusDisplay.make(track: qingtian, lyrics: l, position: 4, mode: .original) == .info("作词 : A"))
    #expect(StatusDisplay.make(track: qingtian, lyrics: l, position: 5.9, mode: .original) == .info("作词 : A"))
}

@Test func timedCreditLinesAreNotShownAsLyrics() {
    // 晴天-style: credits one second apart, then the song.
    let l = Lyrics(lines: (0..<5).map { LyricLine(time: Double($0), text: "作词\($0) : 周杰伦") } + [LyricLine(time: 9, text: "故事的小黄花")],
                   source: .netease)
    #expect(StatusDisplay.make(track: qingtian, lyrics: l, position: 1.5, mode: .original) == .info("晴天 – 周杰倫"))
    #expect(StatusDisplay.make(track: qingtian, lyrics: l, position: 9.5, mode: .original) == .single("故事的小黄花"))
}

@Test func longIntroWithoutCreditsShowsTitleThenDots() {
    let l = Lyrics(lines: [LyricLine(time: 20, text: "A"), LyricLine(time: 23, text: "B")], source: .lrclib)
    #expect(StatusDisplay.make(track: qingtian, lyrics: l, position: 5, mode: .original) == .info("晴天 – 周杰倫"))
    #expect(StatusDisplay.make(track: qingtian, lyrics: l, position: 15, mode: .original) == .interlude(start: 10, end: 20))
}

@Test func introInfoItemsHaveTheirSlotAsScrollSpan() {
    // 4 items share the first 10.745 s → each slot ≈ 2.686 s; scrolling must fit inside its slot.
    let span = StatusDisplay.lineSpan(lyrics: creditsIntro, position: 3, trackDuration: 339)
    #expect(span != nil)
    if let span {
        #expect(abs(span.lowerBound - 10.745 / 4) < 1e-6)
        #expect(abs(span.upperBound - 10.745 / 2) < 1e-6)
    }
    // Dots half of the intro: nothing to scroll.
    #expect(StatusDisplay.lineSpan(lyrics: creditsIntro, position: 12, trackDuration: 339) == nil)
}

// MARK: - Multiple players (Apple Music + Spotify)

private func snap(_ title: String, playing: Bool) -> PlayerSnapshot {
    PlayerSnapshot(track: Track(title: title, artist: "X", album: "", duration: 200), position: 1, isPlaying: playing)
}

@Test func choosesThePlayingPlayer() {
    #expect(PlayerChooser.choose([("music", snap("a", playing: false)), ("spotify", snap("b", playing: true))], previous: "music") == "spotify")
}

@Test func keepsCurrentWhenBothPlay() {
    #expect(PlayerChooser.choose([("music", snap("a", playing: true)), ("spotify", snap("b", playing: true))], previous: "spotify") == "spotify")
}

@Test func keepsPreviousWhenNothingPlays() {
    #expect(PlayerChooser.choose([("music", snap("a", playing: false)), ("spotify", snap("b", playing: false))], previous: "spotify") == "spotify")
}

@Test func fallsBackToARunningPlayerWithATrack() {
    #expect(PlayerChooser.choose([("music", nil), ("spotify", snap("b", playing: false))], previous: "music") == "spotify")
    #expect(PlayerChooser.choose([("music", nil), ("spotify", nil)], previous: "music") == nil)
}

@Test @MainActor func multiPlayerReadsAndControlsTheChosenOne() async {
    let musicReader = FakeReader(snap("a", playing: false)), spotReader = FakeReader(snap("b", playing: true))
    let music = FakePlayer(musicReader), spot = FakePlayer(spotReader)
    let multi = MultiPlayer([("music", musicReader, music), ("spotify", spotReader, spot)])
    #expect(await multi.read()?.track?.title == "b")
    await multi.playPause()
    #expect(spot.commands == ["playPause"])
    #expect(music.commands.isEmpty)
}

@Test func spotifyStyleSuffixIgnoredInTitle() {
    #expect(TextNormalize.normalize("Hey Jude - Remastered 2015") == TextNormalize.normalize("Hey Jude"))
    #expect(TextNormalize.normalize("Shallow - Radio Edit") == TextNormalize.normalize("Shallow"))
    #expect(TextNormalize.normalize("Love Story - Taylor's Version") == TextNormalize.normalize("Love Story"))
    #expect(TextNormalize.normalize("Rock - Paper - Scissors") != TextNormalize.normalize("Rock")) // ordinary dash kept
}

// MARK: - Hover media controls

@Test @MainActor func hoverControlsSettingDefaultsOffAndPersists() {
    let d = testDefaults()
    #expect(AppSettings(defaults: d).hoverControls == false)
    AppSettings(defaults: d).hoverControls = true
    #expect(AppSettings(defaults: d).hoverControls == true)
}

@Test func hoverZonesMapClicksToButtons() {
    // Text area starts at x = 22 and is 200 wide → centre 122; buttons at 86, 122, 158 (±16).
    let z = HoverControls(textOriginX: 22, textWidth: 200)
    #expect(z.button(atX: 122) == .playPause)
    #expect(z.button(atX: 86) == .previous)
    #expect(z.button(atX: 160) == .next)
    #expect(z.button(atX: 104) == nil) // between buttons
    #expect(z.button(atX: 10) == nil)  // the ♪ icon → opens the panel as usual
}

// MARK: - Instant play/pause feedback

/// Like FakePlayer, but the player only reports the new state after a delay (as Music does).
final class LaggyPlayer: PlayerControl, @unchecked Sendable {
    let reader: FakeReader
    init(_ reader: FakeReader) { self.reader = reader }
    func playPause() async {
        Task { [reader] in
            try? await Task.sleep(for: .milliseconds(300))
            if var s = reader.snapshot { s.isPlaying.toggle(); reader.snapshot = s }
        }
    }
    func nextTrack() async {}
    func previousTrack() async {}
    func seek(to position: TimeInterval) async {}
    func artwork() async -> Data? { nil }
}

@Test @MainActor func playPauseFlipsStateImmediatelyAndIgnoresStaleReads() async throws {
    let reader = FakeReader(PlayerSnapshot(track: shape, position: 2, isPlaying: true))
    let model = AppModel(reader: reader, fetcher: LyricsFetcher(sources: [FakeSource(.lrclib)], cache: LyricsCache(directory: tempDir())),
                         settings: AppSettings(defaults: testDefaults()), control: LaggyPlayer(reader))
    await model.poll()
    #expect(model.isPlaying == true)
    await model.playPause()
    #expect(model.isPlaying == false)      // flipped at once
    await model.poll()                     // player still says "playing" (stale)
    #expect(model.isPlaying == false)
    try await Task.sleep(for: .milliseconds(400))
    await model.poll()                     // player caught up
    #expect(model.isPlaying == false)
}

@Test @MainActor func staleGraceExpires() async throws {
    // If the player never changes (command ignored), the real state wins after the grace period.
    let reader = FakeReader(PlayerSnapshot(track: shape, position: 2, isPlaying: true))
    let player = FakePlayer(reader)
    let model = makeControlledModel(reader, player)
    await model.poll()
    reader.snapshot = PlayerSnapshot(track: shape, position: 2, isPlaying: true)
    model.expectPlaying(false, for: 0.2)
    #expect(model.isPlaying == false)
    try await Task.sleep(for: .milliseconds(300))
    await model.poll()
    #expect(model.isPlaying == true)
}

// MARK: - Both sources fetched up front

@Test func switchingToTranslationNeedsNoNewSearch() async throws {
    let lr = FakeSource(.lrclib, [Candidate(id: "l1", title: "Shape of You", artists: ["Ed Sheeran"], duration: 234, source: .lrclib)],
                        lyrics: ["l1": lyr("lr", .lrclib)])
    let ne = FakeSource(.netease, [Candidate(id: "n1", title: "Shape of You", artists: ["Ed Sheeran"], duration: 234, source: .netease)],
                        lyrics: ["n1": translated("ne")])
    let f = LyricsFetcher(sources: [ne, lr], cache: LyricsCache(directory: tempDir()))
    #expect(await f.lyrics(for: shape)?.source == .lrclib)
    try await Task.sleep(for: .milliseconds(100)) // NetEase prefetch finishes in the background
    #expect(ne.searchCalls == 1)
    #expect(await f.lyrics(for: shape, wantTranslation: true)?.source == .netease)
    #expect(ne.searchCalls == 1) // no new lookup on switching
    #expect(lr.searchCalls == 1)
}

@Test func firstDisplayDoesNotWaitForTheOtherSource() async {
    let lr = FakeSource(.lrclib, [Candidate(id: "l1", title: "Shape of You", artists: ["Ed Sheeran"], duration: 234, source: .lrclib)],
                        lyrics: ["l1": lyr("lr", .lrclib)])
    let ne = FakeSource(.netease, [Candidate(id: "n1", title: "Shape of You", artists: ["Ed Sheeran"], duration: 234, source: .netease)],
                        lyrics: ["n1": translated("ne")])
    ne.delay = 1.0
    let f = LyricsFetcher(sources: [ne, lr], cache: LyricsCache(directory: tempDir()))
    let start = Date()
    #expect(await f.lyrics(for: shape)?.source == .lrclib)
    #expect(Date().timeIntervalSince(start) < 0.5)
}

@Test func prefetchedResultsSurviveRestart() async throws {
    let lr = FakeSource(.lrclib, [Candidate(id: "l1", title: "Shape of You", artists: ["Ed Sheeran"], duration: 234, source: .lrclib)],
                        lyrics: ["l1": lyr("lr", .lrclib)])
    let ne = FakeSource(.netease, [Candidate(id: "n1", title: "Shape of You", artists: ["Ed Sheeran"], duration: 234, source: .netease)],
                        lyrics: ["n1": translated("ne")])
    let dir = tempDir()
    _ = await LyricsFetcher(sources: [ne, lr], cache: LyricsCache(directory: dir)).lyrics(for: shape)
    try await Task.sleep(for: .milliseconds(100))
    let again = LyricsFetcher(sources: [ne, lr], cache: LyricsCache(directory: dir))
    #expect(await again.lyrics(for: shape, wantTranslation: true)?.source == .netease)
    #expect(ne.searchCalls == 1 && lr.searchCalls == 1)
}

@Test func legacyCacheFileIsReadAsTierOneResult() async throws {
    let dir = tempDir()
    let key = "\(TextNormalize.normalize(shape.artist))-\(TextNormalize.normalize(shape.title))-\(Int(shape.duration))"
    let legacy = #"{"lyrics":{"lines":[{"time":1,"text":"old"}],"source":"lrclib"}}"#
    try legacy.write(to: dir.appendingPathComponent(key + ".json"), atomically: true, encoding: .utf8)
    let lr = FakeSource(.lrclib)
    let f = LyricsFetcher(sources: [lr, FakeSource(.netease)], cache: LyricsCache(directory: dir))
    #expect(await f.lyrics(for: shape)?.lines.first?.text == "old")
    #expect(lr.searchCalls == 0) // not re-downloaded
}

@Test func notFoundIsCachedSoItIsNotSearchedAgain() async throws {
    let dir = tempDir()
    let lr = FakeSource(.lrclib), ne = FakeSource(.netease) // neither has the song
    _ = await LyricsFetcher(sources: [lr, ne], cache: LyricsCache(directory: dir)).lyrics(for: shape)
    try await Task.sleep(for: .milliseconds(100))
    _ = await LyricsFetcher(sources: [lr, ne], cache: LyricsCache(directory: dir)).lyrics(for: shape)
    #expect(lr.searchCalls == 1)
    #expect(ne.searchCalls == 1)
}

// MARK: - Cache size limit (LRU)

@Test func cacheKeepsOnlyTheMostRecentlyUsedSongs() async throws {
    let dir = tempDir()
    let cache = LyricsCache(directory: dir, limit: 3)
    let tracks = (1...4).map { Track(title: "Song\($0)", artist: "A", album: "", duration: 200) }
    let r = SourceResult(lyrics: lyr("x", .lrclib), tier: 1)
    for t in tracks.prefix(3) { cache.save(r, from: .lrclib, for: t); try await Task.sleep(for: .milliseconds(20)) }
    _ = cache.results(for: tracks[0])          // Song1 played again → most recently used
    try await Task.sleep(for: .milliseconds(20))
    cache.save(r, from: .lrclib, for: tracks[3]) // 4th song → over the limit
    #expect(cache.results(for: tracks[0])[.lrclib] != nil)
    #expect(cache.results(for: tracks[1]).isEmpty) // Song2: least recently used → evicted
    #expect(cache.results(for: tracks[2])[.lrclib] != nil)
    #expect(cache.results(for: tracks[3])[.lrclib] != nil)
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).count == 3)
}

@Test func defaultCacheLimitIs500() {
    #expect(LyricsCache.defaultLimit == 500)
}

// MARK: - Buffering: "playing" but the position doesn't move

@Test @MainActor func stalledPlaybackFreezesTheClockButNotThePlayIcon() async throws {
    let reader = FakeReader(PlayerSnapshot(track: shape, position: 0.2, isPlaying: true))
    let model = makeControlledModel(reader, FakePlayer(reader))
    await model.poll()
    try await Task.sleep(for: .milliseconds(300))
    await model.poll()                               // still 0.2 → buffering
    #expect(model.isPlaying == true)                 // ⏯ keeps showing "playing"
    #expect(model.isAdvancing == false)              // but the clock doesn't run
    let p1 = model.position(now: Date())
    try await Task.sleep(for: .milliseconds(300))
    #expect(abs(model.position(now: Date()) - p1) < 0.01)
    try await playFor(0.7, from: 0.2, model, reader, track: shape) // moving again
    #expect(model.isAdvancing == true)
}

@Test @MainActor func pausedIsNotAdvancingEither() async {
    let reader = FakeReader(PlayerSnapshot(track: shape, position: 5, isPlaying: false))
    let model = makeControlledModel(reader, FakePlayer(reader))
    await model.poll()
    #expect(model.isPlaying == false)
    #expect(model.isAdvancing == false)
}

// MARK: - Playback is verified before the clock (and scrolling) runs

/// Feeds reads of a song that really plays (1 s of song per second) until it has had time to be verified.
@MainActor private func playFor(_ seconds: Double, from start: Double, _ model: AppModel, _ reader: FakeReader, track: Track) async throws {
    let t0 = Date()
    repeat {
        reader.snapshot = PlayerSnapshot(track: track, position: start + Date().timeIntervalSince(t0), isPlaying: true)
        await model.poll()
        try await Task.sleep(for: .milliseconds(200))
    } while Date().timeIntervalSince(t0) < seconds
}

@Test @MainActor func sayingPlayingIsNotEnoughToRunTheClock() async {
    let reader = FakeReader(PlayerSnapshot(track: shape, position: 0, isPlaying: true))
    let model = makeControlledModel(reader, FakePlayer(reader))
    await model.poll()
    #expect(model.isPlaying == true)    // ⏯ follows the player
    #expect(model.isAdvancing == false) // scrolling waits for proof
}

@Test @MainActor func movingPositionStartsTheClock() async throws {
    let reader = FakeReader(nil)
    let model = makeControlledModel(reader, FakePlayer(reader))
    try await playFor(0.7, from: 0, model, reader, track: shape)
    #expect(model.isAdvancing == true)
}

@Test @MainActor func trackChangeNeedsVerifyingAgain() async throws {
    let reader = FakeReader(nil)
    let model = makeControlledModel(reader, FakePlayer(reader))
    try await playFor(0.7, from: 10, model, reader, track: shape)
    reader.snapshot = PlayerSnapshot(track: perfect, position: 0, isPlaying: true)
    await model.poll()
    #expect(model.isAdvancing == false)
}

@Test @MainActor func pressingPlayFlipsTheIconButWaitsToScroll() async {
    let reader = FakeReader(PlayerSnapshot(track: shape, position: 5, isPlaying: false))
    let model = makeControlledModel(reader, FakePlayer(reader))
    await model.poll()
    await model.playPause()
    #expect(model.isPlaying == true)
    #expect(model.isAdvancing == false)
}

@Test @MainActor func seekNeedsVerifyingAgain() async throws {
    let reader = FakeReader(nil)
    let model = makeControlledModel(reader, FakePlayer(reader))
    try await playFor(0.7, from: 10, model, reader, track: shape)
    await model.seek(to: 90)
    #expect(abs(model.position(now: Date()) - 90) < 0.01) // lyrics jump at once
    #expect(model.isAdvancing == false)
}

@Test @MainActor func creepingWhileBufferingIsNotPlaying() async throws {
    let reader = FakeReader(nil)
    let model = makeControlledModel(reader, FakePlayer(reader))
    for position in [0.0, 0.07, 0.14, 0.21] {
        reader.snapshot = PlayerSnapshot(track: shape, position: position, isPlaying: true)
        await model.poll()
        #expect(model.isAdvancing == false)
        try await Task.sleep(for: .milliseconds(400))
    }
}

private func verdicts(_ reads: [(at: Double, position: Double)]) -> [Bool] {
    var v = PlaybackVerifier()
    let t0 = Date(timeIntervalSince1970: 0)
    return reads.map { v.observe(track: shape, position: $0.position, isPlaying: true, at: t0.addingTimeInterval($0.at)) }
}

@Test func twoAdvancesVerifyPlayback() {
    #expect(verdicts([(0, 0), (0.25, 0.25), (0.5, 0.5)]) == [false, false, true])
}

@Test func oneHopThenStuckIsNotPlayback() {
    #expect(verdicts([(0, 0), (0.25, 0.3), (0.5, 0.3), (0.75, 0.3), (1, 0.3)]) == Array(repeating: false, count: 5))
}

@Test func slightlyLateReadDoesNotBreakVerifiedPlayback() {
    #expect(verdicts([(0, 0), (0.25, 0.25), (0.5, 0.5), (1.1, 1.0), (1.6, 1.6)]).suffix(3) == [true, true, true])
}

@Test func coarsePositionUpdatesStillVerify() {
    let reads = stride(from: 0.0, through: 2, by: 0.25).map { (at: $0, position: ($0 / 0.45).rounded(.down) * 0.45) }
    #expect(verdicts(reads).last == true)
}

@Test func extraPollRightAfterAnotherChangesNothing() {
    #expect(verdicts([(0, 0), (0.25, 0.25), (0.5, 0.5), (0.52, 0.52), (0.53, 0.52)]).suffix(3) == [true, true, true])
}

@Test func stallAndBackwardJumpUnverify() {
    #expect(verdicts([(0, 0), (0.25, 0.25), (0.5, 0.5), (1, 0.5)]).last == false)
    #expect(verdicts([(0, 9), (0.25, 9.25), (0.5, 9.5), (1, 0)]).last == false) // repeat-one
}

@Test func fastPollingOnlyWhileWaitingAndOnlyBriefly() {
    var v = PlaybackVerifier()
    let t0 = Date(timeIntervalSince1970: 0)
    _ = v.observe(track: shape, position: 0, isPlaying: true, at: t0)
    #expect(v.wantsFastPolling(at: t0.addingTimeInterval(1)))
    #expect(!v.wantsFastPolling(at: t0.addingTimeInterval(6)))
    _ = v.observe(track: shape, position: 0, isPlaying: false, at: t0.addingTimeInterval(7))
    #expect(!v.wantsFastPolling(at: t0.addingTimeInterval(7)))
}

// MARK: - Dots need a break of 8 s or more (intro and outro keep their own rules)

private let song60 = Track(title: "T", artist: "A", album: "", duration: 60)

private func markedBreak(_ seconds: Double) -> Lyrics {
    Lyrics(lines: [LyricLine(time: 2, text: "A"), LyricLine(time: 4, text: ""), LyricLine(time: 4 + seconds, text: "B")], source: .lrclib)
}

/// 3 s lines, then `gap` seconds from "D" (at 11 s) to the next entry, without a blank marker.
private func unmarkedGap(_ gap: Double) -> Lyrics {
    Lyrics(lines: [(2.0, "A"), (5, "B"), (8, "C"), (11, "D"), (11 + gap, "E"), (14 + gap, "F"), (17 + gap, "G")]
        .map { LyricLine(time: $0.0, text: $0.1) }, source: .lrclib)
}

@Test func markedBreakUnderEightSecondsKeepsTheLine() {
    for seconds in [5.0, 7.9] {
        let l = markedBreak(seconds)
        #expect(StatusDisplay.make(track: song60, lyrics: l, position: 4.5, mode: .original) == .single("A"))
        #expect(StatusDisplay.lineSpan(lyrics: l, position: 4.5, trackDuration: 60) != nil)
    }
}

@Test func markedBreakOfEightSecondsShowsDots() {
    #expect(StatusDisplay.make(track: song60, lyrics: markedBreak(8), position: 4.5, mode: .original) == .interlude(start: 4, end: 12))
}

@Test func estimatedBreakAlsoNeedsEightSeconds() {
    // 3 s sung, so 10.5 s leaves a 7.5 s break and 11 s leaves 8 s.
    #expect(StatusDisplay.make(track: song60, lyrics: unmarkedGap(10.5), position: 15, mode: .original) == .single("D"))
    #expect(StatusDisplay.make(track: song60, lyrics: unmarkedGap(11), position: 15, mode: .original) == .interlude(start: 14, end: 22))
}

@Test func outroStillSwitchesToTheTitleWithFiveSecondsLeft() {
    let l = Lyrics(lines: [(2.0, "A"), (5, "B"), (8, "C"), (11, "D")].map { LyricLine(time: $0.0, text: $0.1) }, source: .lrclib)
    let track = Track(title: "T", artist: "A", album: "", duration: 21.5) // 3 s sung, 7.5 s left
    #expect(StatusDisplay.make(track: track, lyrics: l, position: 15, mode: .original) == .info("T – A"))
}

@Test func introOverTenSecondsStillShowsDotsInItsSecondHalf() {
    let l = Lyrics(lines: [LyricLine(time: 12, text: "A")], source: .lrclib)
    #expect(StatusDisplay.make(track: song60, lyrics: l, position: 7, mode: .original) == .interlude(start: 6, end: 12))
}

// MARK: - Failures are not "not found"

private let shapeExact = Candidate(id: "exact", title: "Shape of You", artists: ["Ed Sheeran"], duration: 234, source: .netease)
private let shapeLong = Candidate(id: "long", title: "Shape of You", artists: ["Ed Sheeran"], duration: 300, source: .netease)

@Test func failedLyricsRequestIsRetriedNextTime() async {
    let ne = FakeSource(.netease, [shapeExact], lyrics: ["exact": lyr("found", .netease)])
    ne.failingIDs = ["exact"]
    let dir = tempDir()
    #expect(await LyricsFetcher(sources: [ne], cache: LyricsCache(directory: dir)).lyrics(for: shape) == nil)
    ne.failingIDs = [] // network is back
    #expect(await LyricsFetcher(sources: [ne], cache: LyricsCache(directory: dir)).lyrics(for: shape)?.lines.first?.text == "found")
}

@Test func fallbackAfterAFailedRequestIsShownButNotCached() async {
    let ne = FakeSource(.netease, [shapeExact, shapeLong], lyrics: ["exact": lyr("best", .netease), "long": lyr("fallback", .netease)])
    ne.failingIDs = ["exact"]
    let dir = tempDir()
    #expect(await LyricsFetcher(sources: [ne], cache: LyricsCache(directory: dir)).lyrics(for: shape)?.lines.first?.text == "fallback")
    ne.failingIDs = []
    #expect(await LyricsFetcher(sources: [ne], cache: LyricsCache(directory: dir)).lyrics(for: shape)?.lines.first?.text == "best")
}

@Test func failureBelowTheChosenMatchDoesNotPreventCaching() async {
    let ne = FakeSource(.netease, [shapeExact, shapeLong], lyrics: ["exact": lyr("best", .netease)])
    ne.failingIDs = ["long"]
    let dir = tempDir()
    _ = await LyricsFetcher(sources: [ne], cache: LyricsCache(directory: dir)).lyrics(for: shape)
    _ = await LyricsFetcher(sources: [ne], cache: LyricsCache(directory: dir)).lyrics(for: shape)
    #expect(ne.searchCalls == 1)
}

@Test(arguments: [#"{"code":-460,"msg":"blocked"}"#, #"{"code":400}"#, #"{"code":405,"result":{}}"#])
func neteaseSearchErrorCodeThrows(body: String) {
    #expect(throws: (any Error).self) { try NetEaseSource.parseSearch(Data(body.utf8)) }
}

@Test(arguments: [#"{"code":-460,"msg":"blocked"}"#, #"{"code":405}"#])
func neteaseLyricsErrorCodeThrows(body: String) {
    #expect(throws: (any Error).self) { try NetEaseSource.parseLyrics(Data(body.utf8)) }
}

@Test func neteaseGenuineEmptyAnswersAreNotErrors() throws {
    #expect(try NetEaseSource.parseSearch(Data(#"{"result":{"songCount":0},"code":200}"#.utf8)).isEmpty)
    #expect(try NetEaseSource.parseLyrics(Data(#"{"uncollected":true,"lrc":{"lyric":""},"code":200}"#.utf8)) == nil)
}

private func writeUnversionedCache(_ results: String, in dir: URL) throws {
    try #"{"results":\#(results)}"#.write(to: dir.appendingPathComponent("edsheeran-shapeofyou-234.json"), atomically: true, encoding: .utf8)
}

@Test func oldAllNotFoundEntryIsSearchedAgain() async throws {
    let dir = tempDir()
    try writeUnversionedCache(#"{"lrclib":{"tier":0},"netease":{"tier":0}}"#, in: dir)
    let ne = FakeSource(.netease, [shapeExact], lyrics: ["exact": lyr("found", .netease)])
    let f = LyricsFetcher(sources: [FakeSource(.lrclib), ne], cache: LyricsCache(directory: dir))
    #expect(await f.lyrics(for: shape)?.lines.first?.text == "found")
}

@Test func recheckOfOldEntryKeepsRetryingTheSourceThatFailed() async throws {
    let dir = tempDir()
    try writeUnversionedCache(#"{"lrclib":{"tier":0},"netease":{"tier":0}}"#, in: dir)
    let lr = FakeSource(.lrclib), ne = FakeSource(.netease, error: URLError(.timedOut))
    _ = await LyricsFetcher(sources: [lr, ne], cache: LyricsCache(directory: dir)).lyrics(for: shape)
    _ = await LyricsFetcher(sources: [lr, ne], cache: LyricsCache(directory: dir)).lyrics(for: shape)
    #expect(lr.searchCalls == 1) // its fresh "not found" is trusted
    #expect(ne.searchCalls == 2)
}

@Test func oldEntryWithLyricsIsNotSearchedAgain() async throws {
    let dir = tempDir()
    try writeUnversionedCache(#"{"lrclib":{"tier":1,"lyrics":{"lines":[{"time":1,"text":"old"}],"source":"lrclib"}},"netease":{"tier":0}}"#, in: dir)
    let lr = FakeSource(.lrclib), ne = FakeSource(.netease)
    #expect(await LyricsFetcher(sources: [lr, ne], cache: LyricsCache(directory: dir)).lyrics(for: shape)?.lines.first?.text == "old")
    #expect(lr.searchCalls == 0 && ne.searchCalls == 0)
}

@Test(arguments: [false, true]) @MainActor
func switchingToTranslationWhileLoadingFinishesLoading(found: Bool) async throws {
    let ne = FakeSource(.netease, found ? [shapeExact] : [], lyrics: ["exact": lyr("found", .netease)])
    ne.delay = 0.3
    let settings = AppSettings(defaults: testDefaults())
    settings.lyricsMode = .original
    let model = AppModel(reader: FakeReader(PlayerSnapshot(track: shape, position: 0, isPlaying: true)),
                         fetcher: LyricsFetcher(sources: [ne], cache: LyricsCache(directory: tempDir())), settings: settings)
    await model.poll()
    #expect(model.isLoading)
    settings.lyricsMode = .translation
    await model.translationSettingChanged()
    #expect(!model.isLoading)
    #expect((model.lyrics != nil) == found)
}

// MARK: - Break start borrowed from the other source

private let breakSong = Track(title: "Break", artist: "Band", album: "", duration: 300)

private func timed(_ source: LyricsSourceID, _ entries: [(TimeInterval, String)]) -> Lyrics {
    Lyrics(lines: entries.map { LyricLine(time: $0.0, text: $0.1) }, source: source)
}

/// No blank marker, four phrases merged into one line at 211.61. Estimated end: 211.61 + 4 = 215.61.
private let mergedLine = timed(.netease, [(188, "a"), (192, "b"), (196, "c"), (200, "d"), (204, "e"), (208, "f"),
                                          (211.61, "merged"), (241.57, "g"), (245.57, "h"), (249.57, "i"), (253.57, "j")])

/// The other source: the phrases one by one, then a blank marker at 227.9.
private func markedSource(start: TimeInterval = 211.70, next: TimeInterval = 241.44,
                          middle: [(TimeInterval, String)] = [(215.2, "p2"), (218.96, "p3"), (222.66, "p4"), (227.9, "")]) -> Lyrics {
    timed(.lrclib, [(208, "f"), (start, "p1")] + middle + [(next, "g"), (249, "i")])
}

/// What the fetcher returns in a translated mode when both sources are cached.
private func fetched(_ chosen: Lyrics, _ other: Lyrics, otherTier: Int = 1) async throws -> Lyrics {
    let cache = LyricsCache(directory: tempDir())
    cache.save(SourceResult(lyrics: chosen, tier: 1), from: .netease, for: breakSong)
    cache.save(SourceResult(lyrics: other, tier: otherTier), from: .lrclib, for: breakSong)
    let f = LyricsFetcher(sources: [FakeSource(.netease), FakeSource(.lrclib)], cache: cache)
    return try #require(await f.lyrics(for: breakSong, wantTranslation: true))
}

private func shown(_ l: Lyrics, at position: TimeInterval) -> StatusDisplay {
    StatusDisplay.make(track: breakSong, lyrics: l, position: position, mode: .original)
}

@Test func unmarkedBreakStartsAtTheOtherSourcesMarker() async throws {
    let l = try await fetched(mergedLine, markedSource())
    #expect(shown(l, at: 227.8) == .single("merged"))
    #expect(shown(l, at: 228) == .interlude(start: 227.9, end: 241.57))
    #expect(StatusDisplay.lineSpan(lyrics: l, position: 220, trackDuration: 300) == 211.61...227.9) // scroll pace
    #expect(l.source == .netease)
    #expect(l.lines.map(\.text) == mergedLine.lines.map(\.text))
}

@Test func borrowedMarkerKeepsTheTranslation() async throws {
    var chosen = mergedLine
    chosen.lines[6].translation = "译"
    let l = try await fetched(chosen, markedSource())
    #expect(StatusDisplay.make(track: breakSong, lyrics: l, position: 220, mode: .translation) == .single("译"))
}

@Test func firstOfSeveralTrailingBlanksStartsTheBreak() async throws {
    let l = try await fetched(mergedLine, markedSource(middle: [(220, "p2"), (226, ""), (230, "")]))
    #expect(shown(l, at: 227) == .interlude(start: 226, end: 241.57))
}

@Test func breathBeforeMoreSingingIsNotTheBreak() async throws {
    let l = try await fetched(mergedLine, markedSource(middle: [(214, ""), (216, "p2"), (227.9, "")]))
    #expect(shown(l, at: 220) == .single("merged"))
}

@Test func borrowedBreakUnderEightSecondsHoldsTheLine() async throws {
    let l = try await fetched(mergedLine, markedSource(middle: [(235, "")]))
    #expect(shown(l, at: 238) == .single("merged"))
}

@Test func anchorsMayDifferByHalfASecond() async throws {
    let l = try await fetched(mergedLine, markedSource(start: 212.0, next: 241.2))
    #expect(shown(l, at: 220) == .single("merged"))
}

@Test(arguments: ["start off", "next off", "no marker", "only a breath", "weaker match"])
func estimateIsKeptUnlessTheOtherSourceLinesUp(reason: String) async throws {
    let other = switch reason {
    case "start off": markedSource(start: 212.3)
    case "next off": markedSource(next: 240.8)
    case "no marker": markedSource(middle: [(215.2, "p2"), (222.66, "p4")])
    case "only a breath": markedSource(middle: [(214, ""), (222.66, "p4")])
    default: markedSource()
    }
    let l = try await fetched(mergedLine, other, otherTier: reason == "weaker match" ? 2 : 1)
    #expect(shown(l, at: 220) == .interlude(start: 211.61 + 4, end: 241.57))
}

@Test func ownMarkerIsNeverReplaced() async throws {
    var chosen = mergedLine
    chosen.lines.insert(LyricLine(time: 214, text: ""), at: 7)
    #expect(try await fetched(chosen, markedSource()) == chosen)
}

@Test func lineThatNeedsNoEstimateIsUntouched() async throws {
    let chosen = timed(.netease, [(200, "a"), (204, "b"), (208, "c"), (211.61, "d"), (220.61, "e"), (224.61, "f")])
    let other = timed(.lrclib, [(211.61, "d"), (214, ""), (220.61, "e")])
    #expect(try await fetched(chosen, other) == chosen)
}

@MainActor private func modelWithLateMarker(mode: LyricsMode) -> (AppModel, AppSettings, FakeSource) {
    let ne = FakeSource(.netease, [Candidate(id: "n", title: "Break", artists: ["Band"], duration: 300, source: .netease)],
                        lyrics: ["n": mergedLine])
    let lr = FakeSource(.lrclib, [Candidate(id: "l", title: "Break", artists: ["Band"], duration: 300, source: .lrclib)],
                        lyrics: ["l": markedSource()])
    lr.delay = 0.5
    let settings = AppSettings(defaults: testDefaults())
    settings.lyricsMode = mode
    let model = AppModel(reader: FakeReader(PlayerSnapshot(track: breakSong, position: 220, isPlaying: false)),
                         fetcher: LyricsFetcher(sources: [ne, lr], cache: LyricsCache(directory: tempDir())), settings: settings)
    return (model, settings, lr)
}

@Test @MainActor func lateOtherSourceCorrectsTheBreakWithoutDelayingLyrics() async throws {
    let (model, _, lr) = modelWithLateMarker(mode: .translation)
    await model.poll()
    try await Task.sleep(for: .milliseconds(200))
    model.tick(now: Date())
    #expect(model.currentDisplay == .interlude(start: 211.61 + 4, end: 241.57)) // not waiting for LRCLIB
    #expect(!model.isLoading)
    try await Task.sleep(for: .milliseconds(700))
    #expect(model.currentDisplay == .single("merged"))
    #expect(lr.searchCalls == 1) // no extra request
}

@Test @MainActor func switchingToTranslationAlsoGetsTheLateMarker() async throws {
    let (model, settings, lr) = modelWithLateMarker(mode: .original)
    await model.poll() // original mode waits for LRCLIB
    settings.lyricsMode = .translation
    await model.translationSettingChanged()
    #expect(model.lyrics?.source == .netease)
    #expect(model.currentDisplay == .single("merged"))
    #expect(lr.searchCalls == 1)
}

// MARK: - A line's own marker is never second-guessed

/// Lines every 4 s, then a long last-sung line starting at 24 with its marker at 36.
private func longLineBeforeMarker(then next: TimeInterval?) -> Lyrics {
    var entries: [(TimeInterval, String)] = [(4, "a"), (8, "b"), (12, "c"), (16, "d"), (20, "e"), (24, "long"), (36, "")]
    if let next { entries += [(next, "f"), (next + 4, "g")] }
    return timed(.lrclib, entries)
}

@Test func longLineIsSungUntilItsOwnMarker() {
    let l = longLineBeforeMarker(then: 50)
    #expect(shown(l, at: 35.9) == .single("long"))
    #expect(shown(l, at: 36) == .interlude(start: 36, end: 50))
    #expect(StatusDisplay.lineSpan(lyrics: l, position: 30, trackDuration: 300) == 24...36)
}

@Test func longLastLineIsSungUntilItsMarkerThenTheTitle() {
    let l = longLineBeforeMarker(then: nil)
    #expect(shown(l, at: 35.9) == .single("long"))
    #expect(shown(l, at: 36) == .info("Break – Band")) // no dots in an outro
}

@Test func longLineBeforeAShortMarkedBreakNeverShowsDots() {
    let l = longLineBeforeMarker(then: 41)
    for position in [30.0, 35.9, 38] { #expect(shown(l, at: position) == .single("long")) }
}

// MARK: - A blank glued to the next line is a placeholder, not the start of a break

@Test func placeholderBeforeTheNextLineKeepsTheEstimate() {
    let l = longLineBeforeMarker(then: 36.04)
    #expect(shown(l, at: 30) == .interlude(start: 24 + 4, end: 36.04)) // 4 s is the median line
}

@Test func placeholderAtTheEndOfTheTrackKeepsTheEstimate() {
    let l = longLineBeforeMarker(then: nil)
    let track = Track(title: "T", artist: "A", album: "", duration: 36.5)
    #expect(StatusDisplay.make(track: track, lyrics: l, position: 30, mode: .original) != .single("long"))
}

@Test func placeholderAfterALongLineIsNotBorrowed() async throws {
    let l = try await fetched(mergedLine, markedSource(middle: [(241.40, "")]))
    #expect(shown(l, at: 220) == .interlude(start: 211.61 + 4, end: 241.57))
}

@Test func placeholderAfterSingingUpToTheNextLineHoldsTheLine() async throws {
    let l = try await fetched(mergedLine, markedSource(middle: [(220, "p2"), (228, "p3"), (234, "p4"), (241.40, "")]))
    #expect(shown(l, at: 220) == .single("merged")) // the other source is singing all the way
}

@Test func dotsRunThroughAPlaceholderUntilTheNextLine() {
    let l = longLineBeforeMarker(then: 36.04)
    for position in [28.0, 35.99, 36, 36.02, 36.039] {
        #expect(shown(l, at: position) == .interlude(start: 28, end: 36.04))
        #expect(StatusDisplay.lineSpan(lyrics: l, position: position, trackDuration: 300) == nil)
    }
    #expect(shown(l, at: 36.04) == .single("f"))
}

@Test func dotsRunThroughSeveralPlaceholders() {
    var l = longLineBeforeMarker(then: 36.04)
    l.lines.insert(LyricLine(time: 36.02, text: ""), at: 7)
    #expect(shown(l, at: 36.03) == .interlude(start: 28, end: 36.04))
}

@Test func placeholderInTheOutroShowsTheTitleInsteadOfDots() {
    let track = Track(title: "T", artist: "A", album: "", duration: 36.5)
    let l = longLineBeforeMarker(then: nil)
    #expect(StatusDisplay.make(track: track, lyrics: l, position: 30, mode: .original) == .info("T – A"))
}

/// Melancholic (NetEase): the break after a line is only marked 1.8 s before the next one, so the
/// line would stay up through the whole break. No line is sung that long: the marker is a placeholder.
@Test func lateMarkerAfterAVeryLongLineIsAPlaceholder() {
    let l = timed(.lrclib, [(4, "a"), (8, "b"), (12, "c"), (16, "d"), (20, "e"), (24, "long"), (50.2, ""), (52, "f"), (56, "g")])
    #expect(shown(l, at: 27.9) == .single("long"))
    #expect(shown(l, at: 30) == .interlude(start: 28, end: 52)) // 4 s is the median line
    #expect(shown(l, at: 51) == .interlude(start: 28, end: 52)) // through the marker, no flash back
}

@Test func placeholderAfterANormalLineStillHoldsThatLine() {
    let l = timed(.lrclib, [(4, "a"), (8, "b"), (12, "c"), (15.96, ""), (16, "d")])
    #expect(shown(l, at: 15.98) == .single("c"))
    #expect(StatusDisplay.lineSpan(lyrics: l, position: 15.98, trackDuration: 300) != nil)
}

@Test @MainActor func lineAfterAPlaceholderFollowsTheDots() async throws {
    let lr = FakeSource(.lrclib, [Candidate(id: "l", title: "Break", artists: ["Band"], duration: 300, source: .lrclib)],
                        lyrics: ["l": longLineBeforeMarker(then: 36.04)])
    let reader = FakeReader(PlayerSnapshot(track: breakSong, position: 35, isPlaying: false))
    let model = AppModel(reader: reader, fetcher: LyricsFetcher(sources: [lr], cache: LyricsCache(directory: tempDir())),
                         settings: AppSettings(defaults: testDefaults()))
    await model.poll()
    try await Task.sleep(for: .milliseconds(200))
    for position in [35.0, 36.02, 36.3] { // steps over the 0.25 s resampling tolerance
        reader.snapshot = PlayerSnapshot(track: breakSong, position: position, isPlaying: false)
        await model.poll()
        model.tick(now: Date())
    }
    #expect(model.currentDisplay == .single("f"))
    guard case .interlude = model.previousDisplay else {
        Issue.record("previous display was \(model.previousDisplay): the next line would slide in instead of rising")
        return
    }
}

// MARK: - Native names from Apple's catalogue

private let romanized = Track(title: "Natsu No Uta", artist: "banaP", album: "Natsu - Single", duration: 289, isAppleMusic: true)
private let native = NativeName(title: "夏のうた", artist: "ばなP", duration: 289.616)

/// Records what was requested and answers from fixtures.
private final class CatalogStub: @unchecked Sendable {
    var search: String, lookup: String
    private(set) var urls: [URL] = []
    init(search: String, lookup: String = #"{"results":[{"trackId":7,"trackName":"夏のうた","artistName":"ばなP"}]}"#) {
        self.search = search; self.lookup = lookup
    }
    func get(_ url: URL) throws -> Data {
        urls.append(url)
        return Data((url.path == "/search" ? search : lookup).utf8)
    }
    var catalog: AppleCatalog { AppleCatalog(get: { [self] in try self.get($0) }) }
}

private func catalogSong(_ id: Int, title: String = "Natsu No Uta", artist: String = "banaP", album: String = "Natsu - Single", ms: Int = 289_616) -> String {
    #"{"trackId":\#(id),"trackName":"\#(title)","artistName":"\#(artist)","collectionName":"\#(album)","trackTimeMillis":\#(ms)}"#
}

private func catalogResults(_ songs: String...) -> String { #"{"results":[\#(songs.joined(separator: ","))]}"# }

private func query(_ url: URL) -> [String: String] {
    Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
}

@Test func catalogResolvesTheJapaneseNameByID() async throws {
    let stub = CatalogStub(search: catalogResults(catalogSong(7)))
    #expect(try await stub.catalog.nativeName(for: romanized) == native)
    try #require(stub.urls.count == 2)
    #expect(stub.urls.map(\.host) == ["itunes.apple.com", "itunes.apple.com"])
    // Neither album nor duration is sent. A small limit makes Apple return false empty results.
    #expect(query(stub.urls[0]) == ["term": "Natsu No Uta banaP", "country": "us", "entity": "song", "limit": "50"])
    #expect(query(stub.urls[1]) == ["id": "7", "country": "jp"])
}

@Test(arguments: [catalogSong(8, title: "Natsu No Uta (Cover)"), catalogSong(8, artist: "someone"), catalogSong(8, ms: 294_000)])
func catalogIgnoresOtherVersions(other: String) async throws {
    let stub = CatalogStub(search: catalogResults(other, catalogSong(7)))
    #expect(try await stub.catalog.nativeName(for: romanized) == native)
    #expect(stub.urls.last.map(query)?["id"] == "7")
}

@Test func catalogUsesTheAlbumToChooseBetweenEqualSongs() async throws {
    let stub = CatalogStub(search: catalogResults(catalogSong(8, album: "Best"), catalogSong(7)))
    #expect(try await stub.catalog.nativeName(for: romanized) == native)
    #expect(stub.urls.last.map(query)?["id"] == "7")
}

@Test(arguments: [catalogResults(), catalogResults(catalogSong(8, artist: "someone"))])
func catalogStopsWithoutExactlyOneSong(search: String) async throws {
    let stub = CatalogStub(search: search)
    #expect(try await stub.catalog.nativeName(for: romanized) == nil)
    #expect(stub.urls.count == 1)
}

/// Apple sometimes lists one single twice (same title, artist, album and length, two IDs).
@Test func catalogAcceptsDuplicateEntriesWithTheSameJapaneseName() async throws {
    let stub = CatalogStub(search: catalogResults(catalogSong(8, ms: 290_000), catalogSong(7)),
                           lookup: #"{"results":[{"trackId":7,"trackName":"夏のうた","artistName":"ばなP"},{"trackId":8,"trackName":"夏のうた","artistName":"ばなP"}]}"#)
    #expect(try await stub.catalog.nativeName(for: romanized) == native) // length of the closer entry
    #expect(stub.urls.last.map(query) == ["id": "7,8", "country": "jp"])
}

@Test func catalogStopsWhenDuplicateEntriesHaveDifferentJapaneseNames() async throws {
    let stub = CatalogStub(search: catalogResults(catalogSong(8), catalogSong(7)),
                           lookup: #"{"results":[{"trackId":7,"trackName":"夏のうた","artistName":"ばなP"},{"trackId":8,"trackName":"冬のうた","artistName":"ばなP"}]}"#)
    #expect(try await stub.catalog.nativeName(for: romanized) == nil)
}

@Test(arguments: ["Natsu No Uta|banaP", "Summer Song|Banana Producer", "여름 노래|바나나"])
func catalogOnlyAdoptsJapaneseNames(names: String) async throws {
    let p = names.split(separator: "|")
    let stub = CatalogStub(search: catalogResults(catalogSong(7)),
                           lookup: #"{"results":[{"trackId":7,"trackName":"\#(p[0])","artistName":"\#(p[1])"}]}"#)
    #expect(try await stub.catalog.nativeName(for: romanized) == nil)
}

@Test func catalogAcceptsKanjiOnlyNamesAndMissingJapaneseRelease() async throws {
    let kanji = CatalogStub(search: catalogResults(catalogSong(7)), lookup: #"{"results":[{"trackId":7,"trackName":"感電","artistName":"米津玄師"}]}"#)
    #expect(try await kanji.catalog.nativeName(for: romanized) == NativeName(title: "感電", artist: "米津玄師", duration: 289.616))
    let absent = CatalogStub(search: catalogResults(catalogSong(7)), lookup: #"{"results":[]}"#)
    #expect(try await absent.catalog.nativeName(for: romanized) == nil)
}

@Test(arguments: [#"{"errorMessage":"rate limited"}"#, "<html>busy</html>"])
func catalogErrorsAreNotEmptyAnswers(body: String) async {
    let stub = CatalogStub(search: body)
    await #expect(throws: (any Error).self) { try await stub.catalog.nativeName(for: romanized) }
}

@Test func catalogSessionKeepsNoCookies() {
    let c = AppleCatalog.makeSession().configuration
    #expect(c.httpShouldSetCookies == false)
    #expect(c.httpCookieStorage == nil)
    #expect(c.urlCache == nil)
}

private final class FakeNames: NativeNameSource, @unchecked Sendable {
    var name: NativeName?
    var error: Error?
    var delay: Double = 0
    private(set) var calls = 0
    init(_ name: NativeName?) { self.name = name }
    func nativeName(for t: Track) async throws -> NativeName? {
        calls += 1
        if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
        if let error { throw error }
        return name
    }
}

private func original(_ src: LyricsSourceID, duration: TimeInterval = 289, artist: String = "banaP") -> Candidate {
    Candidate(id: "original", title: "Natsu No Uta", artists: [artist], duration: duration, source: src)
}

private func renamed(_ src: LyricsSourceID, duration: TimeInterval = 289, artist: String = "ばなP") -> Candidate {
    Candidate(id: "renamed", title: "夏のうた", artists: [artist], duration: duration, source: src)
}

private func nameSource(_ id: LyricsSourceID, _ candidates: Candidate...) -> FakeSource {
    FakeSource(id, candidates, lyrics: ["original": lyr("original", id), "renamed": lyr("renamed", id)])
}

private struct Found { var improved: Bool; var text: String?; var source: LyricsSourceID? }

private func find(_ t: Track = romanized, _ sources: [FakeSource], _ names: FakeNames, translated: Bool = true, dir: URL = tempDir()) async -> Found {
    let f = LyricsFetcher(sources: sources, cache: LyricsCache(directory: dir), nativeNames: names)
    _ = await f.lyrics(for: t, wantTranslation: translated)
    let improved = await f.improveByNativeName(for: t, wantTranslation: translated)
    let l = await f.lyrics(for: t, wantTranslation: translated)
    return Found(improved: improved, text: l?.lines.first?.text, source: l?.source)
}

@Test(arguments: [false, true]) func nativeNameFindsWhatRomanizedMissed(translated: Bool) async {
    let r = await find(romanized, [nameSource(.netease, renamed(.netease)), nameSource(.lrclib)], FakeNames(native), translated: translated)
    #expect(r.improved && r.text == "renamed")
}

@Test(arguments: [false, true]) func nativeNameBeatsAWrongVersion(translated: Bool) async {
    let r = await find(romanized, [nameSource(.netease, renamed(.netease)), nameSource(.lrclib, original(.lrclib, duration: 294))], FakeNames(native), translated: translated)
    #expect(r.text == "renamed" && r.source == .netease)
}

@Test func translatedModeLooksUpEvenWithATierOneInLrclib() async {
    let r = await find(romanized, [nameSource(.netease, renamed(.netease)), nameSource(.lrclib, original(.lrclib))], FakeNames(native))
    #expect(r.source == .netease)
}

@Test func appleIsNotAskedWhenTheMatchIsGoodEnough() async {
    let names = FakeNames(native)
    _ = await find(romanized, [nameSource(.netease, original(.netease)), nameSource(.lrclib)], names, translated: true)
    _ = await find(romanized, [nameSource(.netease), nameSource(.lrclib, original(.lrclib))], names, translated: false)
    _ = await find(romanized, [nameSource(.netease, original(.netease)), nameSource(.lrclib)], names, translated: false)
    #expect(names.calls == 0)
}

@Test func appleIsNeverAskedAboutSpotifySongs() async {
    var t = romanized
    t.isAppleMusic = false
    let names = FakeNames(native)
    _ = await find(t, [nameSource(.netease, renamed(.netease)), nameSource(.lrclib)], names)
    #expect(names.calls == 0)
}

@Test func appleIsNotAskedWhenBothNamesAreAlreadyCJK() async {
    let names = FakeNames(native)
    let both = Track(title: "夏のうた", artist: "ばなP", album: "", duration: 289, isAppleMusic: true)
    _ = await find(both, [nameSource(.netease), nameSource(.lrclib)], names)
    #expect(names.calls == 0)
}

@Test func appleIsNotAskedWhenTheFirstSearchFailed() async {
    let down = FakeSource(.netease, error: URLError(.timedOut))
    let names = FakeNames(native)
    _ = await find(romanized, [down, nameSource(.lrclib)], names, translated: true)
    _ = await find(romanized, [down, nameSource(.lrclib)], names, translated: false)
    #expect(names.calls == 0)
}

@Test func renameOnlyReplacesWithABetterTier() async {
    let sameTier = await find(romanized, [nameSource(.netease, original(.netease, duration: 300), renamed(.netease, duration: 300))], FakeNames(native))
    #expect(sameTier.text == "original" && !sameTier.improved)
    let worse = await find(romanized, [nameSource(.netease, original(.netease, duration: 300), renamed(.netease, artist: "someone"))], FakeNames(native))
    #expect(worse.text == "original" && !worse.improved)
}

@Test func renameFindingNothingKeepsWhatThereWas() async {
    let r = await find(romanized, [nameSource(.netease, original(.netease, duration: 300)), nameSource(.lrclib)], FakeNames(native))
    #expect(r.text == "original")
}

@Test(arguments: [nil, NativeName(title: "夏のうた", artist: "ばなP", duration: 289.616)])
func nameAnswerIsRememberedAcrossRestarts(name: NativeName?) async {
    let dir = tempDir(), names = FakeNames(name)
    let ne = nameSource(.netease), lr = nameSource(.lrclib)
    _ = await find(romanized, [ne, lr], names, dir: dir)
    let searches = ne.searchCalls
    _ = await find(romanized, [ne, lr], names, dir: dir)
    #expect(names.calls == 1 && ne.searchCalls == searches)
}

@Test func appleFailureIsRetriedNextTime() async {
    let dir = tempDir(), names = FakeNames(native)
    names.error = URLError(.timedOut)
    let ne = nameSource(.netease, renamed(.netease)), lr = nameSource(.lrclib)
    #expect(await find(romanized, [ne, lr], names, dir: dir).text == nil)
    names.error = nil
    #expect(await find(romanized, [ne, lr], names, dir: dir).text == "renamed")
    #expect(names.calls == 2)
}

@Test func failedSearchByNativeNameRetriesWithoutAskingAppleAgain() async {
    let dir = tempDir(), names = FakeNames(native)
    let ne = nameSource(.netease, renamed(.netease)), lr = nameSource(.lrclib)
    ne.failingIDs = ["renamed"]
    #expect(await find(romanized, [ne, lr], names, dir: dir).text == nil)
    ne.failingIDs = []
    #expect(await find(romanized, [ne, lr], names, dir: dir).text == "renamed")
    #expect(names.calls == 1)
}

@Test func cachedNotFoundFromBeforeThisFeatureIsCheckedOnce() async throws {
    let dir = tempDir()
    try #"{"version":1,"results":{"lrclib":{"tier":0},"netease":{"tier":0}}}"#
        .write(to: dir.appendingPathComponent("banap-natsunouta-289.json"), atomically: true, encoding: .utf8)
    let names = FakeNames(native)
    #expect(await find(romanized, [nameSource(.netease, renamed(.netease)), nameSource(.lrclib)], names, dir: dir).text == "renamed")
    #expect(names.calls == 1)
}

@Test func simultaneousRequestsAskAppleOnce() async {
    let names = FakeNames(native)
    names.delay = 0.1
    let f = LyricsFetcher(sources: [nameSource(.netease, renamed(.netease))], cache: LyricsCache(directory: tempDir()), nativeNames: names)
    _ = await f.lyrics(for: romanized, wantTranslation: true)
    async let a = f.improveByNativeName(for: romanized, wantTranslation: true)
    async let b = f.improveByNativeName(for: romanized, wantTranslation: true)
    let both = await (a, b)
    #expect(both.0 && both.1 && names.calls == 1)
}

@MainActor private func renameModel(_ mode: LyricsMode, _ sources: [FakeSource]) -> (AppModel, AppSettings, FakeReader, FakeNames) {
    let names = FakeNames(native)
    names.delay = 0.4
    let settings = AppSettings(defaults: testDefaults())
    settings.lyricsMode = mode
    let reader = FakeReader(PlayerSnapshot(track: romanized, position: 2, isPlaying: false))
    let fetcher = LyricsFetcher(sources: sources, cache: LyricsCache(directory: tempDir()), nativeNames: names)
    return (AppModel(reader: reader, fetcher: fetcher, settings: settings), settings, reader, names)
}

@Test @MainActor func existingLyricsShowWhileTheNameIsLookedUp() async throws {
    let (model, _, _, _) = renameModel(.translation, [nameSource(.netease, renamed(.netease)), nameSource(.lrclib, original(.lrclib))])
    await model.poll()
    try await Task.sleep(for: .milliseconds(200))
    #expect(model.lyrics?.lines.first?.text == "original" && !model.isLoading)
    try await Task.sleep(for: .milliseconds(600))
    #expect(model.lyrics?.lines.first?.text == "renamed")
}

@Test @MainActor func stillSearchingUntilTheNativeNameHasAnswered() async throws {
    let (model, _, _, _) = renameModel(.translation, [nameSource(.netease, renamed(.netease)), nameSource(.lrclib)])
    await model.poll()
    try await Task.sleep(for: .milliseconds(200))
    #expect(model.isLoading) // not "未找到歌词" yet
    try await Task.sleep(for: .milliseconds(600))
    #expect(!model.isLoading && model.lyrics?.lines.first?.text == "renamed")
}

@Test @MainActor func nameAnswerForThePreviousSongIsDropped() async throws {
    let (model, _, reader, names) = renameModel(.translation, [nameSource(.netease, renamed(.netease))])
    await model.poll()
    try await Task.sleep(for: .milliseconds(100))
    reader.snapshot = PlayerSnapshot(track: Track(title: "Other", artist: "X", album: "", duration: 100), position: 1, isPlaying: false)
    await model.poll()
    try await Task.sleep(for: .milliseconds(700))
    #expect(names.calls == 1)
    #expect(model.track?.title == "Other" && model.lyrics == nil && !model.isLoading)
}

@Test @MainActor func switchingToTranslationAlsoUsesTheNativeName() async throws {
    let (model, settings, _, names) = renameModel(.original, [nameSource(.netease, renamed(.netease)), nameSource(.lrclib, original(.lrclib))])
    await model.poll()
    try await Task.sleep(for: .milliseconds(200))
    #expect(names.calls == 0)
    settings.lyricsMode = .translation
    await model.translationSettingChanged()
    #expect(model.lyrics?.lines.first?.text == "renamed" && !model.isLoading)
}

@Test func catalogueDurationKeepsACoverFromWinningByRounding() async {
    // Music says 289 for a 289.616 s stream, which put a 288.613 s cover by another singer first.
    let cover = Candidate(id: "original", title: "夏のうた", artists: ["歌い手", "ばなP"], duration: 288.613, source: .netease)
    let r = await find(romanized, [nameSource(.netease, cover, renamed(.netease, duration: 289.616))], FakeNames(native))
    #expect(r.text == "renamed")
}

@Test(arguments: ["subscription", "matched", "purchased", "prerelease", "no longer available"])
func catalogueSongsMayBeLookedUp(status: String) {
    #expect(AppleCatalog.lists(isURLTrack: false, cloudStatus: status))
}

@Test func streamedSongsMayBeLookedUp() {
    #expect(AppleCatalog.lists(isURLTrack: true, cloudStatus: ""))
}

@Test(arguments: ["", "uploaded", "not uploaded", "ineligible", "unknown", "error", "removed", "duplicate"])
func importedFilesAreNeverSentToApple(status: String) {
    #expect(!AppleCatalog.lists(isURLTrack: false, cloudStatus: status))
}

@Test func exactNativeTitleBeatsACoverWithACloserLength() async {
    // Brackets are ignored when matching, so "(Cover)" counts as the same title.
    let cover = Candidate(id: "original", title: "夏のうた (Cover)", artists: ["歌い手", "ばなP"], duration: 289.6, source: .netease)
    let r = await find(romanized, [nameSource(.netease, cover, renamed(.netease, duration: 290.2))], FakeNames(native))
    #expect(r.text == "renamed")
}

// MARK: - The ticker wakes for every change, also the computed ones

private let fourLines: [(TimeInterval, String)] = [(2, "a"), (6, "b"), (10, "c"), (14, "d")]

/// Lyrics, and a moment when the display changes although no entry starts there.
private let computedChanges: [(name: String, entries: [(TimeInterval, String)], borrowed: TimeInterval?, at: TimeInterval)] = [
    ("intro dots", [(20, "a"), (24, "b")], nil, 10),
    ("intro info item", [(0, "作词 : X"), (1, "作曲 : Y"), (21, "a"), (25, "b")], nil, 3.5),
    ("estimated break", fourLines + [(18, "L"), (40, "e"), (44, "f")], nil, 22),
    ("borrowed break", fourLines + [(18, "L"), (40, "e"), (44, "f")], 28, 28),
    ("placeholder", fourLines + [(18, "L"), (39.98, ""), (40, "e")], nil, 22),
    ("outro title", fourLines, nil, 18),
]

@Test(arguments: computedChanges.indices) @MainActor func tickerWakesForComputedChanges(index: Int) async throws {
    let c = computedChanges[index]
    let track = Track(title: "Tick", artist: "A", album: "", duration: 60)
    var l = timed(.lrclib, c.entries)
    if let end = c.borrowed, let i = l.lines.firstIndex(where: { $0.text == "L" }) { l.lines[i].sungUntil = end }
    let lr = FakeSource(.lrclib, [Candidate(id: "t", title: "Tick", artists: ["A"], duration: 60, source: .lrclib)], lyrics: ["t": l])
    let reader = FakeReader(nil)
    let model = AppModel(reader: reader, fetcher: LyricsFetcher(sources: [lr], cache: LyricsCache(directory: tempDir())),
                         settings: AppSettings(defaults: testDefaults()))
    try await playFor(0.7, from: c.at - 2, model, reader, track: track)
    let sample = try #require(model.sample)
    try #require(sample.isPlaying)
    let now = sample.sampledAt.addingTimeInterval(c.at - 0.3 - sample.position) // 0.3 s before the change
    #expect(abs(model.nextTickDelay(now: now) - 0.3) < 0.01, "\(c.name)")
}

@MainActor private func breakAt22(delay: Double = 0) -> (AppModel, FakeReader, Track) {
    let track = Track(title: "Tick", artist: "A", album: "", duration: 60)
    let lr = FakeSource(.lrclib, [Candidate(id: "t", title: "Tick", artists: ["A"], duration: 60, source: .lrclib)],
                        lyrics: ["t": timed(.lrclib, fourLines + [(18, "L"), (40, "e"), (44, "f")])])
    lr.delay = delay
    let reader = FakeReader(nil)
    let model = AppModel(reader: reader, fetcher: LyricsFetcher(sources: [lr], cache: LyricsCache(directory: tempDir())),
                         settings: AppSettings(defaults: testDefaults()))
    return (model, reader, track)
}

@Test @MainActor func correctedPositionReschedulesTheTicker() async throws {
    let (model, reader, track) = breakAt22()
    try await playFor(0.7, from: 20.45, model, reader, track: track)
    model.startTicker() // ~0.75 s to go: sleeps 0.5 s
    try await Task.sleep(for: .milliseconds(20))
    let position = 22 - 0.2
    reader.snapshot = PlayerSnapshot(track: track, position: position, isPlaying: true)
    await model.poll() // the player is further on: 0.2 s to go
    try #require(model.isAdvancing)
    try await Task.sleep(for: .milliseconds(330))
    #expect(model.currentDisplay == .interlude(start: 22, end: 40))
}

@Test @MainActor func arrivingLyricsRescheduleTheTicker() async throws {
    let (model, reader, track) = breakAt22(delay: 0.9)
    let begun = Date()
    try await playFor(0.7, from: 21, model, reader, track: track) // the break is due 1.0 s from `begun`
    try #require(model.isAdvancing && model.lyrics == nil)
    model.startTicker() // nothing to wake for yet: sleeps 0.5 s
    try await Task.sleep(for: .seconds(max(0, 1.16 - Date().timeIntervalSince(begun))))
    #expect(model.currentDisplay == .interlude(start: 22, end: 40))
}

// MARK: - Several blanks in a row are one break

@Test(arguments: [22.0, 28.0, 29.98]) func dotsDontRestartOrFlashBackAtASecondBlank(second: Double) {
    let l = timed(.lrclib, fourLines + [(18, ""), (second, ""), (30, "e"), (34, "f")])
    for position in [18.0, second, 29.99] {
        #expect(shown(l, at: position) == .interlude(start: 18, end: 30))
        #expect(StatusDisplay.lineSpan(lyrics: l, position: position, trackDuration: 300) == nil)
    }
}

@Test func shortBreakWithTwoBlanksStillHoldsTheLine() {
    let l = timed(.lrclib, fourLines + [(18, ""), (22, ""), (25, "e")])
    #expect(shown(l, at: 19) == .single("d"))
    #expect(shown(l, at: 23) == .single("d"))
}

// MARK: - An outro ending in a placeholder uses the outro threshold

@Test func placeholderOutroSwitchesToTheTitleWithFiveSecondsLeft() {
    let track = Track(title: "T", artist: "A", album: "", duration: 28.5)
    let l = timed(.lrclib, fourLines + [(18, "L"), (28, "")]) // 4 s sung, 6 s of break
    for position in [22, 27.9, 28.2] {
        #expect(StatusDisplay.make(track: track, lyrics: l, position: position, mode: .original) == .info("T – A"))
    }
    #expect(StatusDisplay.lineSpan(lyrics: l, position: 23, trackDuration: 28.5) == nil)
}

@Test func placeholderBetweenLinesStillNeedsEightSeconds() {
    let l = timed(.lrclib, fourLines + [(18, "L"), (28.98, ""), (29, "e"), (33, "f")]) // 7 s of break
    #expect(shown(l, at: 25) == .single("L"))
}

// MARK: - A long "(feat. …)" drowns the song in search results

/// Answers per query title, as a real search engine would: a long title doesn't find what the short one does.
private final class QuerySource: LyricsSource, @unchecked Sendable {
    let id: LyricsSourceID
    var answers: [String: [Candidate]]
    var failingQueries: Set<String> = []
    var failingIDs: Set<String> = []
    var delay: Double = 0
    private let lock = NSLock()
    private var asked: [String] = []
    var queries: [String] { lock.withLock { asked } }

    init(_ id: LyricsSourceID, _ answers: [String: [Candidate]] = [:]) { self.id = id; self.answers = answers }

    func search(_ t: Track) async throws -> [Candidate] {
        lock.withLock { asked.append(t.title) }
        if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
        if failingQueries.contains(t.title) { throw URLError(.timedOut) }
        return answers[t.title] ?? []
    }

    func lyrics(for c: Candidate) async throws -> Lyrics? {
        if failingIDs.contains(c.id) { throw URLError(.timedOut) }
        return lyr(c.id, id)
    }
}

private let featTitle = "Henshin (feat. Ann, Bea, Cleo & Dee)"
private let featSong = Track(title: featTitle, artist: "Team", album: "", duration: 226)

private func featHit(_ id: String, title: String = "Henshin", artist: String = "Team", duration: TimeInterval = 226) -> Candidate {
    Candidate(id: id, title: title, artists: [artist], duration: duration, source: .netease)
}

private func featFetch(_ t: Track = featSong, _ src: QuerySource, dir: URL = tempDir(), names: NativeNameSource? = nil) async -> String? {
    let f = LyricsFetcher(sources: [src], cache: LyricsCache(directory: dir), nativeNames: names)
    _ = await f.lyrics(for: t, wantTranslation: true)
    _ = await f.improveByNativeName(for: t, wantTranslation: true)
    return await f.lyrics(for: t, wantTranslation: true)?.lines.first?.text
}

@Test(arguments: [
    ("Song (feat. A, B & C)", "Song"), ("Song (feat.A)", "Song"), ("Song (ft. A)", "Song"), ("Song [Featuring A]", "Song"),
    ("歌（feat. 初音ミク）", "歌"), ("歌【feat.初音ミク】", "歌"), ("Song (feat. A (CV: B) & C)", "Song"),
    ("Song (feat. A) [Cover]", "Song [Cover]"), ("Song (Live)", "Song (Live)"), ("Song (Feature Mix)", "Song (Feature Mix)"),
    ("Defeat (Remix)", "Defeat (Remix)"), ("(feat. A)", "(feat. A)"),
])
func onlyFeatBracketsAreDropped(title: String, expected: String) {
    #expect(TextNormalize.withoutFeat(title) == expected)
}

@Test func featTitleIsSearchedAgainWithoutFeat() async {
    let src = QuerySource(.netease, ["Henshin": [featHit("found")]])
    #expect(await featFetch(featSong, src) == "found")
    #expect(src.queries == [featTitle, "Henshin"])
}

@Test func shortSearchUpgradesAWeakMatch() async {
    let src = QuerySource(.netease, [featTitle: [featHit("cover", artist: "someone")], "Henshin": [featHit("found")]])
    #expect(await featFetch(featSong, src) == "found")
}

@Test(arguments: [featHit("short", artist: "someone"), featHit("short", duration: 300)])
func shortSearchOnlyAcceptsTierOne(weak: Candidate) async {
    let empty = QuerySource(.netease, ["Henshin": [weak]])
    #expect(await featFetch(featSong, empty) == nil)
    let had = QuerySource(.netease, [featTitle: [featHit("full", artist: "someone")], "Henshin": [weak]])
    #expect(await featFetch(featSong, had) == "full")
}

@Test func shortSearchIsSkippedWhenNotNeeded() async {
    let good = QuerySource(.netease, [featTitle: [featHit("full")]])
    #expect(await featFetch(featSong, good) == "full")
    #expect(good.queries == [featTitle])
    let plain = QuerySource(.netease)
    _ = await featFetch(Track(title: "Henshin (Live)", artist: "Team", album: "", duration: 226), plain)
    #expect(plain.queries == ["Henshin (Live)"])
}

@Test func failedShortSearchShowsTheFallbackAndRetries() async {
    let dir = tempDir()
    let src = QuerySource(.netease, [featTitle: [featHit("full", artist: "someone")], "Henshin": [featHit("found")]])
    src.failingQueries = ["Henshin"]
    #expect(await featFetch(featSong, src, dir: dir) == "full")
    src.failingQueries = []
    #expect(await featFetch(featSong, src, dir: dir) == "found")
}

@Test func failedBetterCandidateIsNotHiddenByTheShortSearch() async {
    let dir = tempDir()
    let src = QuerySource(.netease, [featTitle: [featHit("best")], "Henshin": [featHit("second", duration: 227)]])
    src.failingIDs = ["best"]
    #expect(await featFetch(featSong, src, dir: dir) == "second")
    src.failingIDs = []
    #expect(await featFetch(featSong, src, dir: dir) == "best") // wasn't cached as the answer
}

private func writeFeatCache(_ body: String, _ dir: URL) throws {
    try body.write(to: dir.appendingPathComponent("team-henshin-226.json"), atomically: true, encoding: .utf8)
}

private let cachedWeak = #"{"tier":3,"lyrics":{"lines":[{"time":1,"text":"old"}],"source":"netease"}}"#

@Test func cachedMissOfAFeatSongIsSearchedOnceMore() async throws {
    let dir = tempDir()
    try writeFeatCache(#"{"version":1,"results":{"netease":{"tier":0}}}"#, dir)
    let src = QuerySource(.netease, ["Henshin": [featHit("found")]])
    #expect(await featFetch(featSong, src, dir: dir) == "found")
    let asked = src.queries
    #expect(await featFetch(featSong, src, dir: dir) == "found")
    #expect(src.queries == asked)
}

@Test func recheckNeverLosesWhatWasCached() async throws {
    let dir = tempDir()
    try writeFeatCache(#"{"version":1,"results":{"netease":\#(cachedWeak)}}"#, dir)
    let down = QuerySource(.netease)
    down.failingQueries = [featTitle, "Henshin"]
    #expect(await featFetch(featSong, down, dir: dir) == "old")
    let empty = QuerySource(.netease)
    #expect(await featFetch(featSong, empty, dir: dir) == "old")
    #expect(empty.queries == [featTitle, "Henshin"]) // it did look again
    let later = QuerySource(.netease)
    #expect(await featFetch(featSong, later, dir: dir) == "old")
    #expect(later.queries.isEmpty)
}

@Test func recheckLeavesOtherCachedSongsAlone() async throws {
    let dir = tempDir()
    // Marked as checked for translation-only lyrics, which would recheck it once on its own.
    try writeFeatCache(#"{"version":1,"triedTranslationOnly":true,"results":{"netease":{"tier":0}}}"#, dir)
    let plain = QuerySource(.netease)
    _ = await featFetch(Track(title: "Henshin", artist: "Team", album: "", duration: 226), plain, dir: dir)
    #expect(plain.queries.isEmpty)
    try writeFeatCache(#"{"version":1,"results":{"netease":{"tier":1,"lyrics":{"lines":[{"time":1,"text":"good"}],"source":"netease"}}}}"#, dir)
    let good = QuerySource(.netease)
    #expect(await featFetch(featSong, good, dir: dir) == "good")
    #expect(good.queries.isEmpty)
}

private let featCatalogue = NativeName(title: "変身 (feat. Ann, Bea, Cleo & Dee)", artist: "チーム", duration: 226.36)

private var featStream: Track { var t = featSong; t.isAppleMusic = true; return t }

@Test func nativeNameIsAlsoSearchedWithoutFeat() async {
    let src = QuerySource(.netease, ["変身": [featHit("found", title: "変身", artist: "チーム")]])
    #expect(await featFetch(featStream, src, names: FakeNames(featCatalogue)) == "found")
}

@Test func finishedNameLookupWithFeatIsRedoneWithoutAskingApple() async throws {
    let dir = tempDir()
    try writeFeatCache(#"{"version":1,"results":{"netease":{"tier":0}},"nativeLookup":{"done":true,"name":{"title":"変身 (feat. Ann, Bea, Cleo & Dee)","artist":"チーム","duration":226.36}}}"#, dir)
    let src = QuerySource(.netease, ["変身": [featHit("found", title: "変身", artist: "チーム")]]), names = FakeNames(featCatalogue)
    #expect(await featFetch(featStream, src, dir: dir, names: names) == "found")
    #expect(names.calls == 0)
}

@Test func finishedNameLookupIsNotRedoneTwice() async {
    let dir = tempDir(), src = QuerySource(.netease), names = FakeNames(featCatalogue)
    _ = await featFetch(featStream, src, dir: dir, names: names)
    let asked = src.queries
    _ = await featFetch(featStream, src, dir: dir, names: names)
    #expect(src.queries == asked && names.calls == 1)
}

@Test func exactTitleStillBeatsACoverWhenTheCatalogueTitleHasFeat() async {
    let src = QuerySource(.netease, ["変身": [featHit("cover", title: "変身 (Cover)", artist: "チーム", duration: 226.36),
                                            featHit("found", title: "変身", artist: "チーム", duration: 226.8)]])
    #expect(await featFetch(featStream, src, names: FakeNames(featCatalogue)) == "found")
}

@Test @MainActor func cachedLyricsShowWhileTheRecheckRuns() async throws {
    let dir = tempDir()
    try writeFeatCache(#"{"version":1,"results":{"netease":{"tier":0},"lrclib":{"tier":1,"lyrics":{"lines":[{"time":1,"text":"cached"}],"source":"lrclib"}}}}"#, dir)
    let ne = QuerySource(.netease, ["Henshin": [featHit("found")]])
    ne.delay = 0.3 // per query
    let settings = AppSettings(defaults: testDefaults())
    settings.lyricsMode = .translation
    let model = AppModel(reader: FakeReader(PlayerSnapshot(track: featSong, position: 2, isPlaying: false)),
                         fetcher: LyricsFetcher(sources: [ne, QuerySource(.lrclib)], cache: LyricsCache(directory: dir)), settings: settings)
    await model.poll()
    try await Task.sleep(for: .milliseconds(150))
    #expect(model.lyrics?.lines.first?.text == "cached" && !model.isLoading)
    try await Task.sleep(for: .milliseconds(1000))
    #expect(model.lyrics?.lines.first?.text == "found")
}

// MARK: - ReadPlanner (state+position reads, full reads only when needed)

private let rp0 = Date(timeIntervalSinceReferenceDate: 1_000_000)

@Test func plannerStartsWithFullRead() {
    #expect(ReadPlanner().wantsFullRead(at: rp0))
}

@Test func plannerUsesLightReadsAfterAFullRead() {
    var p = ReadPlanner()
    p.didFullRead(hasTrack: true, position: 10, at: rp0)
    #expect(!p.wantsFullRead(at: rp0.addingTimeInterval(0.5)))
    #expect(!p.wantsFullRead(at: rp0.addingTimeInterval(9.9)))
}

@Test func plannerFullReadAgainAfterTenSeconds() {
    var p = ReadPlanner()
    p.didFullRead(hasTrack: true, position: 10, at: rp0)
    #expect(p.wantsFullRead(at: rp0.addingTimeInterval(ReadPlanner.fullReadEvery)))
}

@Test func plannerFullReadWhileNoTrack() {
    var p = ReadPlanner()
    p.didFullRead(hasTrack: false, position: 0, at: rp0)
    #expect(p.wantsFullRead(at: rp0.addingTimeInterval(0.5)))
}

@Test func plannerResetAsksForFullRead() {
    var p = ReadPlanner()
    p.didFullRead(hasTrack: true, position: 10, at: rp0)
    p.reset()
    #expect(p.wantsFullRead(at: rp0.addingTimeInterval(0.5)))
}

@Test func plannerNotificationWaitsForTheBurstToSettle() {
    var p = ReadPlanner()
    p.didFullRead(hasTrack: true, position: 10, at: rp0)
    let n = rp0.addingTimeInterval(2)
    p.notified(at: n)
    #expect(!p.wantsFullRead(at: n.addingTimeInterval(0.1)))  // first post often still has the old state
    #expect(p.wantsFullRead(at: n.addingTimeInterval(ReadPlanner.settle)))
    p.didFullRead(hasTrack: true, position: 0, at: n.addingTimeInterval(ReadPlanner.settle))
    #expect(!p.wantsFullRead(at: n.addingTimeInterval(1)))
}

@Test func plannerLaterNotificationRestartsTheWait() {
    var p = ReadPlanner()
    p.didFullRead(hasTrack: true, position: 10, at: rp0)
    p.notified(at: rp0.addingTimeInterval(1))
    p.notified(at: rp0.addingTimeInterval(1.25))
    #expect(!p.wantsFullRead(at: rp0.addingTimeInterval(1.4)))
    #expect(p.wantsFullRead(at: rp0.addingTimeInterval(1.25 + ReadPlanner.settle)))
}

@Test func plannerFullReadBeforeSettleKeepsTheNotificationPending() {
    // A full read made too early may still see the old song/state: the notification must not be lost.
    var p = ReadPlanner()
    p.didFullRead(hasTrack: true, position: 10, at: rp0)
    let n = rp0.addingTimeInterval(9.95)
    p.notified(at: n)
    p.didFullRead(hasTrack: true, position: 19.9, at: rp0.addingTimeInterval(10)) // the 10 s one, 0.05 s after
    #expect(p.wantsFullRead(at: n.addingTimeInterval(ReadPlanner.settle)))
}

@Test func plannerLightReadEnoughWhilePositionMovesOn() {
    var p = ReadPlanner()
    p.didFullRead(hasTrack: true, position: 10, at: rp0)
    #expect(p.lightReadIsEnough(position: 10.5))
    #expect(p.lightReadIsEnough(position: 60))   // seek forward: same song
    #expect(p.lightReadIsEnough(position: 9.5))  // small wobble
}

@Test func plannerPositionJumpingBackNeedsFullRead() {
    // Next song (by hand or at the end) and repeat both start again near 0.
    var p = ReadPlanner()
    p.didFullRead(hasTrack: true, position: 10, at: rp0)
    p.didLightRead(position: 180)
    #expect(!p.lightReadIsEnough(position: 0.3))
    #expect(!p.lightReadIsEnough(position: 178))
}

// MARK: - Translation-only NetEase lyrics, joined with LRCLIB's original

@Test func neteaseWithOnlyATranslationIsKeptAsTranslationOnly() throws {
    let json = #"{"code":200,"lrc":{"version":1,"lyric":""},"tlyric":{"lyric":"[by:x]\n[00:12.70]独自在暗地里\n[00:13.90]垂头丧气的你\n"}}"#
    let l = try #require(try NetEaseSource.parseLyrics(Data(json.utf8)))
    #expect(l.isTranslationOnly)
    #expect(l.lines.map(\.text) == ["独自在暗地里", "垂头丧气的你"])
    #expect(try NetEaseSource.parseLyrics(Data(#"{"code":200,"lrc":{"lyric":""},"tlyric":{"lyric":""}}"#.utf8)) == nil)
}

@Test func fullNeteaseLyricsAreNotTranslationOnly() throws {
    let json = #"{"code":200,"lrc":{"lyric":"[00:01.00]a\n"},"tlyric":{"lyric":"[00:01.00]甲\n"}}"#
    #expect(try #require(try NetEaseSource.parseLyrics(Data(json.utf8))).isTranslationOnly == false)
}

private func lines(_ pairs: [(TimeInterval, String)]) -> [LyricLine] { pairs.map { LyricLine(time: $0.0, text: $0.1) } }

/// From 碧天伴走: NetEase splits some lines in two and runs ~0.5 s late.
private let hekitenOriginal = Lyrics(lines: lines([(12.12, "人知れず 肩落としてる"), (14.84, "君がいるのに"), (17.2, "碧すぎてる空ばかりが眩しい"),
                                                  (22.24, "僕はどんな言葉を君に 言えばいいのか"), (27.12, "君に何を"), (32.37, "脆くやわい こころで生きる")]),
                                     source: .lrclib)
private let hekitenTranslation = Lyrics(lines: lines([(12.699, "独自在暗地里"), (13.9, "垂头丧气的你"), (17.674, "可这片天空过于碧蓝耀眼"),
                                                     (22.844, "我应该向你"), (25.308, "说些什么好呢"), (27.66, "为你做些什么好呢"),
                                                     (32.804, "依靠柔和而脆弱的心灵生活的我们")]),
                                        source: .netease, translationOnly: true)

@Test func translationJoinsTheLineBeingSungWhenItStarts() throws {
    let m = try #require(hekitenOriginal.mergingTranslation(from: hekitenTranslation))
    #expect(m.lines.map(\.text) == hekitenOriginal.lines.map(\.text))
    #expect(m.lines.map(\.translation) == ["独自在暗地里 垂头丧气的你", nil, "可这片天空过于碧蓝耀眼",
                                           "我应该向你 说些什么好呢", "为你做些什么好呢", "依靠柔和而脆弱的心灵生活的我们"])
    #expect(m.source == .lrclib && !m.isTranslationOnly)
}

@Test func translationUpToToleranceEarlyStillJoinsItsLine() throws {
    let o = Lyrics(lines: lines([(10, "a"), (20, "b")]), source: .lrclib)
    let t = Lyrics(lines: lines([(9.5, "甲"), (19.45, "乙")]), source: .netease, translationOnly: true)
    #expect(try #require(o.mergingTranslation(from: t)).lines.map(\.translation) == ["甲", "乙"])
}

@Test func translationOverABlankLineIsNotPlaced() throws {
    // 1 of 5 unplaced (20%) is still accepted; the blank line gets nothing.
    let o = Lyrics(lines: lines([(10, "a"), (20, ""), (30, "c"), (40, "d"), (50, "e")]), source: .lrclib)
    let t = Lyrics(lines: lines([(10.2, "甲"), (25, "间奏?"), (30.2, "丙"), (40.2, "丁"), (50.2, "戊")]), source: .netease, translationOnly: true)
    let m = try #require(o.mergingTranslation(from: t))
    #expect(m.lines.map(\.translation) == ["甲", nil, "丙", "丁", "戊"])
}

@Test func tooManyUnplacedTranslationsGiveUp() {
    let o = Lyrics(lines: lines([(10, "a"), (20, ""), (30, "c")]), source: .lrclib)
    let t = Lyrics(lines: lines([(2, "片头"), (10.2, "甲"), (22, "?"), (30.2, "丙")]), source: .netease, translationOnly: true)
    #expect(o.mergingTranslation(from: t) == nil) // 2 of 4 unplaced
}

private let joinTrack = Track(title: "碧天伴走", artist: "MyGO!!!!!", album: "", duration: 219)

private func joinSources(netease: [Candidate], neteaseLyrics: [String: Lyrics], lrclibDuration: TimeInterval = 219) -> [FakeSource] {
    [FakeSource(.netease, netease, lyrics: neteaseLyrics),
     FakeSource(.lrclib, [Candidate(id: "l", title: "碧天伴走", artists: ["MyGO!!!!!"], duration: lrclibDuration, source: .lrclib)],
                lyrics: ["l": hekitenOriginal])]
}

private let tOnlyCandidate = Candidate(id: "t", title: "碧天伴走", artists: ["MyGO!!!!!"], duration: 218.87, source: .netease)

@Test func translatedModeJoinsLrclibWithTranslationOnlyNetease() async {
    let f = LyricsFetcher(sources: joinSources(netease: [tOnlyCandidate], neteaseLyrics: ["t": hekitenTranslation]), cache: LyricsCache(directory: tempDir()))
    let l = await f.lyrics(for: joinTrack, wantTranslation: true)
    #expect(l?.source == .lrclib && l?.lines.first?.translation == "独自在暗地里 垂头丧气的你")
}

@Test func originalModeIgnoresTranslationOnlyNetease() async {
    let f = LyricsFetcher(sources: joinSources(netease: [tOnlyCandidate], neteaseLyrics: ["t": hekitenTranslation]), cache: LyricsCache(directory: tempDir()))
    let l = await f.lyrics(for: joinTrack, wantTranslation: false)
    #expect(l?.source == .lrclib && l?.hasTranslation == false)
}

@Test func noJoinWithoutATierOneLrclib() async {
    let f = LyricsFetcher(sources: joinSources(netease: [tOnlyCandidate], neteaseLyrics: ["t": hekitenTranslation], lrclibDuration: 260),
                          cache: LyricsCache(directory: tempDir()))
    let l = await f.lyrics(for: joinTrack, wantTranslation: true)
    #expect(l?.source == .lrclib && l?.hasTranslation == false) // LRCLIB's tier 2, as before
}

@Test func translationOnlyIsTakenOnlyWhenNeteaseHasNoFullLyrics() async {
    // A full NetEase version, even a weaker match, wins over a translation-only one: same as before.
    let full = Candidate(id: "full", title: "碧天伴走", artists: ["MyGO!!!!!"], duration: 260, source: .netease)
    let dir = tempDir()
    let f = LyricsFetcher(sources: joinSources(netease: [tOnlyCandidate, full],
                                               neteaseLyrics: ["t": hekitenTranslation, "full": lyr("full", .netease)]),
                          cache: LyricsCache(directory: dir))
    _ = await f.lyrics(for: joinTrack, wantTranslation: true)
    let r = LyricsCache(directory: dir).results(for: joinTrack)[.netease]
    #expect(r?.tier == 2 && r?.lyrics?.isTranslationOnly == false)
}

@Test func translationOnlyNeverReplacesFullLyrics() {
    let tOnly = SourceResult(lyrics: hekitenTranslation, tier: 1)
    let full2 = SourceResult(lyrics: lyr("x", .netease), tier: 2)
    #expect(!tOnly.isBetter(than: full2))
    #expect(full2.isBetter(than: tOnly))
    #expect(tOnly.isBetter(than: .none))
}

@Test func translationOnlyDoesNotCountAsAGoodMatchForTheNativeNameStage() async {
    // Romanized title: NetEase finds only a translation-only version, LRCLIB nothing: Apple is still asked.
    let names = FakeNames(native)
    let ne = FakeSource(.netease, [Candidate(id: "t", title: "Natsu No Uta", artists: ["banaP"], duration: 289, source: .netease)],
                        lyrics: ["t": Lyrics(lines: lines([(1, "甲")]), source: .netease, translationOnly: true)])
    _ = await find(romanized, [ne, nameSource(.lrclib)], names, translated: false)
    #expect(names.calls == 1)
}

/// A cache file written before translation-only lyrics were used: NetEase "not found", the native name
/// looked up and finished.
private func oldEntryDir(_ t: Track, lrclib: SourceResult, name: NativeName) throws -> URL {
    let dir = tempDir()
    let cache = LyricsCache(directory: dir)
    cache.save(.none, from: .netease, for: t)
    cache.save(lrclib, from: .lrclib, for: t)
    cache.save(NativeLookup(name: name, done: true, triedWithoutFeat: true), for: t)
    for f in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
        var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: f)) as? [String: Any])
        json["triedTranslationOnly"] = nil
        try JSONSerialization.data(withJSONObject: json).write(to: f)
    }
    return dir
}

@Test func oldNotFoundFromNeteaseIsSearchedAgainByTheSavedNativeName() async throws {
    let t = Track(title: "HekitenBansou", artist: "MyGO!!!!!", album: "", duration: 219, isAppleMusic: true)
    let name = NativeName(title: "碧天伴走", artist: "MyGO!!!!!", duration: 218.867)
    let dir = try oldEntryDir(t, lrclib: SourceResult(lyrics: hekitenOriginal, tier: 1), name: name)
    let names = FakeNames(name)
    let r = await find(t, joinSources(netease: [tOnlyCandidate], neteaseLyrics: ["t": hekitenTranslation]), names, translated: true, dir: dir)
    let l = await LyricsFetcher(sources: joinSources(netease: [tOnlyCandidate], neteaseLyrics: ["t": hekitenTranslation]),
                                cache: LyricsCache(directory: dir)).lyrics(for: t, wantTranslation: true)
    #expect(r.improved)
    #expect(l?.lines.first?.translation == "独自在暗地里 垂头丧气的你")
    #expect(names.calls == 0) // the saved name is used, Apple isn't asked again
}

@Test func notFoundSavedNowIsNotSearchedAgain() async {
    let dir = tempDir()
    let ne = FakeSource(.netease)
    let t = Track(title: "x", artist: "y", album: "", duration: 100)
    _ = await LyricsFetcher(sources: [ne], cache: LyricsCache(directory: dir)).lyrics(for: t, wantTranslation: true)
    _ = await LyricsFetcher(sources: [ne], cache: LyricsCache(directory: dir)).lyrics(for: t, wantTranslation: true)
    #expect(ne.searchCalls == 1)
}

// MARK: - Panel refresh schedule (2026-11-23)

private let ps0 = Date(timeIntervalSinceReferenceDate: 1000)
private let psLines = [LyricLine(time: 1, text: "a"), LyricLine(time: 4, text: "b"), LyricLine(time: 9, text: "c")]

@Test func panelRedrawsLyricsOnlyWhenALineStarts() {
    let dates = PanelSchedule.lineChanges(lines: psLines, position: 3, isAdvancing: true, now: ps0)
    #expect(dates == [ps0, ps0.addingTimeInterval(1), ps0.addingTimeInterval(6)])
}

@Test func pausedPanelDrawsLyricsOnce() {
    #expect(PanelSchedule.lineChanges(lines: psLines, position: 3, isAdvancing: false, now: ps0) == [ps0])
}

@Test func panelClockFlipsWhenTheRoundedSecondChanges() {
    // "m:ss" rounds the position, so it changes as the position reaches x.5.
    #expect(PanelSchedule.secondFlip(position: 3.2, now: ps0) == ps0.addingTimeInterval(0.3))
    #expect(PanelSchedule.secondFlip(position: 3.7, now: ps0) == ps0.addingTimeInterval(0.8))
    #expect(PanelSchedule.secondFlip(position: 3.5, now: ps0) == ps0.addingTimeInterval(1))
}

// MARK: - Duplicate catalogue entries (2026-11-23)

/// Saved before duplicates were handled, "no name" may have meant "two equal entries": ask once more.
@Test func oldLookupWithoutANameAsksAppleOnceMore() async throws {
    let dir = tempDir()
    LyricsCache(directory: dir).save(NativeLookup(name: nil, done: true), for: romanized)
    for f in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
        var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: f)) as? [String: Any])
        var lookup = try #require(json["nativeLookup"] as? [String: Any])
        lookup["catalogRule"] = nil
        json["nativeLookup"] = lookup
        try JSONSerialization.data(withJSONObject: json).write(to: f)
    }
    let names = FakeNames(native)
    let sources = [nameSource(.netease, renamed(.netease)), nameSource(.lrclib)]
    #expect(await find(romanized, sources, names, dir: dir).text == "renamed")
    _ = await find(romanized, sources, names, dir: dir)
    #expect(names.calls == 1)
}
