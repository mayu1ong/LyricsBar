import AppKit
import Observation
import SwiftUI
import LyricsCore

/// Panel-local state (the toolchain has no SwiftUI macro plugin, so no @State).
@MainActor @Observable
final class PanelState {
    /// Slider value while the user drags; nil when not dragging (the slider follows playback).
    var scrubPosition: TimeInterval?
    /// True only while the popover is open. The popover's hosting view stays alive when closed, and
    /// its timers (progress, lyrics) kept re-laying out the slider: ~6% CPU for nothing.
    var isVisible = false
}

struct PanelView: View {
    let model: AppModel
    @Bindable var settings: AppSettings
    @Bindable var state: PanelState
    var onSettings: () -> Void

    var body: some View {
        if state.isVisible { content } else { Color.clear.frame(width: 340, height: 1) }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.track != nil {
                nowPlaying
                Divider()
            }
            lyricsArea
            Divider()
            HStack {
                Picker("歌词显示", selection: $settings.lyricsMode) {
                    ForEach(LyricsMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .fixedSize()
                .onChange(of: settings.lyricsMode) { Task { await model.translationSettingChanged() } }
                if model.translationMissing {
                    Text("（未找到中文翻译）").foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
                Button(action: onSettings) { Image(systemName: "gearshape") }
                    .buttonStyle(.borderless)
                    .help("设置")
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    @ViewBuilder private var lyricsArea: some View {
        if model.track != nil {
            VStack(alignment: .leading, spacing: 8) {
                if let lyrics = model.lyrics, !lyrics.lines.isEmpty {
                    // Redraw only when a line starts (reading the position here re-plans after seeks and pauses).
                    let now = Date()
                    TimelineView(.explicit(PanelSchedule.lineChanges(lines: lyrics.lines, position: model.position(now: now),
                                                                    isAdvancing: model.isAdvancing, now: now))) { ctx in
                        lines(lyrics, current: model.currentIndex(now: ctx.date))
                    }
                } else {
                    Text(model.isLoading ? "正在查找歌词…" : "未找到歌词").foregroundStyle(.secondary)
                }
            }
        } else {
            Text("未在播放").foregroundStyle(.secondary)
        }
    }

    // MARK: Now playing: cover, title, progress, transport

    private var nowPlaying: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                cover
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.track?.title ?? "").font(.headline).lineLimit(1)
                    Text(model.track?.artist ?? "").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            progress
            HStack(spacing: 28) {
                transportButton("backward.fill", help: "上一首") { await model.previousTrack() }
                transportButton(model.isPlaying ? "pause.fill" : "play.fill", help: model.isPlaying ? "暂停" : "播放",
                                size: 22) { await model.playPause() }
                transportButton("forward.fill", help: "下一首") { await model.nextTrack() }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var cover: some View {
        Group {
            if let data = model.artwork, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color.secondary.opacity(0.15)
                    Image(systemName: "music.note").font(.system(size: 22)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private var progress: some View {
        let duration = max(model.track?.duration ?? 0, 1)
        // Redraw when the rounded "m:ss" changes, not faster (paused: rarely; reading the position re-plans).
        let now = Date()
        return TimelineView(.periodic(from: PanelSchedule.secondFlip(position: model.position(now: now), now: now),
                                      by: model.isAdvancing ? 1 : 60)) { ctx in
            let current = state.scrubPosition ?? min(max(model.position(now: ctx.date), 0), duration)
            VStack(spacing: 2) {
                Slider(
                    value: Binding(get: { current }, set: { state.scrubPosition = $0 }),
                    in: 0...duration,
                    onEditingChanged: { editing in
                        guard !editing, let target = state.scrubPosition else { return }
                        Task {
                            await model.seek(to: target)
                            state.scrubPosition = nil
                        }
                    })
                .controlSize(.small)
                HStack {
                    Text(Self.time(current))
                    Spacer()
                    Text("-" + Self.time(duration - current))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
    }

    private func transportButton(_ symbol: String, help: String, size: CGFloat = 16,
                                 action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Image(systemName: symbol).font(.system(size: size)).frame(width: 28, height: 28)
        }
        .buttonStyle(.borderless)
        .help(help)
    }

    private static func time(_ t: TimeInterval) -> String {
        let s = Int(max(t, 0).rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: Lyrics

    private func lines(_ lyrics: Lyrics, current: Int?) -> some View {
        let c = current ?? -1
        let range = max(0, c - 1)...min(lyrics.lines.count - 1, c + 1)
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(range), id: \.self) { i in
                let line = lyrics.lines[i]
                let isCurrent = i == c
                let (main, sub) = texts(for: line)
                VStack(alignment: .leading, spacing: 1) {
                    Text(main.isEmpty ? "♪" : main)
                        .font(isCurrent ? .body.bold() : .body)
                        .foregroundStyle(isCurrent ? Color.accentColor : .secondary)
                    if let sub {
                        Text(sub).font(.caption).foregroundStyle(isCurrent ? .primary : .secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Main line and optional small line, following the "歌词显示" mode (same order as the status bar).
    private func texts(for line: LyricLine) -> (String, String?) {
        switch settings.lyricsMode {
        case .original: (line.text, nil)
        case .translation: (line.translation ?? line.text, nil)
        case .both: line.translation.map { ($0, line.text) } ?? (line.text, nil)
        }
    }
}
