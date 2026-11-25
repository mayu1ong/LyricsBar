import AppKit
import QuartzCore
import SwiftUI
import LyricsCore

/// How a line that doesn't fit should scroll. Every kind follows play/pause: paused freezes it in place.
enum ScrollPace: Equatable {
    /// Tied to a lyric line (or intro info slot): rest, then scroll so the end arrives just before it ends.
    case synced(ScrollTiming)
    /// One pass at a steady speed, then stop (text not tied to a line, e.g. the outro title).
    case once
    /// Seamless loop, always leftwards at a steady speed (title shown because no lyrics were found).
    case loop
}

/// How a new line enters.
enum Entrance: Equatable {
    case slideLeft   // from the right, moving left like the scroll (default)
    case rise        // from below, moving up (first line after an interlude)
}

/// Single-line text inside a fixed width: centered when it fits; otherwise it scrolls right-to-left
/// once and stops at the end (or loops seamlessly with `.loop`). Pausing playback freezes the scroll
/// exactly where it is; resuming continues from there.
///
/// Core Animation moves the layer in the render server: a SwiftUI per-frame animation here cost
/// 30–40% CPU, this costs ~nothing.
struct MarqueeText: NSViewRepresentable {
    let text: String
    let font: NSFont
    let width: CGFloat
    var color: NSColor = .labelColor
    var pace: ScrollPace = .once
    /// Seconds into the scroll timeline right now (for `.synced`: since the line started).
    var elapsed: TimeInterval = 0
    var playing: Bool = true
    var entrance: Entrance = .slideLeft

    func makeNSView(context: Context) -> MarqueeView { MarqueeView() }

    func updateNSView(_ view: MarqueeView, context: Context) {
        view.configure(.init(text: text, font: font, width: width, color: color, pace: pace, entrance: entrance),
                       elapsed: elapsed, playing: playing)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MarqueeView, context: Context) -> CGSize? {
        CGSize(width: width, height: ceil(font.ascender - font.descender + font.leading))
    }
}

final class MarqueeView: NSView {
    static let speed: CGFloat = 30                 // points per second for steady scrolling
    static let steadyHold: CFTimeInterval = 1      // rest before steady scrolling starts
    static let loopHold: CFTimeInterval = 1.5      // rest at the start of every round when looping
    static let loopGap: CGFloat = 32               // blank space between the end and the next copy

    struct Config: Equatable {
        var text: String
        var font: NSFont
        var width: CGFloat
        var color: NSColor
        var pace: ScrollPace
        var entrance: Entrance
    }

    /// Plain layer showing a bitmap of the text. The bitmap is drawn with the same NSStringDrawing call
    /// that measures it, so the scroll distance always matches what is on screen. (CATextLayer laid out
    /// mixed CJK/Latin text wider than NSAttributedString.size reported, cutting off line ends.)
    private let textLayer = CALayer()
    /// Second copy of the text, following `textLayer` one gap behind; only shown while looping.
    /// When it reaches the start the picture equals the first frame, so the round restarts invisibly.
    private let loopCopy = CALayer()
    /// Time container for the scroll and the edge fades: speed 0 freezes both (pause).
    private let clock = CALayer()
    private static let inset: CGFloat = 2
    private var config: Config?
    /// Scroll-timeline position at `anchorTime` (media time); frozen while paused.
    private var anchorElapsed: TimeInterval = 0
    private var anchorTime: CFTimeInterval = 0
    private var isPaused = false

