import AppKit

/// The black notch shape with rounded bottom corners, and the hint shown while hovering.
@MainActor
final class NotchHandleView: NSView {
    var onMouseEntered: (() -> Void)?
    var onMouseExited: (() -> Void)?
    var onMouseDown: (() -> Void)?
    var onMouseDragged: (() -> Void)?
    var onMouseUp: (() -> Void)?

    var showsHint = false {
        didSet {
            NSAnimationContext.runAnimationGroup { $0.duration = 0.15; hint.animator().alphaValue = showsHint ? 1 : 0 }
            updateFill()
        }
    }

    /// Invisible until the mouse is over it. Not fully clear, or clicks would fall through to what's
    /// underneath and it couldn't be found.
    var hiddenUntilHover = false {
        didSet { updateFill() }
    }

    private func updateFill() {
        let hidden = hiddenUntilHover && !showsHint
        layer?.backgroundColor = NSColor.black.withAlphaComponent(hidden ? 0.01 : 1).cgColor
    }

    private let hint = NSTextField(labelWithString: "↓ 下拉看历史")

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner] // bottom corners
        layer?.cornerRadius = 10
        hint.font = .systemFont(ofSize: 11, weight: .medium)
        hint.textColor = NSColor(white: 1, alpha: 0.75)
        hint.alphaValue = 0
        hint.sizeToFit()
        hint.autoresizingMask = [.minXMargin, .maxXMargin, .maxYMargin]
        addSubview(hint)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layout() {
        super.layout()
        hint.setFrameOrigin(CGPoint(x: ((bounds.width - hint.frame.width) / 2).rounded(), y: 3))
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        hint.setFrameOrigin(CGPoint(x: ((bounds.width - hint.frame.width) / 2).rounded(), y: 3))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { onMouseEntered?() }
    override func mouseExited(with event: NSEvent) { onMouseExited?() }
    override func mouseDown(with event: NSEvent) { onMouseDown?() }
    override func mouseDragged(with event: NSEvent) { onMouseDragged?() }
    override func mouseUp(with event: NSEvent) { onMouseUp?() }
}
