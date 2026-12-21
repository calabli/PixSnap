import AppKit
import PixSnapCore

/// History as clotheslines: one rope per day, newest day on top, each capture clipped to the rope
/// like a photo, newest at the right. Photos sway gently, swing faster under the mouse, and drop in
/// with a bounce when the panel opens. Each photo keeps its capture's shape, and the fewer there are
/// on a line, the bigger they hang, up to the capture's own size. Clicking one hands it to `onPick`.
/// Favorites hang from wooden clips that hold tight: they can't be pulled off.
@MainActor
final class ClotheslineView: NSView {
    var onPick: ((HistoryEntry) -> Void)?
    /// A photo's clip was clicked: it should be let go, into the basket.
    var onClipClick: ((HistoryEntry) -> Void)?
    /// A photo was dragged far enough to take it to another app: the view to drag from, the
    /// picture's frame and look there, and the mouse event that started it.
    var onDragOut: ((HistoryEntry, NSView, CGRect, NSImage, NSEvent) -> Void)?
    /// Builds a photo's right-click menu.
    var menuForEntry: ((HistoryEntry) -> NSMenu?)?

    /// The photo under the mouse, if any.
    private(set) var hoveredEntry: HistoryEntry?

    /// The captures on the lines in reading order: top line first, left to right.
    var entries: [HistoryEntry] { photos.filter { !$0.isEmpty }.map(\.entry) }

    /// The most recently taken capture on the lines (the end of the top line, not of the last one).
    var newestEntry: HistoryEntry? { entries.max { $0.createdAt < $1.createdAt } }

    /// Ropes on screen at once; older ones are a scroll away.
    static let ropesOnScreen = 3
    /// A day whose photos wouldn't all hang at least this tall carries on to another rope.
    private static let splitHeight: CGFloat = 80
    /// Above the tallest photo on a line: the rope's distance from the top of its row, its dip,
    /// the gap between rope and photo, the swing room under the photo and the space before the
    /// next line.
    private static let rowOverhead: CGFloat = 24 + 22 + 8 + 12 + 16
    /// The tallest a photo hangs, even alone on a big screen.
    private static let largestPhoto: CGFloat = 420
    /// Photos are this much wider than their picture, for the swing.
    static let photoPadding: CGFloat = 16
    private static let topPadding: CGFloat = 6
    private static let bottomPadding: CGFloat = 16
    /// The ropes run from screen edge to screen edge, pegged just inside it.
    private static let ropeInset: CGFloat = 10
    private static let ropeSag: CGFloat = 22

    private let ropes = RopeView()
    private var photos: [HangingPhotoView] = []
    private let message = NSTextField(labelWithString: "")

    /// What will hang where: the photos on each line with their sizes, and the height it all takes.
    struct Plan {
        struct Line {
            let title: String
            let photos: [(entry: HistoryEntry, size: CGSize)]
            let height: CGFloat
        }

        let lines: [Line]
        let height: CGFloat

        /// Just room for the "nothing yet" message.
        static let empty = Plan(lines: [], height: 60)
    }

    /// Every day as ropes a `width` wide screen can hang, a day too full for one rope going on to
    /// the next, so nothing is left off.
    static func ropes(_ days: [HistoryGrouping.Day], width: CGFloat, availableHeight: CGFloat) -> [ClotheslineLayout.Rope] {
        let height = min(splitHeight, maxPhotoHeight(lines: ropesOnScreen, availableHeight: availableHeight))
        return ClotheslineLayout.ropes(days, ropeLength: width - ropeInset * 2, height: height, padding: photoPadding)
    }

    private static func maxPhotoHeight(lines: Int, availableHeight: CGFloat) -> CGFloat {
        let perLine = (availableHeight - topPadding - bottomPadding) / CGFloat(max(lines, 1)) - rowOverhead
        return min(largestPhoto, max(ClotheslineLayout.minimumRowHeight, perLine.rounded(.down)))
    }

