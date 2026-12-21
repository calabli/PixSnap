import AppKit
import PixSnapCore

/// The laundry basket at the bottom of the screen while the lines are out: rising and sinking,
/// catching the photos thrown into it, the panel of what's in it, and putting captures back.
@MainActor
final class BasketController {
    /// Captures went back into history: hang them up again. The one that came back, or nil for several.
    var onHangBack: ((HistoryEntry?) -> Void)?

    let view = BasketView(frame: .zero)
    private let screenFrame: CGRect
    private var panel: BasketPanel?
    /// The lines are out, so the basket may be too.
    private var isActive = false
    private var isShown = false
    /// Photos falling toward the basket right now; it stays out until they land.
    private var falling = 0
    /// Thrown while the lines were out, newest last, for ⌘Z.
    private var thrown: [HistoryEntry] = []

    var isPanelOpen: Bool { panel != nil }

    /// The whole window, which the photos fall through; the basket has been added to it.
    private var container: NSView? { view.superview }

    init(screenFrame: CGRect) {
        self.screenFrame = screenFrame
        view.isHidden = true
        view.onClick = { [weak self] in self?.togglePanel() }
    }

    /// The lines are about to come down.
    func reset() {
        thrown = []
        view.entries = HistoryLibrary.shared.basket()
    }

    /// The lines are out.
    func start() {
        isActive = true
        update()
    }

    /// The lines are going away.
    func stop() {
        isActive = false
        closePanel()
        setShown(false)
    }

    /// Out while there's something in it or a photo on its way down.
    private func update() {
        view.entries = HistoryLibrary.shared.basket()
        guard isActive else { return }
        setShown(!view.entries.isEmpty || falling > 0)
    }

    /// Bottom center of the screen, just above the Dock.
    private var restFrame: CGRect {
        let visible = NSScreen.screens.first { $0.frame == screenFrame }?.visibleFrame ?? screenFrame
        let size = BasketView.size
        return CGRect(x: (screenFrame.width - size.width) / 2, y: visible.minY - screenFrame.minY + 12, width: size.width, height: size.height)
    }

    /// Rises up from below the bottom of the screen on a spring, or sinks back down.
    private func setShown(_ shown: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        let rest = restFrame
        let depth = rest.maxY + 20
        view.frame = rest
        guard let layer = view.layer else { view.isHidden = !shown; return }
        // The offset rides on top of the basket's own transform, so it composes with its bounces.
        let current = (layer.presentation()?.value(forKeyPath: "transform.translation.y") as? CGFloat) ?? (shown ? -depth : 0)
        let slide = CABasicAnimation(keyPath: "transform.translation.y")
        slide.isAdditive = true
        if shown {
            view.isHidden = false
            layer.removeAnimation(forKey: "sink")
            let rise = Motion.spring("transform.translation.y", from: current == 0 ? -depth : current, to: 0, duration: 0.5, bounce: 0.25)
            rise.isAdditive = true
            layer.add(rise, forKey: "rise")
        } else {
            slide.fromValue = 0
            slide.toValue = -depth
            slide.duration = 0.25
            slide.timingFunction = CAMediaTimingFunction(name: .easeIn)
            slide.fillMode = .forwards
            slide.isRemovedOnCompletion = false
            Motion.run(on: layer, ["sink": slide]) { [weak self] in
                guard let self, !self.isShown else { return }
                self.view.isHidden = true
                layer.removeAnimation(forKey: "sink")
            }
        }
    }

    // MARK: Throwing in

    /// Where falling photos land, in window coordinates.
    private var mouth: CGPoint {
        let rest = restFrame
        return CGPoint(x: rest.minX + view.mouth.x, y: rest.minY + view.mouth.y)
    }

