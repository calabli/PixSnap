import AppKit
import PixSnapCore

/// One capture hanging on the line, held the way a real photo peg holds one: the rope runs through
/// the upper part of the clip, the clip's jaws pinch the photo's top edge, and a small gap separates
/// rope and photo. Narrow photos hang from one clip in the middle and swing around it; wide ones
/// from two clips near their corners, following the rope's slope and barely moving.
///
/// A short drag tugs the photo and it springs back; a longer one takes a copy of it to another app
/// (`onDragOut`). Clicking a clip opens it (it parts a little under the mouse): with two clips, that
/// side drops and the photo swings from the other; with the last one, the photo is let go
/// (`onClipClick`) and falls. Opened clips stay on the rope.
@MainActor
final class HangingPhotoView: NSView {
    var onPick: ((HistoryEntry) -> Void)?
    var onHover: ((HistoryEntry, Bool) -> Void)?
    /// The last clip holding the photo was clicked (or any clip of a favorite).
    var onClipClick: ((HistoryEntry) -> Void)?
    var onDragOut: ((HistoryEntry, NSView, CGRect, NSImage, NSEvent) -> Void)?
    var menuProvider: ((HistoryEntry) -> NSMenu?)?

    /// Drag this far and the photo goes along to other apps, instead of just being tugged.
    private static let dragOutDistance: CGFloat = 30
    /// Photos wider than this, and not taller than wide, get a clip at each top corner; portrait
    /// ones hang from one in the middle.
    private static let twoClipWidth: CGFloat = 130
    /// Room above the rope for the clips' handles.
    private static let headroom = ClipLayer.largestAboveRope + 2
    /// Below the photo, for its shadow and swing.
    private static let footroom: CGFloat = 12

    let entry: HistoryEntry
    /// Only empty clips are left on the line.
    private(set) var isEmpty = false
    /// Hangs from wooden clips that won't let go.
    private(set) var isFavorite: Bool

    /// From the bottom of this view up to where the rope passes, for placing it on the line.
    let ropeHeight: CGFloat

    /// Everything that hangs: the photo, and the clips holding it. Its anchor is on the rope, so it
    /// swings, tilts and drops as one piece.
    private let hanger = CALayer()
    private let photo: CALayer
    private var clips: [ClipLayer] = []
    private let thumbnail: CGImage?
    private let size: CGSize
    /// Rope to photo top edge.
    private let gap: CGFloat
    /// Where the hanger hangs from, in this view: the rope's middle, or the remaining clip once
    /// one of two has opened.
    private var anchorRest: CGPoint
    /// The rope's angle here; clips left on the rope sit along it.
    private let slope: CGFloat
    /// The resting angle: the rope's slope plus a little randomness (for one clip).
    private var restAngle: CGFloat
    private let period: Double

    private enum Drag {
        case none
        /// Pressed on the photo; `moved` once it has gone further than a click.
        case pressed(start: CGPoint, moved: Bool)
        /// Pressed on a clip.
        case clip(ClipLayer)
    }

