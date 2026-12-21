import AppKit
import PixSnapCore

/// The pull-down handle: a black shape exactly over the camera notch (or a small bar at the top center
/// of screens without one), so it reads as the notch itself. Hover: it grows a little and hints.
/// Press and pull down: the clotheslines slide down from the top of the screen with the mouse; let go
/// past the threshold, or just click, and they settle. There's no panel behind them — only ropes
/// across the whole screen and the captures hanging from them. Esc, a click elsewhere (it passes
/// through to what's underneath) or a click on the handle puts them away. Space previews the photo
/// under the mouse in a large view; ← → step through the photos, Return floats the one shown.
///
/// Deleting works like a real line: click a photo's clip and it opens, letting the photo fall into
/// the laundry basket at the bottom of the screen (Delete does the same for the photo under the
/// mouse or in the preview). The basket keeps captures for a while; click it to hang them
/// back, or empty it. ⌘Z hangs the last one thrown back up. F (or the right-click menu) makes a
/// photo a favorite: it gets a wooden clip that won't let go, so favorites can't be thrown away.
/// While the lines are out the window covers the whole screen, transparent except for what's drawn,
/// so photos can fall all the way.
///
/// This is the window: the handle, opening and closing, keys, and what can be done with a photo.
/// The lines themselves are `LinesController`'s, the basket `BasketController`'s.
@MainActor
final class NotchWindow: NSPanel {
    var onPick: ((HistoryEntry) -> Void)?
    var onTranslate: ((HistoryEntry) -> Void)?
    /// Supplies the days to hang each time the lines are about to come down.
    var loadDays: ((String) -> LinesController.Lines)? {
        get { lines.loadDays }
        set { lines.loadDays = newValue }
    }
    /// The handle stays invisible until the mouse is over it.
    var hidesHandle: Bool {
        get { handle.hiddenUntilHover }
        set { handle.hiddenUntilHover = newValue }
    }

    let screenFrame: CGRect
    private let collapsedFrame: CGRect
    private let hoverFrame: CGRect

    private let content = PassthroughContentView()
    private let handle = NotchHandleView()
    private let lines: LinesController
    private let basket: BasketController
    private var clothesline: ClotheslineView { lines.clothesline }

    private enum Phase {
        case collapsed, hovering
        /// Pulling down from the handle; `startY` is the mouse's screen y at the press.
        case pulling(startY: CGFloat, distance: CGFloat)
        case open
        case closing
    }

    private var phase = Phase.collapsed
    private var outsideClickMonitor: Any?
    private lazy var preview: PhotoPreviewWindow = {
        let preview = PhotoPreviewWindow(screenFrame: screenFrame, level: NSWindow.Level(rawValue: level.rawValue + 1),
                                         hint: PhotoPreviewWindow.clotheslineHint)
        preview.onPick = { [weak self] entry in self?.pick(entry) }
        preview.onClose = { [weak self] in self?.preview.dismiss() }
        preview.onDragOut = { [weak self] entry, view, frame, image, event in self?.dragOut(entry, from: view, frame: frame, image: image, event: event) }
        return preview
    }()

    /// Let go after pulling this far and the lines stay down.
    private static let openDistance: CGFloat = 90