    /// Lets `photo`, loose and at `frame` in the window, fall into the basket; `entry` is thrown
    /// away when it lands.
    func receive(_ photo: CALayer, from frame: CGRect, entry: HistoryEntry, velocity: CGVector) {
        photo.position = CGPoint(x: frame.midX, y: frame.midY)
        container?.layer?.addSublayer(photo)
        falling += 1
        closePanel()
        update()

        let path = FallPath(from: photo.position, to: mouth, velocity: velocity,
                            angle: (photo.value(forKeyPath: "transform.rotation.z") as? CGFloat) ?? 0,
                            scale: (photo.value(forKeyPath: "transform.scale") as? CGFloat) ?? 1,
                            endScale: 44 / max(photo.bounds.width, photo.bounds.height, 1))
        let move = CAKeyframeAnimation(keyPath: "position")
        move.values = path.points.map { NSValue(point: $0) }
        let turn = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        turn.values = path.angles
        let shrink = CAKeyframeAnimation(keyPath: "transform.scale")
        shrink.values = path.scales
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 1, 0]
        fade.keyTimes = [0, 0.9, 1]
        let group = CAAnimationGroup()
        group.animations = [move, turn, shrink, fade]
        group.duration = Double(path.duration)

        photo.removeAllAnimations()
        Motion.immediately {
            photo.position = mouth
            photo.opacity = 0
        }
        Motion.run(on: photo, ["fall": group]) { [weak self] in
            photo.removeFromSuperlayer()
            self?.landed(entry)
        }
    }

    private func landed(_ entry: HistoryEntry) {
        falling -= 1
        HistoryLibrary.shared.throwIntoBasket([entry])
        thrown.append(entry)
        view.bounce()
        TrashSound.moveToTrash.play()
        update()
    }

    // MARK: Putting back

    /// ⌘Z: the last photo thrown goes back on its line.
    func hangBackLastThrown() {
        guard let entry = thrown.popLast() else { return }
        hangBack([entry])
    }

    private func hangBack(_ entries: [HistoryEntry]) {
        closePanel()
        HistoryLibrary.shared.restore(entries)
        thrown.removeAll { entry in entries.contains { $0.isSame(as: entry) } }
        onHangBack?(entries.count == 1 ? entries[0] : nil)
        update()
    }

    /// Deleted for good elsewhere: ⌘Z can't bring it back.
    func forget(_ entry: HistoryEntry) {
        thrown.removeAll { $0.isSame(as: entry) }
    }

    // MARK: What's in it

    /// Opens the basket without a click (`--clothesline --basket`).
    func openPanel() {
        if isActive, panel == nil { togglePanel() }
    }

    private func togglePanel() {
        if panel != nil { return closePanel() }
        let entries = HistoryLibrary.shared.basket()
        guard let container, !entries.isEmpty else { return }
        let panel = BasketPanel(entries: entries)
        panel.onRestore = { [weak self] entries in self?.hangBack(entries) }
        panel.onEmpty = { [weak self] in self?.empty() }
        panel.onDelete = { [weak self] entry in self?.delete(entry) }
        let rest = restFrame
        let x = min(max(rest.midX - panel.frame.width / 2, 12), container.bounds.width - panel.frame.width - 12)
        panel.setFrameOrigin(CGPoint(x: x, y: rest.maxY + 28))
        container.addSubview(panel)
        self.panel = panel
        panel.appear()
    }

    func closePanel() {
        panel?.disappear()
        panel = nil
    }

    /// One capture in the basket deleted for good; the basket opens again on the rest.
    private func delete(_ entry: HistoryEntry) {
        closePanel()
        TrashSound.emptyTrash.play()
        HistoryLibrary.shared.deletePermanently([entry.id])
        forget(entry)
        update()
        togglePanel()
    }

    /// The basket tips out, then the captures are deleted for good and it sinks away.
    private func empty() {
        closePanel()
        TrashSound.emptyTrash.play()
        view.tipOut { [weak self] in
            HistoryLibrary.shared.emptyBasket()
            self?.thrown = []
            self?.update()
        }
    }
}
