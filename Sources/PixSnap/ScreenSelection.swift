import AppKit
import PixSnapCore

/// Freezes every screen and lets the user drag out a region, or click a window, on it. One at a
/// time; what's chosen goes to whoever started it.
@MainActor
final class ScreenSelection {
    /// A region chosen on a frozen screen.
    struct Region {
        let frozen: FrozenScreen
        /// On the frozen image, from its top-left.
        let pixelRect: CGRect
        /// The same on the screen, in global AppKit coordinates.
        let frame: CGRect
        /// The app that was in front when the capture started, recorded in history ("微信", "Figma"…).
        let sourceApp: NSRunningApplication?

        var screen: NSScreen { frozen.screen }
    }

    /// A window clicked instead.
    struct Window {
        let id: CGWindowID
        let frame: CGRect
        let sourceApp: NSRunningApplication?
    }

    /// Called with the timings once the overlay has drawn its first frame.
    var onOverlayDrawn: ((CaptureTiming) -> Void)?

    private(set) var isActive = false
    private var overlays: [SelectionWindow] = []
    /// Increases with every selection, so screens that finish after theirs ended are ignored.
    private var sessionID = 0
    private var previousApp: NSRunningApplication?
    /// Display frames when the current selection started.
    private var screenFrames: [CGRect] = []
    private var onRegion: ((Region) -> Void)?
    private var onWindow: ((Window) -> Void)?

    /// Without `onWindow`, a clicked window is a region like any other: its frame.
    func start(timing: CaptureTiming, onRegion: @escaping (Region) -> Void, onWindow: ((Window) -> Void)? = nil) {
        guard !isActive, PermissionGuide.ensureScreenCapture() else { return }
        let session = begin(onRegion: onRegion, onWindow: onWindow)
        timing.mark("权限")

        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
        // The window list is read on another thread while the screens are being captured.
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        let windowList = Task.detached(priority: .userInitiated) {
            WindowDetector.visibleWindows(primaryScreenHeight: primaryHeight)
        }
        // The status bar item is always there; any other visible window (a pinned capture, the
        // editor, Settings) has to be kept out of the screenshot.
        let hasOwnWindowsOnScreen = NSApp.windows.contains { $0.isVisible && !$0.className.contains("StatusBar") }

        Task {
            var shownAny = false
            do {
                try await ScreenCapturer.shared.captureScreens(hasOwnWindowsOnScreen: hasOwnWindowsOnScreen, timing: timing) { frozen in
                    let windows = await windowList.value
                    // Esc, a finished selection or a newer one: drop screens that arrive late.
                    guard isActive, sessionID == session else { return }
                    showOverlay(for: frozen, windows: windows, isFirst: !shownAny, timing: timing)
                    shownAny = true
                }
                if !shownAny, sessionID == session { end() }
            } catch {
                guard !shownAny, sessionID == session else { return }
                // The alert comes forward; the app that was in front doesn't.
                previousApp = nil
                end()
                NSLog("PixSnap capture failed: \(error)")
                PermissionGuide.showScreenCaptureAlert()
            }
        }
    }

    /// Development: selects over `image` instead of the live screen, with `selection` already made.
    func start(over image: CGImage, selecting selection: CGRect?, onRegion: @escaping (Region) -> Void, onWindow: @escaping (Window) -> Void) {
        guard !isActive, let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) else { return }
        _ = begin(onRegion: onRegion, onWindow: onWindow)
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        showOverlay(for: FrozenScreen(screen: screen, image: image), windows: WindowDetector.visibleWindows(primaryScreenHeight: primaryHeight),
                    isFirst: true, timing: CaptureTiming())
        if let selection { overlays.last?.selectionView.select(selection) }
    }

    /// Ends the selection without choosing, as Esc does.
    func cancel() {
        guard isActive else { return }
        end()
    }

    /// A display was added, removed or rearranged: a selection in progress no longer matches them.
    func screensDidChange() {
        if NSScreen.screens.map(\.frame) != screenFrames { cancel() }
    }

    private func begin(onRegion: @escaping (Region) -> Void, onWindow: ((Window) -> Void)?) -> Int {
        isActive = true
        self.onRegion = onRegion
        self.onWindow = onWindow
        screenFrames = NSScreen.screens.map(\.frame)
        sessionID += 1
        return sessionID
    }

    private func end() {
        overlays.forEach { $0.orderOut(nil) }
        overlays.removeAll()
        isActive = false
        onRegion = nil
        onWindow = nil
        previousApp?.activate()
        previousApp = nil
    }

    /// Shows the overlay for one screen as soon as its image is ready; the screen under the cursor is
    /// captured first, so that's normally the first to appear.
    private func showOverlay(for frozen: FrozenScreen, windows: [(id: CGWindowID, frame: CGRect)], isFirst: Bool, timing: CaptureTiming) {
        if isFirst { NSApp.activate() }
        let window = SelectionWindow(frozen: frozen, windowFrames: windows.map(\.frame))
        window.selectionView.onSelect = { [weak self] rect in self?.choose(rect, on: frozen) }
        if onWindow != nil {
            window.selectionView.onSelectWindow = { [weak self] index in
                guard let self else { return }
                let chosen = Window(id: windows[index].id, frame: windows[index].frame, sourceApp: previousApp), onWindow = onWindow
                end()
                onWindow?(chosen)
            }
        }
        window.selectionView.onCancel = { [weak self] in self?.end() }
        window.selectionView.onBeginSelection = { [weak self, weak window] in
            self?.overlays.filter { $0 !== window }.forEach { $0.selectionView.clearSelection() }
        }
        window.orderFrontRegardless()
        overlays.append(window)

        let isUnderMouse = NSMouseInRect(NSEvent.mouseLocation, frozen.screen.frame, false)
        // Keyboard focus goes to the screen under the cursor so Esc works right away.
        if isUnderMouse {
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(window.selectionView)
        }

        // Draw now and hand the frame to the window server instead of waiting for the next run loop pass.
        window.displayIfNeeded()
        CATransaction.flush()
        if isUnderMouse {
            timing.mark(CaptureTiming.firstFrameStage)
            timing.log()
            onOverlayDrawn?(timing)
        }
    }

    private func choose(_ viewRect: CGRect, on frozen: FrozenScreen) {
        let screen = frozen.screen
        let pixelRect = SelectionGeometry.pixelRect(forViewRect: viewRect, viewSize: screen.frame.size, imageSize: frozen.imageSize)
        let frame = SelectionGeometry.screenRect(forPixelRect: pixelRect, scale: screen.backingScaleFactor, on: screen.frame)
        let region = Region(frozen: frozen, pixelRect: pixelRect, frame: frame, sourceApp: previousApp), onRegion = onRegion
        end()
        onRegion?(region)
    }
}