    private var drag = Drag.none
    private var hoveredClip: ClipLayer?
    private var photoTip = ""

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    /// `slope` is the rope's angle where the photo hangs; `ropeClearance` how far the rope reaches
    /// below its center line, so the photo hangs clear of it.
    init(entry: HistoryEntry, size: CGSize, thumbnail: CGImage?, moving: (frames: [CGImage], delay: Double)? = nil,
         isFavorite: Bool, tilt: CGFloat, period: Double, slope: CGFloat, ropeClearance: CGFloat) {
        self.entry = entry
        self.isFavorite = isFavorite
        self.period = period
        self.thumbnail = thumbnail
        self.size = size
        gap = ropeClearance + 4
        let twoClips = size.width > Self.twoClipWidth && size.width >= size.height * 0.85
        // Two clips hold it level along the rope; one lets it hang at its own small angle.
        self.slope = slope
        restAngle = slope + (twoClips ? tilt * 0.15 : tilt)
        let frame = CGRect(x: 0, y: 0, width: size.width + ClotheslineView.photoPadding,
                           height: Self.headroom + gap + size.height + Self.footroom)
        ropeHeight = frame.height - Self.headroom
        anchorRest = CGPoint(x: frame.midX, y: ropeHeight)
        photo = PhotoPrint.layer(size: size, picture: thumbnail)
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false

        hanger.bounds = CGRect(x: 0, y: 0, width: size.width, height: gap + size.height)
        hanger.anchorPoint = CGPoint(x: 0.5, y: 1)
        hanger.position = anchorRest
        hanger.transform = CATransform3DMakeRotation(restAngle, 0, 0, 1)
        photo.position = CGPoint(x: size.width / 2, y: size.height / 2)
        hanger.addSublayer(photo)
        if let duration = entry.recordingDuration {
            PhotoPrint.play(moving, on: photo)
            photo.addSublayer(PhotoPrint.recordingBadge(duration: duration, in: photo.bounds))
        }

        // Clips sit on the hanger's top edge, which is the rope.
        let inset = min(max(size.width * 0.12, 14), 40)
        let xs = twoClips ? [inset, size.width - inset] : [size.width / 2]
        for x in xs {
            let clip = ClipLayer()
            clip.isWooden = isFavorite
            clip.position = CGPoint(x: x, y: gap + size.height)
            clip.zPosition = 1
            hanger.addSublayer(clip)
            clips.append(clip)
        }

        layer?.addSublayer(hanger)
        sway(fast: false)

        var tip = Self.dateFormatter.string(from: entry.createdAt)
        if let app = entry.sourceAppName { tip += " · \(app)" }
        photoTip = "\(tip)\n点一下浮动到屏幕上，按空格预览\n点夹子或按 Delete 扔进洗衣篮，按 F 收藏"
        toolTip = photoTip
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: Motion

    private func sway(fast: Bool) {
        guard !isEmpty else { return }
        // Held at two corners it hardly moves; big photos swing through a smaller angle so their
        // bottom edge travels about as far as a small one's.
        let held: CGFloat = clips.count > 1 ? 0.15 : 1
        let damping = min(1, 100 / max(size.height, 1))
        let swing: CGFloat = (fast ? 0.07 : 0.025) * damping * held
        let animation = CABasicAnimation(keyPath: "transform.rotation.z")
        animation.fromValue = restAngle - swing
        animation.toValue = restAngle + swing
        animation.duration = fast ? 0.28 : period
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        hanger.add(animation, forKey: "sway")
    }

    func drop(after delay: Double) {
        let drop = CASpringAnimation(keyPath: "position.y")
        drop.fromValue = hanger.position.y + 44
        drop.toValue = hanger.position.y
        drop.damping = 9
        drop.stiffness = 240
        drop.duration = drop.settlingDuration
        drop.beginTime = CACurrentMediaTime() + delay
        drop.fillMode = .backwards
        hanger.add(drop, forKey: "drop")
    }

    func setFavorite(_ favorite: Bool, animated: Bool) {
        guard favorite != isFavorite else { return }
        isFavorite = favorite
        for clip in clips {
            clip.isWooden = favorite
            if animated { clip.add(Motion.spring("transform.scale", from: 1.5, to: 1, duration: 0.4, bounce: 0.5), forKey: "pop") }
        }
        guard animated else { return }
        // The photo gives a little nod.
        let nod = Motion.spring("transform.rotation.z", from: favorite ? 0.08 : -0.05, to: 0, duration: 0.6, bounce: 0.5)
        nod.isAdditive = true
        hanger.add(nod, forKey: "nod")
    }

    /// A quick side-to-side "no", like a password field that didn't take.
    func shake() {
        let shake = CAKeyframeAnimation(keyPath: "position.x")
        shake.values = [0, -8, 7, -5, 3, -1, 0]
        shake.keyTimes = [0, 0.15, 0.32, 0.5, 0.68, 0.85, 1]
        shake.duration = 0.45
        shake.isAdditive = true
        hanger.add(shake, forKey: "shake")
    }

    /// The photo's frame in this view, ignoring any tilt.
    var pictureFrame: CGRect {
        let center = hanger.convert(photo.position, to: layer)
        return CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    }

    // MARK: Coming off the line

    /// Opens one of two clips: that side drops, and the photo swings down to hang from the other,
    /// its weight settling straight below it.
    private func open(_ clip: ClipLayer) {
        guard let remaining = clips.first(where: { $0 !== clip }) else { return }
        leaveOnRope(clip)
        clips.removeAll { $0 === clip }

        // Re-hang from the remaining clip without moving anything on screen.
        let current = hanger.presentation()?.value(forKeyPath: "transform.rotation.z") as? CGFloat ?? restAngle
        let pivotInHanger = remaining.position
        Motion.immediately {
            hanger.removeAllAnimations()
            hanger.transform = CATransform3DMakeRotation(current, 0, 0, 1)
        }
        let pivot = hanger.convert(pivotInHanger, to: layer)
        Motion.immediately {
            hanger.anchorPoint = CGPoint(x: pivotInHanger.x / hanger.bounds.width, y: 1)
            hanger.position = pivot
        }
        anchorRest = pivot
        // Hanging from a corner, the photo turns until its center is under the clip.
        let reach = size.width / 2 - pivotInHanger.x
        let swing = -atan2(reach, gap + size.height / 2)
        restAngle = swing
        Motion.immediately { hanger.setValue(swing, forKeyPath: "transform.rotation.z") }
        hanger.add(Motion.spring("transform.rotation.z", from: current, to: swing, duration: 0.9, bounce: 0.35), forKey: "swingDown")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in self?.sway(fast: false) }
        window?.invalidateCursorRects(for: self)
    }