    init(handle handleRect: CGRect, screenFrame: CGRect, menuBarHeight: CGFloat) {
        self.screenFrame = screenFrame
        collapsedFrame = handleRect
        hoverFrame = NotchGeometry.hoverRect(for: handleRect)
        lines = LinesController(screenFrame: screenFrame, below: max(handleRect.height, menuBarHeight))
        basket = BasketController(screenFrame: screenFrame)

        super.init(contentRect: handleRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Above the menu bar, below menus and the selection overlay.
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        handle.frame = content.bounds
        handle.autoresizingMask = [.width, .height]
        handle.onMouseEntered = { [weak self] in self?.mouseEnteredHandle() }
        handle.onMouseExited = { [weak self] in self?.mouseExitedHandle() }
        handle.onMouseDown = { [weak self] in self?.pressed() }
        handle.onMouseDragged = { [weak self] in self?.dragged() }
        handle.onMouseUp = { [weak self] in self?.released() }

        clothesline.onPick = { [weak self] entry in self?.pick(entry) }
        clothesline.onClipClick = { [weak self] entry in self?.release(entry) }
        clothesline.menuForEntry = { [weak self] entry in self?.menu(for: entry) }
        clothesline.onDragOut = { [weak self] entry, view, frame, image, event in self?.dragOut(entry, from: view, frame: frame, image: image, event: event) }
        lines.search.onLeave = { [weak self] in self?.makeFirstResponder(nil) }
        basket.onHangBack = { [weak self] entry in self?.lines.reload(dropping: entry) }

        content.wantsLayer = true
        for view in [clothesline, basket.view, lines.search, lines.pager, handle] { content.addSubview(view) }
        contentView = content
    }

    override var canBecomeKey: Bool { true }

    /// The photo keys and menus act on: the one in the preview, or under the mouse.
    private var currentEntry: HistoryEntry? { preview.entry ?? clothesline.hoveredEntry }

    override func cancelOperation(_ sender: Any?) {
        if basket.isPanelOpen {
            basket.closePanel()
        } else if preview.entry != nil {
            preview.dismiss()
        } else {
            collapse()
        }
    }

    override func keyDown(with event: NSEvent) {
        guard case .open = phase else { return super.keyDown(with: event) }
        if event.modifierFlags.contains(.command) {
            if event.charactersIgnoringModifiers == "f" {
                lines.search.focus()
            } else if event.charactersIgnoringModifiers == "c", let entry = currentEntry {
                copyText(of: entry)
            } else if event.charactersIgnoringModifiers == "z" {
                basket.hangBackLastThrown()
            } else if event.keyCode == 51, event.modifierFlags.contains(.option), let entry = currentEntry {
                // ⌥⌘⌫, like the Finder's "delete immediately".
                deleteForGood(entry)
            } else {
                super.keyDown(with: event)
            }
            return
        }
        switch event.keyCode {
        case 51, 117: // Delete, Forward Delete
            throwAwayFromKeyboard()
        case 11: // B
            if let entry = currentEntry { bigBang(entry) }
        case 17: // T
            if let entry = currentEntry { translate(entry) }
        case 3: // F
            if let entry = currentEntry { toggleFavorite(entry) }
        case 49: // space
            if preview.entry != nil {
                preview.dismiss()
            } else if let entry = clothesline.hoveredEntry ?? clothesline.newestEntry {
                preview.show(entry, from: clothesline.screenRect(of: entry))
            }
        case 123, 124: // ← →
            stepPreview(by: event.keyCode == 123 ? -1 : 1)
        case 125, 121: // ↓, Page Down: older ropes
            if preview.entry == nil { lines.page(by: 1) }
        case 126, 116: // ↑, Page Up: newer
            if preview.entry == nil { lines.page(by: -1) }
        case 36, 76: // Return, Enter
            if let entry = preview.entry { pick(entry) }
        default:
            super.keyDown(with: event)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard case .open = phase, preview.entry == nil, !basket.isPanelOpen else { return super.scrollWheel(with: event) }
        lines.scroll(with: event)
    }

    /// Shows the previous or next photo on the lines, in reading order.
    private func stepPreview(by offset: Int) {
        let entries = clothesline.entries
        guard let current = preview.entry, let index = entries.firstIndex(where: current.isSame) else { return }
        let next = min(max(index + offset, 0), entries.count - 1)
        guard next != index else { return }
        preview.show(entries[next], from: clothesline.screenRect(of: entries[next]), direction: offset)
    }

    /// Whether the lines are out (or coming down).
    var isOpen: Bool {
        switch phase {
        case .open, .pulling: true
        default: false
        }
    }

    // MARK: Opening without the mouse

    /// Brings the lines down without a gesture (menu bar item).
    func openNow() {
        guard case .collapsed = phase else { return }
        if !isVisible { orderFrontRegardless() }
        prepare()
        open()
    }

    /// Runs `action` once the lines have settled, if they're still out.
    private func afterSettling(_ delay: TimeInterval = 0.8, _ action: @escaping @MainActor (NotchWindow) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, case .open = phase else { return }
            action(self)
        }
    }

    /// Previews the newest photo (`--clothesline --preview`).
    func previewNewest() {
        afterSettling { window in
            guard let entry = window.clothesline.newestEntry else { return }
            window.preview.show(entry, from: window.clothesline.screenRect(of: entry))
        }
    }

    /// Throws the newest photo away (`--clothesline --throw`).
    func throwNewest() {
        afterSettling(1) { window in
            if let entry = window.clothesline.newestEntry { window.release(entry) }
        }
    }

    /// Opens the basket (`--clothesline --basket`).
    func openBasket() { basket.openPanel() }

    /// Goes to older ropes (`--clothesline --older <n>`).
    func pageNow(by step: Int) { afterSettling { $0.lines.page(by: step) } }

    /// Searches (`--clothesline --search <text>`).
    func searchNow(_ text: String) { afterSettling { $0.lines.search(for: text) } }

    // MARK: Gestures

    private func mouseEnteredHandle() {
        guard case .collapsed = phase else { return }
        phase = .hovering
        handle.showsHint = true
        animate(to: hoverFrame, duration: 0.18)
    }

    private func mouseExitedHandle() {
        guard case .hovering = phase else { return }
        phase = .collapsed
        handle.showsHint = false
        animate(to: collapsedFrame, duration: 0.2)
    }

    private func pressed() {
        switch phase {
        case .collapsed, .hovering:
            prepare()
            phase = .pulling(startY: NSEvent.mouseLocation.y, distance: 0)
            handle.showsHint = false
            lines.pull(to: 0)
        case .open:
            // A click on the handle puts the lines away (on release).
            break
        default:
            break
        }
    }

    private func dragged() {
        guard case .pulling(let startY, _) = phase else { return }
        let distance = startY - NSEvent.mouseLocation.y
        phase = .pulling(startY: startY, distance: distance)
        lines.pull(to: distance)
    }

    private func released() {
        switch phase {
        case .pulling(_, let distance):
            // A plain click opens too; a short pull springs back up.
            if distance >= Self.openDistance || distance < 4 { open() } else { collapse() }
        case .open:
            collapse()
        default:
            break
        }
    }

    // MARK: Opening and closing

    /// Switches the window to cover the screen, with the handle kept where it is, and loads the lines.
    private func prepare() {
        let handleOnScreen = frame
        setFrame(screenFrame, display: false)
        handle.autoresizingMask = []
        handle.frame = handleOnScreen.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
        lines.prepare()
        basket.reset()
    }

    private func open() {
        phase = .open
        lines.comeDown()
        makeKey()
        startWatchingOutsideClicks()
        basket.start()
    }

    func collapse() {
        switch phase {
        case .collapsed, .closing: return
        case .hovering:
            phase = .collapsed
            handle.showsHint = false
            animate(to: collapsedFrame, duration: 0.2)
            return
        default:
            break
        }
        phase = .closing
        // A preview being dragged from stays until its drag is over (it's hidden meanwhile).
        if !preview.isDraggingOut { preview.dismiss(animated: false) }
        basket.stop()
        stopWatchingOutsideClicks()
        handle.showsHint = false
        lines.goAway { [weak self] in self?.finishCollapsing() }
    }

    /// Back to just the handle.
    private func finishCollapsing() {
        guard case .closing = phase else { return }
        phase = .collapsed
        setFrame(collapsedFrame, display: true)
        handle.frame = content.bounds
        handle.autoresizingMask = [.width, .height]
        hideIfTemporary()
    }

    /// Only here to show the lines: with the pull-down turned off there's no handle to leave on screen.
    var isTemporary = false
    /// A drag's source view has to stay on screen until it's over.
    private var isDraggingOut = false

    private func hideIfTemporary() {
        if isTemporary, !isDraggingOut, case .collapsed = phase { orderOut(nil) }
    }

    /// Takes the window away for good, with everything it opened.
    func tearDown() {
        stopWatchingOutsideClicks()
        lines.cancel()
        preview.dismiss(animated: false)
        orderOut(nil)
    }

    private func animate(to frame: CGRect, duration: TimeInterval) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().setFrame(frame, display: true)
        }
    }

    /// Clicks in other apps (including on empty space between the lines, which passes through)
    /// put the lines away. Mouse-click monitors need no special permission.
    private func startWatchingOutsideClicks() {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.collapse() }
        }
    }

    private func stopWatchingOutsideClicks() {
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        outsideClickMonitor = nil
    }

    // MARK: Dragging out

    /// Takes a copy of the capture to another app. The lines go up as it leaves, so the whole
    /// screen is there to drop onto; if nothing takes it, they come back down.
    ///
    /// The window's `ignoresMouseEvents` is never touched: setting it back to false makes AppKit
    /// stop letting clicks through the transparent parts, and this window covers the screen.
    private func dragOut(_ entry: HistoryEntry, from view: NSView, frame: CGRect, image: NSImage, event: NSEvent) {
        isDraggingOut = true
        let started = CaptureDrag.begin(entry, image: image, from: frame, in: view, event: event) { [weak self] taken in
            guard let self else { return }
            isDraggingOut = false
            preview.endDragOut()
            if !taken { openNow() }
            hideIfTemporary()
        }
        if started { collapse() } else { NSSound.beep() }
    }

    // MARK: What can be done with a photo

    private func pick(_ entry: HistoryEntry) {
        collapse()
        onPick?(entry)
    }

    /// The text in a capture onto the clipboard, recognizing it now if needed.
    private func copyText(of entry: HistoryEntry) {
        Task {
            let text = await HistoryLibrary.shared.recognizedText(for: entry)
            if text.isEmpty {
                NSSound.beep()
                return
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            lines.search.flash("已复制 \(text.split(separator: "\n").count) 行文字")
        }
    }

    private func toggleFavorite(_ entry: HistoryEntry) {
        let favorite = !HistoryLibrary.shared.isFavorite(entry.id)
        HistoryLibrary.shared.setFavorite(favorite, id: entry.id)
        clothesline.setFavorite(favorite, for: entry)
        if entry.isSame(as: preview.entry) { preview.showFavorite(favorite) }
    }

    /// 截图翻译 on a capture on the line (or in the preview). Its window sits below the lines, so
    /// they go up first; a recording has no text to put back.
    private func translate(_ entry: HistoryEntry) {
        guard !entry.isRecording else { return NSSound.beep() }
        collapse()
        onTranslate?(entry)
    }

    /// 大爆炸 on a capture on the line (or in the preview), bursting from where it's shown.
    private func bigBang(_ entry: HistoryEntry) {
        let image = entry.isRecording ? HistoryLibrary.shared.image(for: entry, pixelSize: 1600) : HistoryLibrary.shared.loadCapture(entry)?.image
        guard let image, let screen = NSScreen.screens.first(where: { $0.frame == screenFrame }) ?? NSScreen.main,
              let from = (entry.isSame(as: preview.entry) ? preview.pictureScreenFrame : nil) ?? clothesline.screenRect(of: entry) else { return }
        BigBangWindow.show(image: image, imageFrame: from, on: screen)
    }

    /// Opens the clip and lets the photo fall into the basket, unless it's a favorite. `hop` throws
    /// it up a little first.
    private func release(_ entry: HistoryEntry, hop: CGFloat = 40) {
        guard !clothesline.isFavorite(entry) else { return clothesline.refuseToLetGo(of: entry) }
        guard let (loose, frame) = clothesline.pullOff(entry) else { return }
        basket.receive(loose, from: frame, entry: entry, velocity: CGVector(dx: 0, dy: hop))
    }

    /// Delete: the photo in the preview, or the one under the mouse.
    private func throwAwayFromKeyboard() {
        if let entry = preview.entry, HistoryLibrary.shared.isFavorite(entry.id) {
            preview.refuseToThrow()
        } else if let entry = preview.entry, let (loose, frame) = preview.takePicture() {
            _ = clothesline.pullOff(entry)
            basket.receive(loose, from: frame, entry: entry, velocity: CGVector(dx: 0, dy: 380))
        } else if let entry = clothesline.hoveredEntry {
            release(entry, hop: 380)
        }
    }

    /// Deletes a capture for good, after asking: not into the basket, no ⌘Z. The photo dissolves
    /// where it hangs (or where the preview shows it).
    private func deleteForGood(_ entry: HistoryEntry) {
        let favorite = HistoryLibrary.shared.isFavorite(entry.id)
        // Above the lines and the preview, which sit over everything.
        guard DeletionAlert.confirm(favorite ? "永久删除这张收藏的截图？" : "永久删除这张截图？", level: NSWindow.Level(rawValue: level.rawValue + 2)) else { return }

        let taken: (layer: CALayer, frame: CGRect)?
        if entry.isSame(as: preview.entry), let picture = preview.takePicture() {
            _ = clothesline.pullOff(entry)
            taken = picture
        } else {
            taken = clothesline.pullOff(entry)
        }
        HistoryLibrary.shared.deletePermanently([entry.id])
        basket.forget(entry)
        TrashSound.emptyTrash.play()
        guard let (photo, frame) = taken else { return }
        photo.position = CGPoint(x: frame.midX, y: frame.midY)
        content.layer?.addSublayer(photo)
        Motion.poof(photo)
    }

    /// Right-click on a photo.
    private func menu(for entry: HistoryEntry) -> NSMenu {
        let favorite = clothesline.isFavorite(entry)
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ symbol: String, key: String = "", enabled: Bool = true, _ action: @escaping (NotchWindow) -> Void) {
            menu.addItem(ActionMenuItem(title, symbol: symbol, key: key, isEnabled: enabled) { [weak self] in
                if let self { action(self) }
            })
        }
        add(favorite ? "取消收藏" : "收藏", favorite ? "star.slash" : "star", key: "f") { $0.toggleFavorite(entry) }
        add("预览", "eye", key: " ") { $0.preview.show(entry, from: $0.clothesline.screenRect(of: entry)) }
        add("浮动到屏幕上", "macwindow.on.rectangle", key: "\r") { $0.pick(entry) }
        add("复制文字", "text.viewfinder") { $0.copyText(of: entry) }
        add("大爆炸", "sparkles", key: "b") { $0.bigBang(entry) }
        add("翻译", "translate", key: "t", enabled: !entry.isRecording) { $0.translate(entry) }
        menu.addItem(.separator())
        add(favorite ? "已收藏，不能扔" : "扔进洗衣篮", "basket", key: "\u{8}", enabled: !favorite) { $0.release(entry) }
        add("永久删除…", "trash") { $0.deleteForGood(entry) }
        return menu
    }
}

/// The window's transparent content: only the handle and the photos take clicks.
@MainActor
private final class PassthroughContentView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}
