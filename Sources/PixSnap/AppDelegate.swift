import AppKit
import PixSnapCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private let recentMenu = NSMenu()
    private var recentEntries: [UUID: HistoryEntry] = [:]
    private let coordinator = CaptureCoordinator()
    private lazy var captureShortcut = CaptureShortcutService { [weak self] action in self?.start(action) }
    private lazy var settingsWindow = SettingsWindowController(shortcutService: captureShortcut)
    private var benchmark: CaptureBenchmark?
    /// The menu items for each capture mode, to show their shortcuts.
    private var captureMenuItems: [CaptureAction: NSMenuItem] = [:]
    private lazy var notch = NotchController(
        onPick: { [weak self] entry in self?.coordinator.pinHistoryEntry(entry) },
        onTranslate: { [weak self] entry in self?.coordinator.translateHistoryEntry(entry) }
    )
    private let notchConflicts = NotchConflictGuide()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The floating bar's buttons are icons; their names show on hover, so show them soon.
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 350])
        setUpStatusItem()
        Task { await ScreenCapturer.shared.warmUp() }
        HistoryLibrary.shared.cleanUp()
        ImageExporter.removeOldTemporaryFiles()
        ScreenRecorder.removeOldRecordings()
        // Older captures get their text recognized once launch has settled.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { HistoryLibrary.shared.recognizeMissingText() }
        notch.rebuild()
        settingsWindow.onNotchSettingChange = { [weak self] in self?.notch.rebuild() }
        Updater.shared.start()
        notchConflicts.onChange = { [weak self] in self?.notch.rebuild() }
        notchConflicts.start()

        captureShortcut.onChange = { [weak self] in self?.refreshCaptureMenuItems() }
        let taken = captureShortcut.start()
        if !taken.isEmpty {
            let alert = NSAlert()
            alert.messageText = "快捷键 " + taken.map { "\(captureShortcut.shortcut(for: $0).displayString)（\($0.title)）" }.joined(separator: "、") + " 已被占用"
            alert.informativeText = "其他应用正在使用这个快捷键。你可以在“设置”里换一个，或者从菜单栏图标开始截图。"
            alert.addButton(withTitle: "打开设置")
            alert.addButton(withTitle: "稍后")
            if alert.runModal() == .alertFirstButtonReturn { settingsWindow.show() }
        }

        benchmark = DevelopmentFlags(coordinator: coordinator, notch: notch, settingsWindow: settingsWindow) { [weak self] action in
            self?.start(action)
        }.run()
    }

    /// Quitting waits for a recording to be finished and kept, and for captures still being
    /// written to history.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard coordinator.isRecording || HistoryLibrary.shared.isWriting else { return .terminateNow }
        Task {
            await coordinator.finishRecordingBeforeQuitting()
            await HistoryLibrary.shared.finishWriting()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "PixSnap")
        item.button?.image?.isTemplate = true

        let menu = NSMenu()
        for action in CaptureAction.captureModes {
            let item = NSMenuItem(title: action.title, action: #selector(captureFromMenu(_:)), keyEquivalent: "")
            item.representedObject = action.rawValue
            menu.addItem(item)
            captureMenuItems[action] = item
        }
        let recent = NSMenuItem(title: "最近截图", action: nil, keyEquivalent: "")
        recentMenu.delegate = self
        recent.submenu = recentMenu
        menu.addItem(recent)
        let clothesline = NSMenuItem(title: CaptureAction.clothesline.title, action: #selector(openClothesline), keyEquivalent: "")
        menu.addItem(clothesline)
        captureMenuItems[.clothesline] = clothesline
        let filmStrip = NSMenuItem(title: CaptureAction.filmStrip.title, action: #selector(openFilmStrip), keyEquivalent: "")
        menu.addItem(filmStrip)
        captureMenuItems[.filmStrip] = filmStrip
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "打开截图文件夹", action: #selector(openSaveFolder), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "设置…", action: #selector(showSettings), keyEquivalent: ","))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "关于 PixSnap", action: #selector(showAbout), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "检查更新…", action: #selector(checkForUpdates), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "退出 PixSnap", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        for menuItem in menu.items where menuItem.action != #selector(NSApplication.terminate(_:)) {
            menuItem.target = self
        }
        item.menu = menu
        statusItem = item
        refreshCaptureMenuItems()
    }

    /// Shows each mode's shortcut next to its menu item: as a key equivalent when it's a single
    /// character, otherwise in the title (F-keys, Space and arrows can't be menu key equivalents here).
    private func refreshCaptureMenuItems() {
        for (action, item) in captureMenuItems {
            let shortcut = captureShortcut.shortcut(for: action)
            if shortcut.keyLabel.count == 1 {
                item.title = action.title
                item.keyEquivalent = shortcut.keyLabel.lowercased()
                item.keyEquivalentModifierMask = shortcut.modifiers.eventFlags
            } else {
                item.title = "\(action.title)（\(shortcut.displayString)）"
                item.keyEquivalent = ""
            }
        }
    }

    private func start(_ action: CaptureAction) {
        switch action {
        case .region: coordinator.startCapture()
        case .fullScreen: coordinator.startFullScreenCapture()
        case .scrolling: coordinator.startScrollingCapture()
        case .delayed: coordinator.startDelayedCapture()
        case .window: coordinator.startWindowCapture()
        case .recording: coordinator.toggleRecording()
        case .clothesline: notch.toggleOnScreenUnderMouse()
        case .filmStrip:
            FilmStripWindow.toggle(onPick: { [weak self] entry in self?.coordinator.pinHistoryEntry(entry) },
                                   onTranslate: { [weak self] entry in self?.coordinator.translateHistoryEntry(entry) })
        }
    }

    // MARK: Recent captures

    private static let recentDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true // "今天 14:32"
        return formatter
    }()

    /// Rebuilt every time the submenu opens, so it's always current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === recentMenu else { return }
        menu.removeAllItems()
        let library = HistoryLibrary.shared
        let entries = library.recent(limit: 8)
        recentEntries = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })

        guard !entries.isEmpty else {
            let empty = NSMenuItem(title: AppSettings.shared.savesHistory ? "还没有截图" : "截图历史已在设置中关闭", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
            return
        }
        for entry in entries {
            var title = (entry.isFavorite ? "★ " : "") + (entry.isRecording ? "录屏 · " : "") + Self.recentDateFormatter.string(from: entry.createdAt)
            if let app = entry.sourceAppName { title += " · \(app)" }
            let item = NSMenuItem(title: title, action: #selector(pinRecent(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = entry.id
            item.toolTip = "\(entry.pixelWidth) × \(entry.pixelHeight)，点击浮动到屏幕上"
            if let thumbnail = library.thumbnail(for: entry) {
                // Fit within 64 × 40 points, keeping the aspect ratio.
                let fit = min(64 / max(thumbnail.size.width, 1), 40 / max(thumbnail.size.height, 1))
                thumbnail.size = CGSize(width: (thumbnail.size.width * fit).rounded(), height: (thumbnail.size.height * fit).rounded())
                item.image = thumbnail
            }
            menu.addItem(item)
        }
    }

    @objc private func openFilmStrip() {
        // After the menu closes, or its click would count as one outside the strip.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.start(.filmStrip) }
    }

    @objc private func openClothesline() {
        // Let the menu close first, or its click would count as a click outside the panel.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.notch.openOnScreenUnderMouse() }
    }

    @objc private func pinRecent(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let entry = recentEntries[id] else { return }
        coordinator.pinHistoryEntry(entry)
    }

    @objc private func captureFromMenu(_ item: NSMenuItem) {
        guard let action = (item.representedObject as? String).flatMap(CaptureAction.init(rawValue:)) else { return }
        // Let the menu finish closing so it doesn't end up in the screenshot.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.start(action) }
    }

    @objc private func openSaveFolder() {
        let folder = ImageExporter.saveFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    @objc private func showSettings() {
        settingsWindow.show()
    }

    @objc private func checkForUpdates() {
        Updater.shared.check(userInitiated: true)
    }

    @objc private func showAbout() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(nil)
    }
}
