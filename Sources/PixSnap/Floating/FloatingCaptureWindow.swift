import AppKit
import PixSnapCore

/// A finished capture floating on screen where it was taken, with the bar underneath (clicking the
/// image hides it and shows it again): quick annotation tools that draw right on the image, zoom,
/// favorite (when it's in history), pin, edit mode, 美化, save, close, and last copy and delete
/// (from history, for good). ⌘+ / ⌘− / ⌘0 and pinching zoom too. 选取文字 turns on Live Text: the
/// text in the image is highlighted and can be selected like a document's (drag, double-click a
/// word), ⌘C copying the selection — or, with nothing selected, all of it. With no tool selected,
/// dragging the image moves it; double-click opens edit mode; Esc drops the tool, then closes.
/// To take it to another app (with its annotations), drag the 拖出 handle in the bar, or ⌘-drag the
/// image, which also works while pinned.
///
/// Pinned (图钉): the bar goes away and only the image stays on top of everything, still draggable.
/// Hovering shows a pin in its corner that unpins it; right-click has the other actions.
@MainActor
final class FloatingCaptureWindow: NSPanel {
    var onEdit: ((FloatingCaptureWindow) -> Void)?
    /// 美化 with the image as it looks now.
    var onBeautify: ((FloatingCaptureWindow, Capture) -> Void)?
    var onTranslate: ((FloatingCaptureWindow, Capture) -> Void)?
    var onClosed: ((FloatingCaptureWindow) -> Void)?

    let capture: Capture
    /// Its entry in history, if it has one; favorites need it.
    let historyID: UUID?
    private let canvas: CanvasView
    private let bar = FloatingActionBar()
    private let feedback = FeedbackBadge()
    private let unpinButton = NSButton()
    private let liveText = LiveTextSelection()
    private var imageRect: CGRect
    private(set) var isPinned = false
    /// The bar shows only after the image is clicked.
    private var barShown = false

    /// Annotations so far, handed to edit mode and back.
    var history: EditHistory<AnnotationDocument> { canvas.history }

    /// The image's current on-screen rect in global coordinates (it moves when the window is dragged).
    var imageFrame: CGRect { imageRect.offsetBy(dx: frame.minX, dy: frame.minY) }

    /// `imageFrame` is where the (cropped) result should appear, in global AppKit coordinates.
    init(capture: Capture, history: EditHistory<AnnotationDocument>?, imageFrame: CGRect, screen: NSScreen, historyID: UUID? = nil) {
        self.capture = capture
        self.historyID = historyID
        bar.isInHistory = historyID != nil
        canvas = CanvasView(capture: capture, history: history)
        let layout = FloatingLayout(imageFrame: imageFrame, barSize: bar.fittingSize, visible: screen.visibleFrame)
        imageRect = layout.image

        super.init(contentRect: layout.window, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        canvas.frame = layout.image
        canvas.showsOnlyOutput = true
        canvas.dragsWindowWhenIdle = true
        canvas.tool = .select
        canvas.wantsLayer = true
        canvas.layer?.borderWidth = 1
        canvas.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.8).cgColor
        canvas.onDoubleClick = { [weak self] in self?.edit() }
        canvas.onIdleClick = { [weak self] in
            guard let self, !isPinned else { return }
            setBarShown(!barShown)
        }
        canvas.onHistoryChange = { [weak self] in self?.refreshUndo() }
        canvas.onToolShortcut = { [weak self] tool in
            if FloatingActionBar.quickTools.contains(tool) { self?.setTool(tool) }
        }
        canvas.onEscape = { [weak self] in
            guard let self else { return }
            if canvas.tool == .select { close() } else { setTool(.select) }
        }

        bar.frame = layout.bar
        bar.onTool = { [weak self] tool in self?.setTool(tool) }
        bar.onAction = { [weak self] action in self?.perform(action) }
        bar.onDragOut = { [weak self] view, event in self?.dragOut(from: view, event: event) }

        unpinButton.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "取消钉住")
        unpinButton.toolTip = "取消钉住，显示操作栏"
        unpinButton.bezelStyle = .circular
        unpinButton.target = self
        unpinButton.action = #selector(unpinClicked)
        unpinButton.isHidden = true