    private var elapsedNow: TimeInterval {
        isPaused ? anchorElapsed : anchorElapsed + (CACurrentMediaTime() - anchorTime)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        textLayer.contentsGravity = .left
        textLayer.actions = ["contents": NSNull(), "position": NSNull(), "bounds": NSNull(), "transform": NSNull()]
        clock.actions = ["position": NSNull(), "bounds": NSNull()]
        loopCopy.contentsGravity = .left
        loopCopy.actions = ["contents": NSNull(), "position": NSNull(), "bounds": NSNull(), "hidden": NSNull()]
        loopCopy.isHidden = true
        textLayer.addSublayer(loopCopy)
        clock.addSublayer(textLayer)
        layer?.addSublayer(clock)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    static let appearDuration: CFTimeInterval = 0.4
    static let appearShift: CGFloat = 8 // slideLeft: starts this far to the right
    static let appearRise: CGFloat = 4  // rise: starts this far below (layer y axis points up)

    /// Size and scale the current animation was built for; layout passes that don't change them must not
    /// rebuild (a text change triggered 14–18 layout passes, each removing and re-adding the animation,
    /// which showed as a jitter).
    private var builtSize: CGSize = .zero
    private var builtScale: CGFloat = 0
    private var builtAppearance: NSAppearance.Name?

    func configure(_ new: Config, elapsed: TimeInterval, playing: Bool) {
        if let old = config, old.text == new.text, old.font == new.font, old.width == new.width,
           old.color == new.color, old.pace == new.pace {
            // Same run. Re-renders on every player read report a slightly different position: ignore
            // that unless it's a real jump (seek; pauses are noticed up to one poll late, hence 1 s).
            if case .synced = new.pace, abs(elapsed - elapsedNow) > 1 {
                restart(new, elapsed: elapsed, playing: playing)
            } else if playing == isPaused {
                playing ? resume() : pause()
            }
            config = new // entrance may differ; it only matters for the next text
            return
        }
        // Every new line fades in with a short movement (see Entrance) instead of popping in.
        if config?.text != new.text { animateAppearance(new.entrance) }
        // A different pace is a different timeline (e.g. "searching" loop → intro slot): use its own position.
        restart(new, elapsed: elapsed, playing: playing)
    }

    private func restart(_ new: Config, elapsed: TimeInterval, playing: Bool) {
        config = new
        anchorElapsed = elapsed
        anchorTime = CACurrentMediaTime()
        isPaused = !playing
        rebuild()
    }

    private func pause() {
        anchorElapsed = elapsedNow
        isPaused = true
        freezeClock()
    }

    private func resume() {
        anchorTime = CACurrentMediaTime()
        isPaused = false
        let frozen = clock.timeOffset
        clock.speed = 1
        clock.timeOffset = 0
        clock.beginTime = 0
        clock.beginTime = clock.convertTime(CACurrentMediaTime(), from: nil) - frozen
    }

    private func freezeClock() {
        let t = clock.convertTime(CACurrentMediaTime(), from: nil)
        clock.speed = 0
        clock.timeOffset = t
    }

    private func animateAppearance(_ entrance: Entrance) {
        guard let root = layer else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        let move: CABasicAnimation
        switch entrance {
        case .slideLeft:
            move = CABasicAnimation(keyPath: "transform.translation.x")
            move.fromValue = Self.appearShift
        case .rise:
            move = CABasicAnimation(keyPath: "transform.translation.y")
            move.fromValue = -Self.appearRise
        }
        move.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [fade, move]
        group.duration = Self.appearDuration
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        root.add(group, forKey: "appear")
    }

    override func layout() {
        super.layout()
        if bounds.size != builtSize { rebuild() }
    }
    /// The status bar refreshes its snapshots by reporting an appearance change that often isn't one.
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if effectiveAppearance.name != builtAppearance { rebuild() }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if (window?.backingScaleFactor ?? 2) != builtScale { rebuild() }
    }

