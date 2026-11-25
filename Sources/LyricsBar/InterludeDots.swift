import AppKit
import QuartzCore
import SwiftUI

/// Apple Music–style interlude indicator: three dots that light up one after another as the
/// instrumental break progresses, gently "breathing", then swell and shrink away just before the
/// next line. Paused: the whole animation (lit progress, breathing, outro) freezes exactly where it is
/// and resumes from there — it is not restarted.
/// All motion is Core Animation (render server), so it costs ~no app CPU.
struct InterludeDots: NSViewRepresentable {
    let duration: TimeInterval     // length of the break
    let elapsed: TimeInterval      // how far into the break we are now
    let playing: Bool
    let width: CGFloat
    let height: CGFloat

    func makeNSView(context: Context) -> InterludeDotsView { InterludeDotsView() }
    func updateNSView(_ v: InterludeDotsView, context: Context) {
        v.configure(.init(duration: duration, elapsed: elapsed, playing: playing))
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: InterludeDotsView, context: Context) -> CGSize? {
        CGSize(width: width, height: height)
    }
}

final class InterludeDotsView: NSView {
    struct Config: Equatable { var duration: TimeInterval; var elapsed: TimeInterval; var playing: Bool }

    static let diameter: CGFloat = 5
    static let spacing: CGFloat = 5
    static let dim: Float = 0.25
    static let breathPeriod: CFTimeInterval = 2.5

    private let clock = CALayer()    // time container: speed 0 freezes everything below it
    private let outro = CALayer()    // swell-and-vanish at the end
    private let breath = CALayer()   // continuous gentle pulse
    private let dots = (0..<3).map { _ in CALayer() }
    private var config: Config?
    /// Break time at `anchorTime` (media time); frozen while paused.
    private var anchorElapsed: TimeInterval = 0
    private var anchorTime: CFTimeInterval = 0
    private var isPaused = false

    private var elapsedNow: TimeInterval {
        isPaused ? anchorElapsed : anchorElapsed + (CACurrentMediaTime() - anchorTime)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for d in dots {
            d.cornerRadius = Self.diameter / 2
            breath.addSublayer(d)
        }
        outro.addSublayer(breath)
        clock.addSublayer(outro)
        layer?.addSublayer(clock)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(_ new: Config) {
        if let old = config, old == new { return }
        let sameBreak = config.map { $0.duration == new.duration } ?? false
        // A jump (seek) or a different break: rebuild from the reported position.
        // Pause is noticed up to one poll (0.5 s) late, so only differences over 1 s count as a jump.
        guard sameBreak, abs(new.elapsed - elapsedNow) < 1 else {
            config = new
            anchorElapsed = new.elapsed
            anchorTime = CACurrentMediaTime()
            isPaused = !new.playing
            rebuild()
            return
        }
        let wasPlaying = config?.playing ?? false
        config = new
        if wasPlaying && !new.playing {          // pause: freeze in place
            anchorElapsed = elapsedNow
            isPaused = true
            freezeClock()
        } else if !wasPlaying && new.playing {   // resume: continue from the frozen moment
            anchorTime = CACurrentMediaTime()
            isPaused = false
            resumeClock()
        }
    }

    private func freezeClock() {
        let t = clock.convertTime(CACurrentMediaTime(), from: nil)
        clock.speed = 0
        clock.timeOffset = t
    }

    private func resumeClock() {
        let frozen = clock.timeOffset
        clock.speed = 1
        clock.timeOffset = 0
        clock.beginTime = 0
        clock.beginTime = clock.convertTime(CACurrentMediaTime(), from: nil) - frozen
    }

    private var builtSize: CGSize = .zero
    /// Only rebuild when the size really changes: layout passes come in bursts, and each rebuild
    /// restarted the breathing.
    override func layout() {
        super.layout()
        if bounds.size != builtSize { rebuild() }
    }
    private var builtAppearance: NSAppearance.Name?
    /// The status bar refreshes its snapshots by reporting an appearance change that often isn't one.
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if effectiveAppearance.name != builtAppearance { rebuild() }
    }

    private func rebuild() {
        guard let c = config else { return }
        builtSize = bounds.size
        builtAppearance = effectiveAppearance.name
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        var color = NSColor.labelColor.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { color = NSColor.labelColor.cgColor }

        let groupWidth = Self.diameter * 3 + Self.spacing * 2
        let groupFrame = CGRect(x: (bounds.width - groupWidth) / 2, y: (bounds.height - Self.diameter) / 2,
                                width: groupWidth, height: Self.diameter)
        clock.speed = 1
        clock.timeOffset = 0
        clock.beginTime = 0
        clock.frame = bounds
        for l in [outro, breath] {
            l.removeAllAnimations()
            l.bounds = CGRect(origin: .zero, size: groupFrame.size)
            l.position = CGPoint(x: groupFrame.midX, y: groupFrame.midY)
        }
        breath.position = CGPoint(x: groupWidth / 2, y: Self.diameter / 2)

        let d = max(c.duration, 0.1)
        let endAnim = min(0.6, d * 0.15)
        let fillSpan = d - endAnim                       // dots fill during this part
        let elapsed = min(max(elapsedNow, 0), d)
        let begin = clock.convertTime(CACurrentMediaTime(), from: nil) - elapsed

        for (i, dot) in dots.enumerated() {
            dot.removeAllAnimations()
            dot.backgroundColor = color
            dot.frame = CGRect(x: CGFloat(i) * (Self.diameter + Self.spacing), y: 0,
                               width: Self.diameter, height: Self.diameter)
            let a = fillSpan * Double(i) / 3, b = fillSpan * Double(i + 1) / 3
            let lit = Float(min(max((elapsed - a) / (b - a), 0), 1))
            dot.opacity = Self.dim + (1 - Self.dim) * lit
            let fill = CAKeyframeAnimation(keyPath: "opacity")
            fill.values = [Self.dim, Self.dim, 1, 1]
            fill.keyTimes = [0, a / d, b / d, 1].map { NSNumber(value: $0) }
            fill.duration = d
            fill.beginTime = begin
            fill.fillMode = .both
            fill.isRemovedOnCompletion = false
            dot.add(fill, forKey: "fill")
        }

        let pulse = CABasicAnimation(keyPath: "transform.scale")
        pulse.fromValue = 1.0
        pulse.toValue = 1.15
        pulse.duration = Self.breathPeriod / 2
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        breath.add(pulse, forKey: "breath")

        let finish = CAKeyframeAnimation(keyPath: "transform.scale")
        finish.values = [1, 1, 1.3, 0]
        finish.keyTimes = [0, fillSpan / d, (fillSpan + endAnim * 0.4) / d, 1].map { NSNumber(value: $0) }
        finish.duration = d
        finish.beginTime = begin
        finish.fillMode = .both
        finish.isRemovedOnCompletion = false
        outro.add(finish, forKey: "outro")
        if isPaused { freezeClock() } // built at the current point, then held there
    }
}
