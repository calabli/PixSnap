import AppKit

/// How a capture looks as a photo: a white-bordered print with a soft shadow, a recording's playing
/// and marked with its length. The hanging photo and the loose one that falls share it.
@MainActor
enum PhotoPrint {
    /// A print of `size`.
    static func layer(size: CGSize, picture thumbnail: CGImage?) -> CALayer {
        let layer = CALayer()
        layer.bounds = CGRect(origin: .zero, size: size)
        layer.backgroundColor = NSColor(white: 0.97, alpha: 1).cgColor
        layer.cornerRadius = 2
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = 0.4
        layer.shadowRadius = 4
        layer.shadowOffset = CGSize(width: 0, height: -3)
        layer.shadowPath = CGPath(rect: layer.bounds, transform: nil)

        let picture = CALayer()
        picture.frame = layer.bounds.insetBy(dx: 3, dy: 3)
        picture.contents = thumbnail
        picture.contentsGravity = .resizeAspectFill
        picture.masksToBounds = true
        picture.backgroundColor = NSColor(white: 0.85, alpha: 1).cgColor
        layer.addSublayer(picture)
        return layer
    }

    /// A recording's thumbnail loops on its print, frame by frame.
    static func play(_ moving: (frames: [CGImage], delay: Double)?, on print: CALayer) {
        guard let moving, let picture = print.sublayers?.first else { return }
        let loop = CAKeyframeAnimation(keyPath: "contents")
        loop.values = moving.frames
        loop.calculationMode = .discrete
        loop.duration = Double(moving.frames.count) * moving.delay
        loop.repeatCount = .infinity
        picture.add(loop, forKey: "loop")
    }

    /// "▶ 0:12" in the photo's bottom-left corner, so a recording reads as one.
    static func recordingBadge(duration: Double, in bounds: CGRect) -> CALayer {
        let seconds = Int(duration.rounded())
        let text = CATextLayer()
        text.string = String(format: "▶ %d:%02d", seconds / 60, seconds % 60)
        text.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        text.fontSize = 10
        text.foregroundColor = NSColor.white.cgColor
        text.alignmentMode = .center
        text.contentsScale = 2
        let width: CGFloat = 46, height: CGFloat = 16
        let badge = CALayer()
        badge.frame = CGRect(x: 6, y: 6, width: width, height: height)
        badge.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor
        badge.cornerRadius = height / 2
        text.frame = CGRect(x: 0, y: 1.5, width: width, height: height - 2)
        badge.addSublayer(text)
        return badge
    }
}
