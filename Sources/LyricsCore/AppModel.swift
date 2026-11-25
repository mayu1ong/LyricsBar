import Foundation
import Observation

public struct PlayerSnapshot: Sendable, Equatable {
    public var track: Track?
    public var position: TimeInterval
    public var isPlaying: Bool

    public init(track: Track?, position: TimeInterval, isPlaying: Bool) {
        self.track = track
        self.position = position
        self.isPlaying = isPlaying
    }
}

public protocol PlayerReader: Sendable {
    /// nil when the player app is not running.
    func read() async -> PlayerSnapshot?
}

/// Commands sent to the player, plus the current track's cover.
public protocol PlayerControl: Sendable {
    func playPause() async
    func nextTrack() async
    func previousTrack() async
    func seek(to position: TimeInterval) async
    /// Image data (JPEG/PNG) of the current track's artwork, if the player has one.
    func artwork() async -> Data?
}

@MainActor @Observable
public final class AppModel {
    public private(set) var track: Track?
    public private(set) var lyrics: Lyrics? { didSet { rescheduleTicker() } }
    public private(set) var sample: PlaybackSample? { didSet { rescheduleTicker() } }
    public private(set) var isLoading = false
    /// What the status bar shows; only reassigned when it actually changes (see `tick`).
    public private(set) var currentDisplay: StatusDisplay = .icon
    /// What was shown before `currentDisplay` (e.g. to pick the entrance animation after an interlude).
    @ObservationIgnored public private(set) var previousDisplay: StatusDisplay = .icon
    public let settings: AppSettings

    @ObservationIgnored private let reader: PlayerReader
    @ObservationIgnored private let fetcher: LyricsFetcher
    @ObservationIgnored private var loop: Task<Void, Never>?

    /// Cover of the current track (nil while loading or when the player has none).
    public private(set) var artwork: Data?
    @ObservationIgnored private let control: PlayerControl?

    public init(reader: PlayerReader, fetcher: LyricsFetcher, settings: AppSettings, control: PlayerControl? = nil) {
        self.reader = reader
        self.fetcher = fetcher
        self.settings = settings
        self.control = control
    }

    public var hasControls: Bool { control != nil }

    public func playPause() async {
        guard let control else { return }
        expectPlaying(!isPlaying, for: 1.5) // instant feedback; Music takes a moment to report it
        await control.playPause()
        await poll()
    }

    /// Player state we just asked for; stale reads saying otherwise are ignored until it shows up
    /// or the grace period ends.
    @ObservationIgnored private var expected: (playing: Bool, until: Date)?

    public func expectPlaying(_ playing: Bool, for seconds: TimeInterval) {
        let now = Date()
        expected = (playing, now.addingTimeInterval(seconds))
        isPlaying = playing
        // The icon flips at once; the clock only starts once the position is seen moving.
        verifier.reset()
        sample = PlaybackSample(position: position(now: now), sampledAt: now, isPlaying: false)
        tick(now: now)
    }

    public func nextTrack() async {
        await control?.nextTrack()
        await poll()
    }

    public func previousTrack() async {
        await control?.previousTrack()
        await poll()
    }

    /// Jumps to `position`; lyrics follow immediately instead of waiting for the next poll.
    public func seek(to position: TimeInterval) async {
        guard let control else { return }
        verifier.reset()
        sample = PlaybackSample(position: position, sampledAt: Date(), isPlaying: false)
        tick(now: Date())
        await control.seek(to: position)
    }

    private func loadArtwork(for t: Track) {
        artwork = nil
        guard let control else { return }
        Task {
            let data = await control.artwork()
            guard self.track == t else { return } // song changed meanwhile
            self.artwork = data
        }
    }

    /// The player's play/pause state (drives the ⏯ icon).
    public private(set) var isPlaying = false
    /// Whether the song position is verified to be moving: false when paused, and while the player says
    /// "playing" but hasn't proved it yet (see `PlaybackVerifier`). Drives the clock and all scrolling.
    public var isAdvancing: Bool { sample?.isPlaying ?? false }
    @ObservationIgnored private var verifier = PlaybackVerifier()

    /// Reads the player once. Returns false when the player app is not running.
    @discardableResult
    public func poll() async -> Bool {
        guard var snap = await reader.read() else {
            track = nil; lyrics = nil; sample = nil; isLoading = false; artwork = nil; isPlaying = false; verifier.reset()
            tick(now: Date())
            return false
        }
        let now = Date()
        if let e = expected {
            if snap.isPlaying == e.playing || now >= e.until { expected = nil }
            else { snap.isPlaying = e.playing } // player hasn't caught up yet
        }
        if isPlaying != snap.isPlaying { isPlaying = snap.isPlaying }
        // Don't run the clock ahead of the song: scrolling would race ahead and then snap back.
        let advancing = verifier.observe(track: snap.track, position: snap.position, isPlaying: snap.isPlaying, at: now)
        // Only replace the sample when playback deviates from the extrapolation (seek, pause, drift).
        // Rewriting it on every poll would invalidate every observing view 5 times a second.
        if let s = sample, s.isPlaying == advancing, abs(s.position(at: now) - snap.position) < 0.25 {
            // on schedule
        } else {
            sample = PlaybackSample(position: snap.position, sampledAt: now, isPlaying: advancing)
        }
        if snap.track != track {
            track = snap.track
            lyrics = nil
            if let t = snap.track { load(t); loadArtwork(for: t) } else { isLoading = false; artwork = nil }
        }
        tick(now: now)
        return true
    }