    /// A clip that let go stays on the rope where it was, flicking up as the weight comes off.
    private func leaveOnRope(_ clip: ClipLayer) {
        let onRope = hanger.convert(clip.position, to: layer)
        Motion.immediately {
            clip.removeFromSuperlayer()
            clip.removeAllAnimations()
            clip.transform = CATransform3DMakeRotation(slope, 0, 0, 1)
            clip.position = onRope
            layer?.addSublayer(clip)
        }
        clip.add(Motion.spring("transform.rotation.z", from: slope + 0.55, to: slope, duration: 0.5, bounce: 0.55), forKey: "snap")
        if hoveredClip === clip { hoveredClip = nil }
    }

    /// Lets go of the photo: the clips stay on the rope and the hanging photo disappears. Returns a
    /// loose copy, turned the way the photo was, and where it was, in window coordinates.
    func pullOff() -> (layer: CALayer, frame: CGRect) {
        let presented = hanger.presentation() ?? hanger
        let center = presented.convert(photo.position, to: layer)
        let angle = presented.value(forKeyPath: "transform.rotation.z") as? CGFloat ?? restAngle
        let frame = convert(CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height), to: nil)
        let loose = PhotoPrint.layer(size: size, picture: thumbnail)
        loose.transform = CATransform3DMakeRotation(angle, 0, 0, 1)

