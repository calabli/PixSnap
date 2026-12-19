import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// How a photo let go of falls into the laundry basket: under gravity from where it is, with the
/// speed it has, curving over to the basket. Worked out step by step like a thrown object, so it
/// speeds up as it drops; it turns with its sideways speed and shrinks as it goes in over the rim.
/// y grows upward.
public struct FallPath: Sendable {
    /// Evenly spaced in time, from start to end.
    public let points: [CGPoint]
    public let angles: [CGFloat]
    public let scales: [CGFloat]
    public let duration: CGFloat

    private static let gravity: CGFloat = 3200
    private static let steps = 48

    /// `angle` and `scale` are the photo's as it's let go; it ends up `endScale` (or stays smaller).
    public init(from start: CGPoint, to end: CGPoint, velocity: CGVector, angle: CGFloat, scale: CGFloat, endScale: CGFloat) {
        let gravity = Self.gravity
        let vx = min(max(velocity.dx, -1600), 1600)
        var vy = min(max(velocity.dy, -1400), 900)
        let drop = start.y - end.y
        // Starting below the rim, it has to be tossed up and over.
        if drop < 0 { vy = max(vy, sqrt(2 * gravity * -drop) + 220) }
        let flight = min(max((vy + sqrt(vy * vy + 2 * gravity * drop)) / gravity, 0.38), 1.1)
        // The sideways pull that lands it in the basket despite its own sideways speed.
        let pull = 2 * (end.x - start.x - vx * flight) / (flight * flight)
        let smallest = min(scale, endScale)
        let spin = min(max(((end.x - start.x) / flight) * 0.0012 + (vx >= 0 ? 0.35 : -0.35), -1.4), 1.4)

        var points: [CGPoint] = [], angles: [CGFloat] = [], scales: [CGFloat] = []
        for step in 0...Self.steps {
            let u = CGFloat(step) / CGFloat(Self.steps), t = u * flight
            points.append(CGPoint(x: start.x + vx * t + pull * t * t / 2, y: start.y + vy * t - gravity * t * t / 2))
            angles.append(angle + spin * u)
            scales.append(scale - (scale - smallest) * u * u * u)
        }
        self.points = points
        self.angles = angles
        self.scales = scales
        duration = flight
    }
}
