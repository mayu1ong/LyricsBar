import Observation
import SwiftUI
import LyricsCore

/// Pointer-over-status-item state (set by StatusItemController's tracking area).
@MainActor @Observable
final class HoverState {
    var isHovering = false
}

/// What is drawn inside the menu bar button.
struct StatusBarView: View {
    let model: AppModel
    let hover: HoverState
    var onWidthChange: (CGFloat) -> Void

    static let iconWidth: CGFloat = 22
    private static let padding: CGFloat = 6

    var body: some View {
        // Redraws only when the displayed line or the playback sample (seek/pause) changes, not on a timer.
        let display = model.currentDisplay
        let layout = layout(for: display)
        ZStack(alignment: .leading) {
            content(display, layout).opacity(showControls ? 0 : 1)
            if showControls { controls(layout) }
        }
        .animation(.easeOut(duration: 0.15), value: showControls)
            .frame(width: layout.width, alignment: .leading)
            .frame(maxHeight: .infinity)
            .onChange(of: layout.width, initial: true) { _, w in onWidthChange(w) }
    }

    private struct Layout { var width: CGFloat; var textWidth: CGFloat; var font: NSFont }

    private func layout(for d: StatusDisplay) -> Layout {
        let s = model.settings
        let fixed = Self.iconWidth + s.width + Self.padding // fixed width while a song is loaded
        switch d {
        case .icon:
            return Layout(width: Self.iconWidth, textWidth: 0, font: .systemFont(ofSize: 13))
        case .single, .info, .noLyrics, .interlude:
            return Layout(width: fixed, textWidth: s.width, font: StatusFont.nsFont(family: s.fontName, size: s.fontSize))
        case .double:
            return Layout(width: fixed, textWidth: s.width,
                          font: StatusFont.nsFont(family: s.fontName, size: StatusFont.doubleLineSize))
        }
    }

    /// Scroll plan for the current text: lyric lines and intro info items follow their time span
    /// (paused → frozen at the same point); other text scrolls once at a steady speed.
    private var scroll: (pace: ScrollPace, elapsed: TimeInterval, playing: Bool) {
        let playing = model.isAdvancing // paused or buffering → frozen
        guard let sample = model.sample, let lyrics = model.lyrics else { return (.once, 0, playing) }
        let pos = sample.position(at: Date())
        guard let span = StatusDisplay.lineSpan(lyrics: lyrics, position: pos,
                                                trackDuration: model.track?.duration ?? 0) else { return (.once, 0, playing) }
        return (.synced(ScrollTiming(lineDuration: span.upperBound - span.lowerBound)), pos - span.lowerBound, playing)
    }

    /// Compact ⏮ ⏯ ⏭ while hovering (setting on, and something is loaded).
    var showControls: Bool {
        model.settings.hoverControls && hover.isHovering && model.track != nil
    }

    private func controls(_ l: Layout) -> some View {
        let gap = CGFloat(HoverControls.spacing) - 28
        return HStack(spacing: 0) {
            Text("♪").font(.system(size: 14)).frame(width: Self.iconWidth)
            HStack(spacing: gap) {
                ForEach(["backward.fill", model.isPlaying ? "pause.fill" : "play.fill", "forward.fill"], id: \.self) {
                    Image(systemName: $0).font(.system(size: 12)).frame(width: 28)
                }
            }
            .frame(width: l.textWidth)
        }
        .foregroundStyle(.primary)
        .transition(.opacity)
    }

    /// The first line after the interlude dots rises from below; everything else slides in from the right.
    /// Rises from below: the first line after the interlude dots, and the song's title when the song
    /// starts (sliding it in would fight with its scrolling). Everything else slides in from the right.
    private var entrance: Entrance {
        if case .interlude = model.previousDisplay { return .rise }
        if isSongTitle(model.currentDisplay) {
            switch model.previousDisplay {
            case .single, .double: return .slideLeft // outro after the last line
            default: return .rise
            }
        }
        return .slideLeft
    }

    private func isSongTitle(_ d: StatusDisplay) -> Bool {
        guard let t = model.track else { return false }
        switch d {
        case .info(let text), .noLyrics(let text): return text == "\(t.title) – \(t.artist)"
        default: return false
        }
    }

    private func isNoLyrics(_ d: StatusDisplay) -> Bool {
        if case .noLyrics = d { return true }
        return false
    }

    @ViewBuilder
    private func content(_ d: StatusDisplay, _ l: Layout) -> some View {
        HStack(spacing: 0) {
            Text("♪").font(.system(size: 14)).frame(width: Self.iconWidth)
            switch d {
            case .icon:
                EmptyView()
            case .single(let text):
                let sc = scroll
                MarqueeText(text: text, font: l.font, width: l.textWidth, pace: sc.pace, elapsed: sc.elapsed,
                            playing: sc.playing, entrance: entrance)
            case .double(let a, let b):
                let sc = scroll, entrance = entrance
                VStack(spacing: 0) {
                    MarqueeText(text: a, font: l.font, width: l.textWidth, pace: sc.pace, elapsed: sc.elapsed,
                                playing: sc.playing, entrance: entrance)
                    MarqueeText(text: b, font: l.font, width: l.textWidth, pace: sc.pace, elapsed: sc.elapsed,
                                playing: sc.playing, entrance: entrance)
                }
            case .info(let text), .noLyrics(let text):
                // One branch for both so "loading (no lyrics) → intro title" with the same text keeps the
                // same view and doesn't play its entrance twice. Intro info scrolls within its slot; titles
                // shown because there are no lyrics loop.
                let sc = scroll
                MarqueeText(text: text, font: l.font, width: l.textWidth,
                            pace: isNoLyrics(d) ? .loop : sc.pace, elapsed: isNoLyrics(d) ? 0 : sc.elapsed,
                            playing: sc.playing, entrance: entrance)
            case .interlude(let start, let end):
                let sample = model.sample
                let pos = sample?.position(at: Date()) ?? start
                InterludeDots(duration: end - start, elapsed: pos - start, playing: sample?.isPlaying ?? false,
                              width: l.textWidth, height: 22)
            }
        }
        .foregroundStyle(.primary)
    }
}