    /// Fits `ropes` across a rope `width` wide, sharing `availableHeight` between the lines.
    static func plan(_ ropes: [ClotheslineLayout.Rope], width: CGFloat, availableHeight: CGFloat) -> Plan {
        guard !ropes.isEmpty else { return .empty }
        let ropeLength = width - ropeInset * 2
        let maxHeight = maxPhotoHeight(lines: ropes.count, availableHeight: availableHeight)
        let lines = ropes.map { rope in
            let sources = rope.entries.map(ClotheslineLayout.pointSize)
            let sizes = ClotheslineLayout.photoSizes(pointSizes: sources, ropeLength: ropeLength, maxHeight: maxHeight, padding: photoPadding)
            let photos = zip(rope.entries.suffix(sizes.count), sizes).map { (entry: $0, size: $1) }
            return Plan.Line(title: rope.continued ? "\(rope.title) · 更早" : rope.title, photos: photos,
                             height: (sizes.map(\.height).max() ?? 0) + rowOverhead)
        }
        return Plan(lines: lines, height: topPadding + lines.reduce(0) { $0 + $1.height } + bottomPadding)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        ropes.frame = bounds
        ropes.autoresizingMask = [.width, .height]
        addSubview(ropes)
        message.font = .systemFont(ofSize: 13)
        message.textColor = .white
        message.alignment = .center
        message.wantsLayer = true
        message.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor
        message.layer?.cornerRadius = 8
        addSubview(message)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Hangs what `plan` says; `emptyMessage` shows when there's nothing to hang. `image` supplies a
    /// picture sharp enough for a given longest side in pixels; `moving`, a recording's looping
    /// thumbnail.
    func show(_ plan: Plan, style: RopeStyle, image: (HistoryEntry, CGFloat) -> CGImage?,
              moving: (HistoryEntry) -> (frames: [CGImage], delay: Double)? = { _ in nil }, emptyMessage: String) {
        ropes.style = style
        photos.forEach { $0.removeFromSuperview() }
        photos = []
        hoveredEntry = nil
        ropes.lines = []
        subviews.filter { $0 is DayLabel }.forEach { $0.removeFromSuperview() }

        message.isHidden = !plan.lines.isEmpty
        message.stringValue = emptyMessage
        message.sizeToFit()
        let messageSize = CGSize(width: message.frame.width + 28, height: message.frame.height + 14)
        message.frame = CGRect(x: ((bounds.width - messageSize.width) / 2).rounded(), y: ((bounds.height - messageSize.height) / 2).rounded(),
                               width: messageSize.width, height: messageSize.height)
        guard !plan.lines.isEmpty else { return }

        let ropeStart = Self.ropeInset
        let ropeEnd = bounds.width - Self.ropeInset
        let ropeLength = ropeEnd - ropeStart
        var random = SeededRandom(seed: 7)
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2

        var rowTop = bounds.maxY - Self.topPadding
        for day in plan.lines {
            let ropeY = rowTop - 24
            rowTop -= day.height
            let line = RopeView.Line(from: CGPoint(x: ropeStart, y: ropeY), to: CGPoint(x: ropeEnd, y: ropeY), sag: Self.ropeSag)
            ropes.lines.append(line)

            // The day sits just above the rope, near its left end.
            let label = DayLabel(text: day.title)
            label.setFrameOrigin(CGPoint(x: 24, y: ropeY + RopeView.clearance(for: style) + 4))
            addSubview(label)

            // Spread evenly along the rope.
            let centers = ClotheslineLayout.centers(widths: day.photos.map { $0.size.width + Self.photoPadding }, length: ropeLength)
            for ((entry, size), center) in zip(day.photos, centers) {
                let clip = line.point(at: center / ropeLength)
                let tangent = line.tangent(at: center / ropeLength)
                let photo = HangingPhotoView(
                    entry: entry,
                    size: size,
                    thumbnail: image(entry, max(size.width, size.height) * scale),
                    moving: moving(entry),
                    isFavorite: entry.isFavorite,
                    tilt: CGFloat(random.next(in: -0.06...0.06)) * min(1, 100 / size.height),
                    period: random.next(in: 1.6...2.8),
                    slope: atan2(tangent.y, tangent.x),
                    ropeClearance: RopeView.clearance(for: style)
                )
                photo.setFrameOrigin(CGPoint(x: clip.x - photo.frame.width / 2, y: clip.y - photo.ropeHeight))
                photo.onPick = { [weak self] entry in self?.onPick?(entry) }
                photo.onClipClick = { [weak self] entry in self?.onClipClick?(entry) }
                photo.onDragOut = { [weak self] entry, view, frame, image, event in self?.onDragOut?(entry, view, frame, image, event) }
                photo.menuProvider = { [weak self] entry in self?.menuForEntry?(entry) }
                photo.onHover = { [weak self] entry, inside in
                    if inside {
                        self?.hoveredEntry = entry
                    } else if self?.hoveredEntry?.isSame(as: entry) == true {
                        self?.hoveredEntry = nil
                    }
                }
                addSubview(photo)
                photos.append(photo)
            }
        }
    }

    /// Where a photo's picture is on screen, for the preview to grow out of.
    func screenRect(of entry: HistoryEntry) -> CGRect? {
        guard let photo = photos.first(where: { $0.entry.isSame(as: entry) && !$0.isEmpty }), let window else { return nil }
        return window.convertToScreen(photo.convert(photo.pictureFrame, to: nil))
    }

    /// Opens the photo's clip and lets go of it. Returns the loose photo and its frame in window
    /// coordinates, to fall into the basket.
    func pullOff(_ entry: HistoryEntry) -> (layer: CALayer, frame: CGRect)? {
        guard let photo = photos.first(where: { $0.entry.isSame(as: entry) && !$0.isEmpty }) else { return nil }
        if hoveredEntry?.isSame(as: entry) == true { hoveredEntry = nil }
        return photo.pullOff()
    }

    // MARK: Favorites

    func isFavorite(_ entry: HistoryEntry) -> Bool {
        photos.first { $0.entry.isSame(as: entry) }?.isFavorite ?? false
    }

    /// Swaps the photo's clip, with a little pop.
    func setFavorite(_ isFavorite: Bool, for entry: HistoryEntry) {
        photos.first { $0.entry.isSame(as: entry) && !$0.isEmpty }?.setFavorite(isFavorite, animated: true)
    }

    /// A favorite was asked to go in the basket: it shakes its head, and a note under it says why.
    func refuseToLetGo(of entry: HistoryEntry) {
        guard let photo = photos.first(where: { $0.entry.isSame(as: entry) && !$0.isEmpty }) else { return }
        photo.shake()
        let frame = photo.convert(photo.pictureFrame, to: self)
        showNote("已收藏，木夹子夹得很牢 · 按 F 取消收藏", below: frame)
    }

    private var note: NSTextField?

    private func showNote(_ text: String, below frame: CGRect) {
        note?.removeFromSuperview()
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.wantsLayer = true
        label.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.7).cgColor
        label.layer?.cornerRadius = 9
        label.sizeToFit()
        let size = CGSize(width: label.frame.width + 20, height: 18)
        label.frame = CGRect(x: min(max(frame.midX - size.width / 2, 8), bounds.width - size.width - 8), y: max(frame.minY - size.height - 10, 2),
                             width: size.width, height: size.height)
        addSubview(label)
        note = label
        label.layer?.add(Motion.spring("transform.translation.y", from: 6, to: 0, duration: 0.35), forKey: "rise")
        label.alphaValue = 0
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; label.animator().alphaValue = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak label] in
            guard let label, self?.note === label else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; label.animator().alphaValue = 0 }, completionHandler: {
                MainActor.assumeIsolated { label.removeFromSuperview() }
            })
        }
    }

    /// Photos fall onto their ropes one after another; with `only`, just that one.
    func playDropAnimation(only entry: HistoryEntry? = nil) {
        for (index, photo) in photos.enumerated() where entry == nil || photo.entry.isSame(as: entry) {
            photo.drop(after: entry == nil ? Double(index) * 0.03 : 0)
        }
    }
}

/// "今天" just above the left end of a rope, on a dark pill so it reads over anything.
@MainActor
private final class DayLabel: NSView {
    init(text: String) {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = .white
        label.sizeToFit()
        super.init(frame: CGRect(x: 0, y: 0, width: label.frame.width + 16, height: label.frame.height + 6))
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
        layer?.cornerRadius = frame.height / 2
        label.setFrameOrigin(CGPoint(x: 8, y: 3))
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
