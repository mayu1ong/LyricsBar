import Foundation

/// Layout of the compact ⏮ ⏯ ⏭ controls shown in the status bar while hovering, and click hit-testing.
/// Clicks on the status item land on the button itself, so the target is worked out from the x position.
public struct HoverControls: Sendable {
    public enum Button: Sendable, Equatable { case previous, playPause, next }

    public static let spacing: Double = 36   // centre-to-centre
    public static let hitRadius: Double = 16

    public let textOriginX: Double
    public let textWidth: Double

    public init(textOriginX: Double, textWidth: Double) {
        self.textOriginX = textOriginX
        self.textWidth = textWidth
    }

    public var centerX: Double { textOriginX + textWidth / 2 }

    public func button(atX x: Double) -> Button? {
        let pairs: [(Button, Double)] = [(.previous, centerX - Self.spacing), (.playPause, centerX), (.next, centerX + Self.spacing)]
        return pairs.first { abs(x - $0.1) <= Self.hitRadius }?.0
    }
}