    @ObservationIgnored private var loadGeneration = 0

    private func load(_ t: Track) {
        // Radio / URL streams report no duration and a station name as title: matching would be a guess.
        guard t.duration > 0 else { isLoading = false; return }
        isLoading = true
        loadGeneration += 1
        let generation = loadGeneration
        let want = settings.lyricsMode.wantsTranslation
        Task {
            let l = await fetcher.lyrics(for: t, wantTranslation: want)
            await self.present(l, for: t, wantTranslation: want, generation: generation)
        }
    }

    private func isCurrent(_ t: Track, _ generation: Int) -> Bool {
        track == t && loadGeneration == generation
    }

    /// Shows what the first search found at once, then improves on it: break starts from the other
    /// source, and a search by the native name if the match wasn't good enough. Without any lyrics it
    /// stays "searching" until that has answered. Every step drops out if the song or mode changed.
    private func present(_ found: Lyrics?, for t: Track, wantTranslation: Bool, generation: Int) async {
        guard isCurrent(t, generation) else { return }
        if let found {
            lyrics = found
            isLoading = false
            await refineBreaks(for: t, generation: generation)
            guard isCurrent(t, generation) else { return }
        }
        if await fetcher.improveByNativeName(for: t, wantTranslation: wantTranslation) {
            let better = await fetcher.lyrics(for: t, wantTranslation: wantTranslation)
            guard isCurrent(t, generation) else { return }
            if let better {
                lyrics = better
                tick(now: Date())
                await refineBreaks(for: t, generation: generation)
            }
        }
        guard isCurrent(t, generation) else { return }
        isLoading = false
    }

    /// Once the other source has answered, corrects estimated break starts of the lyrics on screen.
    private func refineBreaks(for t: Track, generation: Int) async {
        guard let shown = lyrics else { return }
        let refined = await fetcher.refiningBreaks(of: shown, for: t)
        guard isCurrent(t, generation), refined != shown else { return }
        lyrics = refined
        tick(now: Date())
    }

    public func position(now: Date) -> TimeInterval { sample?.position(at: now) ?? 0 }

    public func display(now: Date) -> StatusDisplay {
        StatusDisplay.make(track: track, lyrics: lyrics, position: position(now: now), mode: settings.lyricsMode)
    }

    /// Recomputes the status bar content; assigns only on change so views redraw once per lyric line.
    public func tick(now: Date) {
        let d = display(now: now)
        if d != currentDisplay {
            previousDisplay = currentDisplay
            currentDisplay = d
        }
    }

    /// Seconds until the status bar may need to change (see `StatusDisplay.nextChange`), clamped to 0.02...0.5.
    public func nextTickDelay(now: Date) -> TimeInterval {
        guard isAdvancing, let lyrics else { return 0.5 }
        let pos = position(now: now)
        guard let next = StatusDisplay.nextChange(lyrics: lyrics, position: pos, trackDuration: track?.duration ?? 0) else { return 0.5 }
        return min(max(next - pos, 0.02), 0.5)
    }

    /// A sleeping ticker planned with the old position or lyrics: restart it, so it plans again.
    private func rescheduleTicker() {
        guard ticker != nil else { return }
        startTicker()
    }

    public func currentIndex(now: Date) -> Int? {
        guard let lyrics else { return nil }
        return LyricsIndex.current(in: lyrics.lines, at: position(now: now))
    }

    /// Translation is on but the current song's lyrics have none (drives the "未找到中文翻译" note).
    public var translationMissing: Bool {
        settings.lyricsMode.wantsTranslation && !isLoading && lyrics.map { !$0.hasTranslation } == true
    }

    /// Call when the "歌词显示" mode changes: switching to a translated mode re-checks the current song for a translation.
    public func translationSettingChanged() async {
        tick(now: Date())
        guard settings.lyricsMode.wantsTranslation, let t = track, t.duration > 0, lyrics?.hasTranslation != true else { return }
        loadGeneration += 1
        let generation = loadGeneration
        let l = await fetcher.lyrics(for: t, wantTranslation: true)
        guard isCurrent(t, generation) else { return }
        if let l {
            lyrics = l
            tick(now: Date()) // the mode was switched by hand: show it at once
        }
        // Supersedes any load still running (which drops its result), so this also ends "searching".
        await present(l, for: t, wantTranslation: true, generation: generation)
    }


    @ObservationIgnored private var ticker: Task<Void, Never>?

    func pollInterval(running: Bool, now: Date) -> TimeInterval {
        guard running else { return 2 }
        return verifier.wantsFastPolling(at: now) ? PlaybackVerifier.fastPollInterval : 0.5
    }

    func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let now = Date()
                self.tick(now: now)
                try? await Task.sleep(for: .seconds(self.nextTickDelay(now: now) + 0.005))
            }
        }
    }

    public func start() {
        guard loop == nil else { return }
        startTicker()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let running = await self.poll()
                try? await Task.sleep(for: .seconds(self.pollInterval(running: running, now: Date())))
            }
        }
    }
}