    /// Draws the text into a bitmap; returns it with its exact point size (including a small inset so
    /// glyph overhangs are not clipped).
    private static func render(_ c: Config, appearance: NSAppearance, scale: CGFloat) -> (CGImage?, CGFloat, CGFloat) {
        var color = c.color
        appearance.performAsCurrentDrawingAppearance { color = NSColor(cgColor: c.color.cgColor) ?? c.color }
        let attributed = NSAttributedString(string: c.text, attributes: [.font: c.font, .foregroundColor: color])
        let bounds = attributed.boundingRect(with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude),
                                             options: [.usesLineFragmentOrigin, .usesFontLeading])
        let width = ceil(bounds.width) + inset * 2
        let height = ceil(max(bounds.height, c.font.ascender - c.font.descender + c.font.leading))
        let pixelsW = Int(width * scale), pixelsH = Int(height * scale)
        guard pixelsW > 0, pixelsH > 0,
              let ctx = CGContext(data: nil, width: pixelsW, height: pixelsH, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return (nil, width, height) }
        ctx.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        appearance.performAsCurrentDrawingAppearance {
            attributed.draw(with: CGRect(x: inset, y: (height - bounds.height) / 2, width: bounds.width, height: bounds.height),
                            options: [.usesLineFragmentOrigin, .usesFontLeading])
        }
        NSGraphicsContext.restoreGraphicsState()
        return (ctx.makeImage(), width, height)
    }

    private func rebuild() {
        guard let c = config else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let scale = window?.backingScaleFactor ?? 2
        builtSize = bounds.size
        builtScale = scale
        builtAppearance = effectiveAppearance.name
        let (image, textWidth, lineHeight) = Self.render(c, appearance: effectiveAppearance, scale: scale)
        let y = max(0, (bounds.height - lineHeight) / 2)
        textLayer.contents = image
        textLayer.contentsScale = scale
        textLayer.removeAllAnimations()
        clock.speed = 1
        clock.timeOffset = 0
        clock.beginTime = 0
        clock.frame = bounds
        // Reset the previous line's scroll offset BEFORE setting the frame: setting `frame` on a
        // translated layer positions it so the *translated* frame lands there, which pushed each new
        // line right by the previous line's scroll distance (ends got cut off).
        textLayer.transform = CATransform3DIdentity

        let loops = c.pace == .loop && textWidth > c.width
        loopCopy.isHidden = !loops
        loopCopy.contents = loops ? image : nil
        loopCopy.contentsScale = scale
        loopCopy.frame = CGRect(x: textWidth + Self.loopGap, y: 0, width: textWidth, height: lineHeight)

        guard textWidth > c.width else {
            textLayer.frame = CGRect(x: (bounds.width - textWidth) / 2, y: y, width: textWidth, height: lineHeight)
            clock.mask = nil
            return
        }
        textLayer.frame = CGRect(x: 0, y: y, width: textWidth, height: lineHeight)
        // Looping moves until the copy stands where the text began; otherwise stop when the end of the
        // text reaches the right edge.
        let travel = loops ? textWidth + Self.loopGap : textWidth - c.width
        let now = clock.convertTime(CACurrentMediaTime(), from: nil)
        let begin = now - elapsedNow

        // One timeline for both the scroll and the edge fades: hold until t0, scroll t0→t1, rest until d.
        let d: CFTimeInterval, t0: CFTimeInterval, t1: CFTimeInterval
        switch c.pace {
        case .synced(let timing):
            d = max(timing.lineDuration, 0.01)
            t0 = min(max(timing.holdEnd, 0), d)
            t1 = min(max(timing.scrollEnd, t0), d)
        case .once:
            t0 = Self.steadyHold
            t1 = t0 + CFTimeInterval(travel / Self.speed)
            d = max(t1, 0.01)
        case .loop:
            t0 = Self.loopHold
            t1 = t0 + CFTimeInterval(travel / Self.speed)
            d = t1
        }
        func keyTimes(_ times: [CFTimeInterval]) -> [NSNumber] { times.map { NSNumber(value: min(max($0 / d, 0), 1)) } }

        let scroll = CAKeyframeAnimation(keyPath: "transform.translation.x")
        scroll.values = [0, 0, -travel, -travel]
        scroll.keyTimes = keyTimes([0, t0, t1, d])
        for a in [scroll] { a.duration = d; a.beginTime = begin; a.fillMode = .both; a.isRemovedOnCompletion = false; a.calculationMode = .linear }
        if loops { scroll.repeatCount = .infinity }
        textLayer.transform = CATransform3DMakeTranslation(-travel, 0, 0) // final resting place
        textLayer.add(scroll, forKey: "marquee")

        // Soft edges: right edge fades while more text is hidden there, left edge once text has
        // scrolled under it (a loop ends as it began: right edge only). Ramps take ≤0.25 s so the fades
        // ease in/out with the motion.
        let mask = edgeMask
        mask.frame = clock.bounds
        clock.mask = mask
        let f = NSNumber(value: Double(min(Self.fadeWidth / max(bounds.width, 1), 0.3)))
        let one = NSNumber(value: 1.0), zero = NSNumber(value: 0.0)
        let rightOnly = [zero, zero, NSNumber(value: 1 - f.doubleValue), one]
        let both = [zero, f, NSNumber(value: 1 - f.doubleValue), one]
        let leftOnly = [zero, f, one, one]
        let ramp = min(0.25, (t1 - t0) / 3)
        let fades = CAKeyframeAnimation(keyPath: "locations")
        let endState = loops ? rightOnly : leftOnly
        fades.values = [rightOnly, rightOnly, both, both, endState, endState]
        fades.keyTimes = keyTimes([0, t0, t0 + ramp, t1 - ramp, t1, d])
        fades.duration = d; fades.beginTime = begin; fades.fillMode = .both; fades.isRemovedOnCompletion = false
        if loops { fades.repeatCount = .infinity }
        mask.removeAllAnimations()
        mask.locations = endState // final state
        mask.add(fades, forKey: "fades")
        if isPaused { freezeClock() } // built at the current point, then held there
    }

    static let fadeWidth: CGFloat = 7

    private lazy var edgeMask: CAGradientLayer = {
        let g = CAGradientLayer()
        g.startPoint = CGPoint(x: 0, y: 0.5)
        g.endPoint = CGPoint(x: 1, y: 0.5)
        g.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        g.actions = ["locations": NSNull(), "bounds": NSNull(), "position": NSNull()]
        return g
    }()
}

