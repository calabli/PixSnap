import AppKit

/// What a floating capture can be told to do, from its bar, the bar's 更多 menu, or the right-click
/// menu while it's pinned.
enum FloatingAction: Equatable {
    case undo
    case pin, unpin
    case toggleFavorite
    /// -1 zoom out, 1 zoom in, 0 back to 100%.
    case zoom(Int)
    case edit, beautify, translate, bigBang
    /// Live Text on or off.
    case selectText
    case copy, save, airDrop
    case close
    /// Deletes it from history for good, straight away or after asking.
    case delete, deleteAfterAsking
}

/// The row under a floating capture: quick tools and undo, then edit mode, copy, save and close.
@MainActor
final class FloatingActionBar: NSVisualEffectView {
    static let quickTools: [EditorTool] = [.rectangle, .arrow, .pen, .highlight, .text, .mosaic, .counter]

    /// `.select` means no tool: dragging moves the image.
    var onTool: ((EditorTool) -> Void)?
    var onAction: ((FloatingAction) -> Void)?
    /// The 拖出 handle was dragged: the handle and the mouse event that started it.
    var onDragOut: ((NSView, NSEvent) -> Void)?

    /// What 更多 shows: 1 is 100%.
    var zoom: CGFloat = 1
    var selectsText = false
    private var isFavorite = false
    private var confirmingDelete = false

    private let toolControl: NSSegmentedControl
    private var undoButton: NSButton!
    private var favoriteButton: NSButton!
    private var deleteButton: NSButton!
    private var moreButton: NSButton!

    private static let deleteTip = "删除：从截图历史里永久删除，不进洗衣篮（点两下确认）"

    /// Only captures kept in history can be favorites, or deleted from it.
    var isInHistory = true {
        didSet {
            favoriteButton.isHidden = !isInHistory
            deleteButton.isHidden = !isInHistory
        }
    }

    init() {
        toolControl = NSSegmentedControl(
            images: Self.quickTools.map { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: $0.title)! },
            trackingMode: .selectAny, target: nil, action: nil
        )
        super.init(frame: .zero)
        material = .popover
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true

        toolControl.target = self
        toolControl.action = #selector(toolClicked)
        for (index, tool) in Self.quickTools.enumerated() {
            toolControl.setToolTip("\(tool.title)（\(tool.key.uppercased())）", forSegment: index)
            toolControl.setWidth(28, forSegment: index)
        }

