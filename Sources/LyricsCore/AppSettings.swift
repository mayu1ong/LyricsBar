import Foundation
import Observation

/// What the status bar (and panel) shows for each line.
public enum LyricsMode: String, CaseIterable, Sendable {
    case original, translation, both

    public var displayName: String {
        switch self {
        case .original: "原文"
        case .translation: "翻译"
        case .both: "翻译+原文"
        }
    }

    public var wantsTranslation: Bool { self != .original }
}

@MainActor @Observable
public final class AppSettings {
    public static let fontSizeRange: ClosedRange<Double> = 10...16
    public static let widthRange: ClosedRange<Double> = 120...800

    @ObservationIgnored private let defaults: UserDefaults

    /// "" means the system font.
    public var fontName: String { didSet { defaults.set(fontName, forKey: "fontName") } }
    public var fontSize: Double {
        didSet {
            let c = fontSize.clamped(to: Self.fontSizeRange)
            if c != fontSize { fontSize = c } else { defaults.set(fontSize, forKey: "fontSize") }
        }
    }
    public var width: Double {
        didSet {
            let c = width.clamped(to: Self.widthRange)
            if c != width { width = c } else { defaults.set(width, forKey: "width") }
        }
    }
    /// Show compact ⏮ ⏯ ⏭ controls in the status bar while the pointer hovers over it.
    public var hoverControls: Bool { didSet { defaults.set(hoverControls, forKey: "hoverControls") } }
    public var lyricsMode: LyricsMode { didSet { defaults.set(lyricsMode.rawValue, forKey: "lyricsMode") } }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        fontName = defaults.string(forKey: "fontName") ?? ""
        fontSize = (defaults.object(forKey: "fontSize") as? Double ?? 13).clamped(to: Self.fontSizeRange)
        width = (defaults.object(forKey: "width") as? Double ?? 300).clamped(to: Self.widthRange)
        hoverControls = defaults.bool(forKey: "hoverControls")
        if let raw = defaults.string(forKey: "lyricsMode"), let mode = LyricsMode(rawValue: raw) {
            lyricsMode = mode
        } else {
            // Migrate the old "显示翻译" checkbox: on meant original + translation.
            lyricsMode = defaults.bool(forKey: "showTranslation") ? .both : .original
        }
    }
}

extension Comparable {
    func clamped(to r: ClosedRange<Self>) -> Self { min(max(self, r.lowerBound), r.upperBound) }
}
