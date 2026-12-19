import AppKit

/// A photo peg: two long prongs held by a metal spring. The rope runs through the notch in its
/// upper part (the layer's anchor point, so it sits on the rope and turns around it) and the jaws
/// below pinch the photo. Plain ones are plastic; favorites get a sturdier wooden one.
final class ClipLayer: CALayer {
    /// How far the largest clip reaches above and below the rope.
    static let largestAboveRope: CGFloat = 9
    static let largestBelowRope: CGFloat = 19
    /// The notch the rope runs through, as a fraction of the height from the top.
    private static let notch: CGFloat = 0.32

    var isWooden = false {
        didSet { redraw() }
    }

    override init() {
        super.init()
        anchorPoint = CGPoint(x: 0.5, y: 1 - Self.notch)
        redraw()
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Parts the prongs a little (or, for wood, hardly at all).
    @MainActor
    func setAjar(_ ajar: Bool, barely: Bool = false) {
        let current = presentation()?.value(forKeyPath: "transform.rotation.z") as? CGFloat ?? 0
        let target: CGFloat = ajar ? (barely ? -0.05 : -0.2) : 0
        Motion.immediately { setValue(target, forKeyPath: "transform.rotation.z") }
        add(Motion.spring("transform.rotation.z", from: current, to: target, duration: 0.3, bounce: 0.4), forKey: "ajar")
    }

    private func redraw() {
        sublayers?.forEach { $0.removeFromSuperlayer() }
        let size = isWooden ? CGSize(width: 11, height: 28) : CGSize(width: 9, height: 26)
        bounds = CGRect(origin: .zero, size: size)
        let light = isWooden ? NSColor(srgbRed: 0.88, green: 0.72, blue: 0.50, alpha: 1) : NSColor(srgbRed: 0.98, green: 0.71, blue: 0.27, alpha: 1)
        let dark = isWooden ? NSColor(srgbRed: 0.68, green: 0.48, blue: 0.27, alpha: 1) : NSColor(srgbRed: 0.88, green: 0.54, blue: 0.10, alpha: 1)
        let edge = isWooden ? NSColor(srgbRed: 0.42, green: 0.28, blue: 0.14, alpha: 1) : NSColor(srgbRed: 0.70, green: 0.40, blue: 0.05, alpha: 1)

        // The two prongs, slightly tapered toward the jaws, rounded at the handle end.
        let w = size.width, h = size.height
        for (left, right) in [(CGFloat(0), w / 2), (w / 2, w)] {
            let prong = CAGradientLayer()
            prong.frame = CGRect(x: left, y: 0, width: right - left, height: h)
            prong.colors = left == 0 ? [light.cgColor, dark.cgColor] : [dark.cgColor, light.blended(withFraction: 0.3, of: dark)!.cgColor]
            prong.startPoint = CGPoint(x: 0, y: 0.5)
            prong.endPoint = CGPoint(x: 1, y: 0.5)
            let shape = CAShapeLayer()
            let path = CGMutablePath()
            let outer = left == 0 ? CGFloat(0) : right - left
            let inner = left == 0 ? right - left : 0
            path.move(to: CGPoint(x: inner, y: 0))
            path.addLine(to: CGPoint(x: outer + (left == 0 ? 1.2 : -1.2), y: 0))
            path.addLine(to: CGPoint(x: outer, y: h - 3))
            path.addQuadCurve(to: CGPoint(x: inner, y: h), control: CGPoint(x: outer, y: h))
            path.closeSubpath()
            shape.path = path
            prong.mask = shape
            addSublayer(prong)
        }
        // Outline and the seam between the prongs.
        let outline = CAShapeLayer()
        let path = CGMutablePath()
        path.addRoundedRect(in: CGRect(x: 0.4, y: 0.4, width: w - 0.8, height: h - 0.8), cornerWidth: 2.5, cornerHeight: 2.5)
        path.move(to: CGPoint(x: w / 2, y: 0.5))
        path.addLine(to: CGPoint(x: w / 2, y: h - 1))
        outline.path = path
        outline.fillColor = nil
        outline.strokeColor = edge.withAlphaComponent(0.7).cgColor
        outline.lineWidth = 0.7
        addSublayer(outline)
        if isWooden {
            let grain = CAShapeLayer()
            let lines = CGMutablePath()
            lines.move(to: CGPoint(x: 2.5, y: 2))
            lines.addQuadCurve(to: CGPoint(x: 2.3, y: h - 3), control: CGPoint(x: 3.6, y: h / 2))
            lines.move(to: CGPoint(x: w - 2.6, y: 3))
            lines.addQuadCurve(to: CGPoint(x: w - 2.4, y: h - 4), control: CGPoint(x: w - 3.5, y: h / 2))
            grain.path = lines
            grain.strokeColor = edge.withAlphaComponent(0.45).cgColor
            grain.lineWidth = 0.5
            grain.fillColor = nil
            addSublayer(grain)
        }
        // The notch the rope sits in: a small dark groove across, at the anchor.
        let groove = CALayer()
        groove.frame = CGRect(x: -0.5, y: h * (1 - Self.notch) - 1, width: w + 1, height: 2)
        groove.backgroundColor = edge.withAlphaComponent(0.55).cgColor
        groove.cornerRadius = 1
        addSublayer(groove)
        // The metal spring wrapped around both prongs, between the notch and the jaws.
        let spring = CAGradientLayer()
        spring.frame = CGRect(x: -1.5, y: h * 0.42 - 2, width: w + 3, height: 4)
        spring.colors = [NSColor(white: 0.95, alpha: 1).cgColor, NSColor(white: 0.45, alpha: 1).cgColor]
        spring.cornerRadius = 2
        spring.borderColor = NSColor(white: 0.3, alpha: 0.8).cgColor
        spring.borderWidth = 0.5
        addSublayer(spring)
        // A soft shadow onto the photo below.
        shadowColor = NSColor.black.cgColor
        shadowOpacity = 0.35
        shadowRadius = 1.5
        shadowOffset = CGSize(width: 0.5, height: -1)
    }
}