        undoButton = button(nil, symbol: "arrow.uturn.backward", tip: "撤销", .undo)
        favoriteButton = button(nil, symbol: "star", tip: "收藏：不会被自动清理，晾衣架上换成木夹子", .toggleFavorite)
        // The everyday buttons; everything, these included, is under 更多.
        moreButton = button("更多", symbol: "ellipsis.circle", tip: "全部功能：缩放、收藏、编辑模式、选取文字、大爆炸、翻译…") { $0.showMore() }
        deleteButton = button("删除", symbol: "trash", tip: Self.deleteTip) { $0.deleteClicked() }
        let views: [NSView] = [
            toolControl,
            undoButton,
            divider(),
            button("钉住", symbol: "pin", tip: "钉在屏幕上：隐藏操作栏，只留图片，可拖动", .pin),
            button("美化", symbol: "wand.and.stars", tip: "智能美化：识别截图内容（代码、文档、照片、界面…），配上合适的背景、圆角和阴影", .beautify),
            button("保存", symbol: "square.and.arrow.down", tip: "保存为 PNG，选择保存位置", .save),
            dragHandle(),
            button("隔空投送", symbol: "dot.radiowaves.up.forward", tip: "隔空投送：不用保存，直接发到附近的 iPhone、iPad 或 Mac", .airDrop),
            moreButton,
            button("关闭", symbol: "xmark", tip: "关闭（Esc）", .close),
            divider(),
            // Last, where the hand goes first: copy, then delete.
            button("复制", symbol: "doc.on.doc", tip: "复制到剪贴板", .copy),
            deleteButton,
        ]
        let stack = NSStackView(views: views)
        stack.spacing = 4
        stack.setCustomSpacing(8, after: toolControl)
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 6, bottom: 4, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: 34),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Highlights `tool` (or nothing for `.select`).
    func show(_ tool: EditorTool) {
        for (index, quickTool) in Self.quickTools.enumerated() {
            toolControl.setSelected(quickTool == tool, forSegment: index)
        }
    }

    func setUndoEnabled(_ enabled: Bool) {
        undoButton.isEnabled = enabled
    }

    func setFavorite(_ favorite: Bool) {
        isFavorite = favorite
        favoriteButton.image = NSImage(systemSymbolName: favorite ? "star.fill" : "star", accessibilityDescription: favorite ? "取消收藏" : "收藏")
        favoriteButton.contentTintColor = favorite ? .systemYellow : nil
        favoriteButton.toolTip = favorite ? "取消收藏" : "收藏：不会被自动清理，晾衣架上换成木夹子"
    }

    /// An icon; its name and what it does show when the pointer rests on it.
    private func button(_ title: String?, symbol: String, tip: String, handler: @escaping (FloatingActionBar) -> Void) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title ?? tip)!
        let button = ActionButton(image: image, target: self, action: #selector(buttonClicked))
        button.handler = handler
        button.bezelStyle = .recessed
        button.showsBorderOnlyWhileMouseInside = true
        button.imagePosition = .imageOnly
        button.toolTip = title.map { tip.contains($0) ? tip : "\($0)：\(tip)" } ?? tip
        return button
    }

    private func button(_ title: String?, symbol: String, tip: String, _ action: FloatingAction) -> NSButton {
        button(title, symbol: symbol, tip: tip) { $0.onAction?(action) }
    }

    @objc private func buttonClicked(_ sender: ActionButton) { sender.handler?(self) }

    /// The first click asks; a second click within a few seconds deletes.
    private func deleteClicked() {
        if confirmingDelete {
            onAction?(.delete)
            return
        }
        confirmingDelete = true
        deleteButton.contentTintColor = .systemRed
        deleteButton.toolTip = "再点一下永久删除"
        deleteButton.image = NSImage(systemSymbolName: "trash.fill", accessibilityDescription: "确认删除")
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, confirmingDelete else { return }
            confirmingDelete = false
            deleteButton.contentTintColor = nil
            deleteButton.toolTip = Self.deleteTip
            deleteButton.image = NSImage(systemSymbolName: "trash", accessibilityDescription: "删除")
        }
    }

    /// Drag it into a chat, mail, Finder or any app that takes images.
    private func dragHandle() -> NSView {
        let handle = DragHandle()
        handle.onDrag = { [weak self, weak handle] event in
            guard let handle else { return }
            self?.onDragOut?(handle, event)
        }
        return handle
    }

    private func divider() -> NSView {
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        line.heightAnchor.constraint(equalToConstant: 18).isActive = true
        return line
    }

    /// Selecting a tool turns the others off; clicking the active tool again turns it off.
    @objc private func toolClicked() {
        let index = toolControl.selectedSegment
        guard Self.quickTools.indices.contains(index) else { return }
        let tool = toolControl.isSelected(forSegment: index) ? Self.quickTools[index] : .select
        show(tool)
        onTool?(tool)
    }

    // MARK: 更多

    /// Every action, the bar's own included, in a menu under 更多.
    private func showMore() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ symbol: String, _ action: FloatingAction, key: String = "", on: Bool = false, enabled: Bool = true) {
            menu.addItem(ActionMenuItem(title, symbol: symbol, key: key, modifiers: key.isEmpty ? [] : .command, isOn: on, isEnabled: enabled) { [weak self] in
                self?.onAction?(action)
            })
        }
        add("复制", "doc.on.doc", .copy, key: "c")
        add("保存…", "square.and.arrow.down", .save, key: "s")
        add("隔空投送…", "dot.radiowaves.up.forward", .airDrop)
        if let icon = ImageExporter.airDropImage { menu.items.last?.image = icon }
        add("撤销", "arrow.uturn.backward", .undo, key: "z", enabled: undoButton.isEnabled)
        menu.addItem(.separator())
        add("放大", "plus.magnifyingglass", .zoom(1), key: "+")
        add("缩小", "minus.magnifyingglass", .zoom(-1), key: "-")
        add("实际大小（\(Int((zoom * 100).rounded()))%）", "1.magnifyingglass", .zoom(0), key: "0")
        menu.addItem(.separator())
        if isInHistory { add(isFavorite ? "取消收藏" : "收藏", isFavorite ? "star.fill" : "star", .toggleFavorite) }
        add("钉住", "pin", .pin)
        add("编辑模式", "slider.horizontal.3", .edit)
        add("美化", "wand.and.stars", .beautify)
        menu.addItem(.separator())
        add("选取文字", "text.viewfinder", .selectText, on: selectsText)
        add("大爆炸", "sparkles", .bigBang)
        add("截图翻译", "translate", .translate)
        menu.addItem(.separator())
        add("关闭", "xmark", .close)
        if isInHistory { add("永久删除…", "trash", .deleteAfterAsking) }
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: moreButton.bounds.maxY + 4), in: moreButton)
    }
}

@MainActor
private final class ActionButton: NSButton {
    var handler: ((FloatingActionBar) -> Void)?
}

/// "拖出": looks like the bar's other buttons, but it's dragged rather than clicked.
@MainActor
private final class DragHandle: NSView {
    var onDrag: ((NSEvent) -> Void)?
    private var pressedAt: CGPoint?
    private let label: NSButton

    init() {
        // A borderless button draws the same icon as its neighbors; it doesn't take clicks.
        label = NSButton(image: NSImage(systemSymbolName: "hand.draw", accessibilityDescription: "拖出")!, target: nil, action: nil)
        label.bezelStyle = .recessed
        label.isBordered = false
        label.imagePosition = .imageOnly
        super.init(frame: .zero)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: 24),
        ])
        wantsLayer = true
        layer?.cornerRadius = 5
        toolTip = "拖出：按住拖到微信、邮件、访达等应用（也可以按住 ⌘ 拖图片）"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor }
    override func mouseExited(with event: NSEvent) { layer?.backgroundColor = nil }

    override func mouseDown(with event: NSEvent) {
        pressedAt = event.locationInWindow
        NSCursor.closedHand.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressedAt,
              hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) >= 3 else { return }
        pressedAt = nil
        onDrag?(event)
    }

    override func mouseUp(with event: NSEvent) {
        pressedAt = nil
    }
}
