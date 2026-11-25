import AppKit
import LyricsCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel!
    private var statusController: StatusItemController!
    private var musicObserver: NSObjectProtocol?
    private var pollAfterNotification: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let fetcher = LyricsFetcher(sources: [NetEaseSource(), LRCLIBSource()],
                                    cache: LyricsCache(directory: LyricsCache.defaultDirectory),
                                    nativeNames: AppleCatalog())
        let music = MusicReader(), spotify = SpotifyPlayer()
        let players = MultiPlayer([("music", music, music), ("spotify", spotify, spotify)])
        model = AppModel(reader: players, fetcher: fetcher, settings: AppSettings(), control: players)
        statusController = StatusItemController(model: model)
        model.start()

        // Music posts this when the song changes, and on pause and play (not on seeks). Read once the
        // burst has settled instead of waiting for the next poll; that read is a full one (see ReadPlanner).
        musicObserver = DistributedNotificationCenter.default().addObserver(
            forName: .init("com.apple.Music.playerInfo"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.musicNotified(music) }
        }
    }

    private func musicNotified(_ music: MusicReader) {
        music.notified()
        pollAfterNotification?.cancel()
        pollAfterNotification = Task { [weak self] in
            try? await Task.sleep(for: .seconds(ReadPlanner.settle + 0.05))
            guard !Task.isCancelled else { return }
            await self?.model.poll()
        }
    }
}