        let content = HoverView(frame: CGRect(origin: .zero, size: layout.window.size))
        content.onHoverChanged = { [weak self] hovering in
            guard let self else { return }
            unpinButton.isHidden = !(isPinned && hovering)
            // It may have been changed on the clothesline meanwhile.
            if hovering { refreshFavorite() }
        }
        content.addSubview(canvas)
        liveText.overlay.frame = layout.image
        content.addSubview(liveText.overlay)
        content.addSubview(bar)
        feedback.frame = layout.image
        content.addSubview(feedback)
        content.addSubview(unpinButton)
        contentView = content
        refreshUndo()
        refreshFavorite()
        bar.isHidden = true
        bar.zoom = zoom
    }

    /// Does what one of its buttons or menus says.
    func perform(_ action: FloatingAction) {
        switch action {
        case .undo: canvas.undo()
        case .pin: setPinned(true)
        case .unpin: setPinned(false)
        case .toggleFavorite: toggleFavorite()
        case .zoom(let step): setZoom(FloatingLayout.zoom(zoom, by: step))
        case .edit: edit()
        case .beautify: beautify()
        case .translate: translate()
        case .bigBang: bigBang()
        case .selectText: setSelectsText(!liveText.isOn)
        case .copy: copyImage()
        case .save: saveImage()
        case .airDrop: airDrop()
        case .close: close()
        case .delete: deleteForGood()
        case .deleteAfterAsking: if DeletionAlert.confirm() { deleteForGood() }
        }
    }

    // MARK: The bar

    /// Shows the bar without a click (`--pin … --bar`).
    func showBar() { setBarShown(true) }

    /// Fades the bar in (rising a little) or out.
    private func setBarShown(_ shown: Bool) {
        guard shown != barShown else { return }
        barShown = shown
        if !shown, canvas.tool != .select { setTool(.select) }
        if shown {
            bar.alphaValue = 0
            bar.isHidden = false
            bar.layer?.add(Motion.spring("transform.translation.y", from: 6, to: 0, duration: 0.3), forKey: "rise")
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = shown ? 0.18 : 0.12
            bar.animator().alphaValue = shown ? 1 : 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.barShown else { return }
                self.bar.isHidden = true
                self.invalidateShadow()
            }
        })
        invalidateShadow()
    }

    // MARK: Zoom

    /// The image's size on screen compared with its real size: 1 is 100%.
    private var zoom: CGFloat {
        imageRect.width / max(canvas.history.current.outputRect.width, 1)
    }

    /// Resizes the image to `newZoom` of its real size, its top-left corner staying put.
    private func setZoom(_ newZoom: CGFloat) {
        canvas.endTextEditing()
        guard let size = FloatingLayout.size(canvas.history.current.outputRect.size, atZoom: newZoom) else { return }
        let current = imageFrame
        lay(out: CGRect(x: current.minX, y: current.maxY - size.height, width: size.width, height: size.height))
        bar.zoom = zoom
        feedback.show("\(Int((zoom * 100).rounded()))%")
    }

    /// Pinching on a trackpad zooms smoothly; ⌘+ / ⌘− / ⌘0 step.
    override func magnify(with event: NSEvent) {
        setZoom(zoom * (1 + event.magnification))
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command) else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers {
        case "c" where liveText.isOn: if let note = liveText.copy() { feedback.show(note) }
        case "=", "+": perform(.zoom(1))
        case "-": perform(.zoom(-1))
        case "0": perform(.zoom(0))
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    // MARK: History

    private var isFavorite: Bool {
        historyID.map { HistoryLibrary.shared.isFavorite($0) } ?? false
    }

    private func refreshFavorite() {
        bar.setFavorite(isFavorite)
        // Its menu says 收藏 or 取消收藏.
        if isPinned { canvas.menu = pinnedMenu() }
    }

    private func toggleFavorite() {
        guard let historyID else { return }
        let favorite = !isFavorite
        HistoryLibrary.shared.setFavorite(favorite, id: historyID)
        refreshFavorite()
        feedback.show(favorite ? "已收藏，不会被自动清理" : "已取消收藏")
    }

    /// Removes the capture from history, files and all (not into the basket), and fades away.
    private func deleteForGood() {
        guard let historyID else { return }
        HistoryLibrary.shared.deletePermanently([historyID])
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.close() }
        })
    }

    // MARK: Pinning

    /// Pinning drops the bar and shrinks the window to the image; unpinning lays the bar out again.
    /// The image stays exactly where it is on screen either way.
    func setPinned(_ pinned: Bool) {
        guard pinned != isPinned else { return }
        canvas.endTextEditing()
        if pinned { setTool(.select) }
        isPinned = pinned
        // Unpinning brings the bar back, since that's what the pin button promises.
        barShown = !pinned
        bar.alphaValue = 1
        bar.isHidden = pinned
        unpinButton.isHidden = true
        canvas.menu = pinned ? pinnedMenu() : nil
        lay(out: imageFrame)
    }

    /// Puts the image at `imageOnScreen` (global coordinates), with the bar under or over it, or,
    /// pinned, the window shrunk to just the image.
    private func lay(out imageOnScreen: CGRect) {
        if isPinned {
            setFrame(imageOnScreen, display: false)
            canvas.frame = CGRect(origin: .zero, size: imageOnScreen.size)
        } else {
            let visible = (screen ?? NSScreen.main)?.visibleFrame ?? imageOnScreen
            let layout = FloatingLayout(imageFrame: imageOnScreen, barSize: bar.fittingSize, visible: visible)
            setFrame(layout.window, display: false)
            canvas.frame = layout.image
            bar.frame = layout.bar
        }
        imageRect = canvas.frame
        feedback.frame = canvas.frame
        liveText.overlay.frame = canvas.frame
        let side: CGFloat = 24
        unpinButton.frame = CGRect(x: canvas.frame.maxX - side - 6, y: canvas.frame.maxY - side - 6, width: side, height: side)
        display()
        invalidateShadow()
    }

    @objc private func unpinClicked() { setPinned(false) }

    /// Right-click menu while pinned, since the bar is hidden.
    private func pinnedMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: FloatingAction) {
            menu.addItem(ActionMenuItem(title) { [weak self] in self?.perform(action) })
        }
        add("取消钉住", .unpin)
        if historyID != nil { add(isFavorite ? "取消收藏" : "收藏", .toggleFavorite) }
        add("编辑模式", .edit)
        add("复制", .copy)
        add("选取文字", .selectText)
        add("大爆炸", .bigBang)
        add("美化", .beautify)
        add("翻译", .translate)
        add("保存", .save)
        add("隔空投送", .airDrop)
        menu.addItem(.separator())
        if historyID != nil { add("永久删除…", .deleteAfterAsking) }
        add("关闭", .close)
        return menu
    }

    override var canBecomeKey: Bool { true }

    // MARK: Dragging out

    /// The ⌘-press waiting to see whether it becomes a drag.
    private var commandPress: NSEvent?

    /// ⌘-drag on the image takes it out instead of moving the window or drawing.
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown where event.modifierFlags.contains(.command) && canvas.frame.contains(event.locationInWindow):
            commandPress = event
            return
        case .leftMouseDragged where commandPress != nil:
            guard let press = commandPress,
                  hypot(event.locationInWindow.x - press.locationInWindow.x, event.locationInWindow.y - press.locationInWindow.y) >= 4,
                  let content = contentView else { return }
            commandPress = nil
            dragOut(from: content, event: press)
            return
        case .leftMouseUp where commandPress != nil:
            commandPress = nil
            return
        default:
            break
        }
        super.sendEvent(event)
    }

    /// A PNG of the capture as it looks now, annotations and all.
    private func dragOut(from view: NSView, event: NSEvent) {
        guard let result = renderedCapture(), let content = contentView else { return }
        let image = NSImage(cgImage: result.image, size: result.pointSize)
        CaptureDrag.begin(result, image: image, from: view.convert(canvas.frame, from: content), in: view, event: event) { [weak self] taken in
            if taken { self?.feedback.show("已拖出") }
        }
    }

    override func cancelOperation(_ sender: Any?) {
        if liveText.isOn { return setSelectsText(false) }
        close()
    }

    override func close() {
        canvas.endTextEditing()
        super.close()
        onClosed?(self)
    }

    private func setTool(_ tool: EditorTool) {
        // Drawing and selecting text don't mix.
        if tool != .select { setSelectsText(false) }
        canvas.tool = tool
        bar.show(tool)
        // A tool picked by its key shows the bar, so it's clear which one is on.
        if tool != .select, !isPinned { setBarShown(true) }
        makeKey()
        makeFirstResponder(canvas)
    }

    private func refreshUndo() {
        bar.setUndoEnabled(canvas.history.canUndo)
    }

    private func edit() {
        canvas.endTextEditing()
        onEdit?(self)
    }

    private func renderedCapture() -> Capture? {
        canvas.renderedImage().map { Capture(image: $0, scale: capture.scale) }
    }

    // MARK: What it can do

    /// 大爆炸: the text bursts out into words to pick.
    private func bigBang() {
        guard let result = renderedCapture(), let screen = screen ?? NSScreen.main else { return }
        setSelectsText(false)
        BigBangWindow.show(image: result.image, imageFrame: imageFrame, on: screen)
    }

    /// 美化: finished in the style that suits what it shows, in a panel to pick another.
    private func beautify() {
        guard let result = renderedCapture() else { return }
        setSelectsText(false)
        onBeautify?(self, result)
    }

    /// 截图翻译: the text translated and written over the original, in a panel.
    private func translate() {
        guard let result = renderedCapture() else { return }
        setSelectsText(false)
        onTranslate?(self, result)
    }

    /// Live Text on (the image as it looks now is read for text, which is then highlighted and
    /// selectable) or off.
    private func setSelectsText(_ on: Bool) {
        guard on != liveText.isOn else { return }
        guard on else {
            liveText.turnOff()
            bar.selectsText = false
            return
        }
        if canvas.tool != .select { setTool(.select) }
        guard LiveTextSelection.isSupported, let result = renderedCapture() else { return feedback.show("这台 Mac 不支持识别文字") }
        bar.selectsText = true
        feedback.show("正在识别文字…")
        liveText.turnOn(for: result.image) { [weak self] found in
            guard let self else { return }
            guard found else {
                bar.selectsText = false
                return feedback.show("没有识别到文字")
            }
            makeKey()
            feedback.show("拖动选择文字，⌘C 复制")
        }
    }

    private func copyImage() {
        guard let result = renderedCapture() else { return }
        ImageExporter.copyToPasteboard(result)
        feedback.show("已复制")
    }

    private func airDrop() {
        guard let result = renderedCapture() else { return }
        if !ImageExporter.airDrop(result) { feedback.show("隔空投送不可用：请打开 Wi-Fi 和蓝牙") }
    }

    private func saveImage() {
        guard let result = renderedCapture() else { return }
        ImageExporter.saveAsking(result) { [weak self] outcome in
            switch outcome {
            case .success(let url):
                self?.feedback.show("已保存到“\(url.deletingLastPathComponent().lastPathComponent)”")
            case .failure(let error):
                self?.feedback.show("保存失败")
                NSLog("PixSnap save failed: \(error)")
            case nil:
                break
            }
        }
    }
}

/// Reports when the mouse enters or leaves the window.
@MainActor
private final class HoverView: NSView {
    var onHoverChanged: ((Bool) -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { onHoverChanged?(true) }
    override func mouseExited(with event: NSEvent) { onHoverChanged?(false) }
}