        isEmpty = true
        hoveredClip = nil
        toolTip = nil
        window?.invalidateCursorRects(for: self)
        clips.forEach(leaveOnRope)
        clips = []
        Motion.immediately {
            hanger.removeAllAnimations()
            hanger.isHidden = true
        }
        return (loose, frame)
    }

    // MARK: Mouse

    /// Where a click opens a clip: a little larger than the clip, for an easy target.
    private func target(of clip: ClipLayer) -> CGRect {
        let center = hanger.convert(clip.position, to: layer)
        return CGRect(x: center.x - 13, y: center.y - ClipLayer.largestBelowRope - 2, width: 26,
                      height: ClipLayer.largestBelowRope + ClipLayer.largestAboveRope + 4)
    }

    private func clip(at point: CGPoint) -> ClipLayer? {
        clips.first { target(of: $0).contains(point) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    override func resetCursorRects() {
        for clip in clips where !isEmpty { addCursorRect(target(of: clip), cursor: .pointingHand) }
    }

    override func mouseMoved(with event: NSEvent) {
        setHoveredClip(isEmpty ? nil : clip(at: convert(event.locationInWindow, from: nil)))
    }

    /// Under the mouse, a clip parts a little, inviting a click.
    private func setHoveredClip(_ clip: ClipLayer?) {
        guard clip !== hoveredClip else { return }
        hoveredClip?.setAjar(false)
        hoveredClip = clip
        clip?.setAjar(true, barely: isFavorite)
        toolTip = clip == nil ? photoTip : (isFavorite ? "已收藏，木夹子打不开" : "点夹子松开，扔进洗衣篮")
    }

    override func mouseEntered(with event: NSEvent) {
        guard !isEmpty else { return }
        sway(fast: true)
        onHover?(entry, true)
    }

    override func mouseExited(with event: NSEvent) {
        setHoveredClip(nil)
        guard !isEmpty else { return }
        sway(fast: false)
        onHover?(entry, false)
    }

    override func mouseDown(with event: NSEvent) {
        guard !isEmpty else { return }
        if let clip = clip(at: convert(event.locationInWindow, from: nil)) {
            drag = .clip(clip)
            // Pinched.
            clip.add(Motion.spring("transform.scale", from: 0.85, to: 1, duration: 0.3, bounce: 0.3), forKey: "pinch")
        } else {
            drag = .pressed(start: event.locationInWindow, moved: false)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        isEmpty ? nil : menuProvider?(entry)
    }

    override func mouseDragged(with event: NSEvent) {
        guard case .pressed(let start, let moved) = drag else { return }
        let point = event.locationInWindow
        let dx = point.x - start.x, dy = point.y - start.y
        guard moved || hypot(dx, dy) >= 4 else { return }
        drag = .pressed(start: start, moved: true)
        if hypot(dx, dy) >= Self.dragOutDistance, let thumbnail {
            drag = .none
            springBack()
            onDragOut?(entry, self, pictureFrame, NSImage(cgImage: thumbnail, size: size), event)
            return
        }
        // Tugging stretches the photo a little, more and more stiffly; wooden clips give less.
        let give: CGFloat = isFavorite ? 0.5 : 1
        let rest = anchorRest
        Motion.immediately {
            hanger.position = CGPoint(x: rest.x + Self.rubberBand(dx, limit: 14 * give),
                                      y: rest.y + Self.rubberBand(min(dy, 0), limit: 40 * give))
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { drag = .none }
        switch drag {
        case .none:
            return
        case .clip(let clip):
            guard target(of: clip).contains(convert(event.locationInWindow, from: nil)) else { return }
            // A favorite's clips don't open; the last clip lets the photo go.
            if isFavorite || clips.count == 1 { onClipClick?(entry) } else { open(clip) }
        case .pressed(_, let moved):
            if moved { springBack() } else { onPick?(entry) }
        }
    }

    /// Not pulled hard enough: the clip snaps the photo back up.
    private func springBack() {
        let rest = anchorRest
        let back = Motion.spring("position", from: NSValue(point: hanger.position), to: NSValue(point: rest), duration: 0.45, bounce: 0.35)
        Motion.immediately { hanger.position = rest }
        hanger.add(back, forKey: "springBack")
    }

    /// The system's scroll-bounce curve: moves freely at first, then less and less toward `limit`.
    private static func rubberBand(_ offset: CGFloat, limit: CGFloat) -> CGFloat {
        let stretched = limit * (1 - 1 / (abs(offset) * 0.55 / limit + 1))
        return offset < 0 ? -stretched : stretched
    }
}
