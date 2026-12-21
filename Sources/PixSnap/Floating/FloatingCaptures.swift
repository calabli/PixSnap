import AppKit
import PixSnapCore

/// The captures floating on screen and the ones open in edit mode, which go back and forth.
@MainActor
final class FloatingCaptures {
    private var windows: [FloatingCaptureWindow] = []
    private var editors: [EditorWindowController] = []

    /// What every finished capture goes through: copied if Settings says so, kept in history,
    /// and floated at `frame`.
    func keep(_ capture: Capture, sourceApp: NSRunningApplication?, at frame: CGRect, on screen: NSScreen) {
        if AppSettings.shared.copiesAfterCapture { ImageExporter.copyToPasteboard(capture) }
        let entry = HistoryLibrary.shared.add(capture, sourceApp: sourceApp)
        pin(capture, at: frame, on: screen, historyID: entry?.id)
    }

    /// Floats `capture` with its image at `imageFrame`, its bar up.
    @discardableResult
    func pin(
        _ capture: Capture,
        history: EditHistory<AnnotationDocument>? = nil,
        at imageFrame: CGRect,
        on screen: NSScreen,
        historyID: UUID? = nil
    ) -> FloatingCaptureWindow {
        let floating = FloatingCaptureWindow(capture: capture, history: history, imageFrame: imageFrame, screen: screen, historyID: historyID)
        floating.onEdit = { [weak self] window in
            let frame = window.imageFrame
            let history = window.history
            // Where it is now; it may have been dragged to another display.
            let screen = window.screen ?? screen
            window.close()
            self?.edit(window.capture, history: history, on: screen, returnFrame: frame, historyID: window.historyID)
        }
        floating.onBeautify = { [weak self] window, result in
            let source = window.historyID.flatMap { HistoryLibrary.shared.sourceAppName(for: $0) }
            BeautifyWindow.show(result, sourceApp: source, near: window.imageFrame, on: window.screen ?? screen) { finished in
                self?.keep(finished, over: window, screen: screen)
            }
        }
        floating.onTranslate = { [weak self] window, result in
            TranslateWindow.show(result, near: window.imageFrame, on: window.screen ?? screen) { finished in
                self?.keep(finished, over: window, screen: screen)
            }
        }
        floating.onClosed = { [weak self] window in self?.windows.removeAll { $0 === window } }
        windows.append(floating)
        floating.orderFrontRegardless()
        // The bar is up straight away: copy and delete are one click from the capture.
        floating.showBar()
        return floating
    }

    /// Floats `capture` in the middle of the screen under the cursor.
    @discardableResult
    func pinInMiddle(_ capture: Capture, historyID: UUID? = nil) -> FloatingCaptureWindow? {
        guard let screen = NSScreen.underMouse else { return nil }
        return pin(capture, at: ScreenGeometry.centered(capture.pointSize, in: screen.visibleFrame), on: screen, historyID: historyID)
    }

    /// A finished image (美化, 翻译) floating over where its original is, and kept in history.
    private func keep(_ finished: Capture, over window: FloatingCaptureWindow, screen: NSScreen) {
        let entry = HistoryLibrary.shared.add(finished, sourceApp: nil)
        let original = window.imageFrame, screen = window.screen ?? screen
        let frame = ScreenGeometry.floatingFrame(for: finished.pointSize, around: CGPoint(x: original.midX, y: original.midY), in: screen.visibleFrame)
        pin(finished, at: frame, on: screen, historyID: entry?.id)
    }

    /// Opens edit mode. When it ends, the capture floats again with its annotations:
    /// at `returnFrame`'s top-left corner and zoom if given, otherwise in the middle of the screen.
    func edit(
        _ capture: Capture,
        history: EditHistory<AnnotationDocument>? = nil,
        on screen: NSScreen,
        returnFrame: CGRect? = nil,
        historyID: UUID? = nil
    ) {
        let oldSize = history?.current.outputRect.size ?? capture.pointSize
        let editor = EditorWindowController(capture: capture, history: history, screen: screen)
        editor.onClose = { [weak self] closed in self?.editors.removeAll { $0 === closed } }
        editor.onExit = { [weak self] history in
            let size = history.current.outputRect.size
            let visible = screen.visibleFrame
            let frame = returnFrame.map { FloatingLayout.frame($0, resizedFrom: oldSize, to: size) }
                ?? ScreenGeometry.centered(ScreenGeometry.floatingSize(for: size, in: visible), in: visible)
            self?.pin(capture, history: history, at: frame, on: screen, historyID: historyID)
        }
        editors.append(editor)
        editor.show()
    }

    /// 截图翻译 on a capture from history (the clothesline, its preview, the film strip): the
    /// original stays in history, and a kept translation goes in as a new capture.
    func translate(_ entry: HistoryEntry) {
        guard !entry.isRecording, let capture = HistoryLibrary.shared.loadCapture(entry),
              let screen = NSScreen.underMouse
        else { return }
        let frame = ScreenGeometry.centered(capture.pointSize, in: screen.visibleFrame)
        TranslateWindow.show(capture, near: frame, on: screen) { [weak self] finished in
            guard let self else { return }
            let kept = HistoryLibrary.shared.add(finished, sourceApp: nil)
            let visible = screen.visibleFrame
            let size = ScreenGeometry.floatingSize(for: finished.pointSize, in: visible)
            pin(finished, at: ScreenGeometry.centered(size, in: visible), on: screen, historyID: kept?.id)
        }
    }

    /// Captures left where a display used to be come back.
    func screensDidChange() {
        let frames = NSScreen.screens.map(\.frame)
        guard let main = NSScreen.main ?? NSScreen.screens.first else { return }
        for window in windows where !ScreenGeometry.isReachable(window.frame, on: frames) {
            window.setFrame(ScreenGeometry.centered(window.frame.size, in: main.visibleFrame), display: true)
        }
    }
}
