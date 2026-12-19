import AppKit
import PixSnapCore
import PixSnapRender

/// Starts every kind of capture and takes each from what was selected to what's kept. The
/// selecting is `ScreenSelection`'s; finished captures float in `FloatingCaptures`; recordings
/// are `RecordingController`'s.
@MainActor
final class CaptureCoordinator {
    let selection = ScreenSelection()
    let floating = FloatingCaptures()
    let recordings = RecordingController()
    /// The delayed capture's.
    private var countdown: CountdownWindow?
    private var scrollSession: ScrollCaptureSession?
    private var screenObserver: NSObjectProtocol?

    init() {
        // A display was added, removed or rearranged.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.selection.screensDidChange()
                self?.floating.screensDidChange()
            }
        }
    }

    /// Floats a capture from history in the middle of the screen under the cursor; a recording
    /// opens in its player.
    func open(_ entry: HistoryEntry) {
        if entry.isRecording {
            recordings.show(entry)
        } else if let capture = HistoryLibrary.shared.loadCapture(entry) {
            floating.pinInMiddle(capture, historyID: entry.id)
        }
    }

    // MARK: Region

    func startCapture(timing: CaptureTiming = CaptureTiming()) {
        selection.start(timing: timing, onRegion: { [weak self] in self?.finish($0) }, onWindow: { [weak self] in self?.capture($0) })
    }

    /// Development: selects from `image` as if it were the screen.
    func startCapture(over image: CGImage, selecting rect: CGRect?) {
        selection.start(over: image, selecting: rect, onRegion: { [weak self] in self?.finish($0) }, onWindow: { [weak self] in self?.capture($0) })
    }

    /// Cuts the selection out of the frozen screen and floats it exactly where it was taken.
    private func finish(_ region: ScreenSelection.Region) {
        guard region.pixelRect.width >= 1, region.pixelRect.height >= 1,
              let cropped = region.frozen.image.cropping(to: region.pixelRect) else { return }
        let screen = region.screen, sourceApp = region.sourceApp
        let capture = Capture(image: cropped, scale: screen.backingScaleFactor)
        guard AppSettings.shared.autoBeautify != AppSettings.autoBeautifyOff else {
            return floating.keep(capture, sourceApp: sourceApp, at: region.frame, on: screen)
        }
        // 截完自动美化: finished first, then kept and floated centered where it was taken.
        Task {
            guard let style = await BeautifyPresets.automaticStyle(for: capture, sourceApp: sourceApp?.localizedName),
                  let finished = await Task.detached(priority: .userInitiated, operation: {
                      Beautifier.render(capture.image, scale: capture.scale, style: style)
                  }).value else {
                return floating.keep(capture, sourceApp: sourceApp, at: region.frame, on: screen)
            }
            let result = Capture(image: finished, scale: capture.scale)
            let center = CGPoint(x: region.frame.midX, y: region.frame.midY)
            floating.keep(result, sourceApp: sourceApp, at: ScreenGeometry.floatingFrame(for: result.pointSize, around: center, in: screen.visibleFrame),
                          on: screen)
        }
    }

    // MARK: Window

    /// The window under the cursor, by itself.
    func startWindowCapture() {
        guard !selection.isActive, PermissionGuide.ensureScreenCapture() else { return }
        guard let target = WindowDetector.window(at: NSEvent.mouseLocation) else {
            NSSound.beep()
            return
        }
        let sourceApp = NSRunningApplication(processIdentifier: WindowDetector.ownerPID(of: target.id) ?? 0)
        capture(ScreenSelection.Window(id: target.id, frame: target.frame, sourceApp: sourceApp))
    }

    /// Captures one window by itself, finished the way Settings says (shadow, background), and
    /// floats it centered where the window is.
    private func capture(_ window: ScreenSelection.Window) {
        let style = AppSettings.shared.windowCaptureStyle
        let frame = window.frame
        // The screen showing most of the window.
        func overlap(_ screen: NSScreen) -> CGFloat {
            let shared = screen.frame.intersection(frame)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        let screen = NSScreen.screens.max { overlap($0) < overlap($1) } ?? NSScreen.main
        Task {
            do {
                let (image, scale) = try await ScreenCapturer.shared.captureWindow(window.id)
                let finished = WindowBackdrop.render(image, scale: scale, background: style.background, shadow: style.keepsShadow) ?? image
                let capture = Capture(image: finished, scale: scale)
                guard let screen else { return }
                let place = ScreenGeometry.floatingFrame(for: capture.pointSize, around: CGPoint(x: frame.midX, y: frame.midY), in: screen.visibleFrame)
                floating.keep(capture, sourceApp: window.sourceApp, at: place, on: screen)
            } catch {
                NSLog("PixSnap window capture failed: \(error)")
                NSSound.beep()
            }
        }
    }

    // MARK: Full screen

    /// The whole screen under the cursor, at once.
    func startFullScreenCapture() {
        guard !selection.isActive, PermissionGuide.ensureScreenCapture() else { return }
        guard let screen = NSScreen.underMouse else { return }
        let sourceApp = NSWorkspace.shared.frontmostApplication
        Task {
            do {
                let image = try await ScreenCapturer.shared.captureDisplay(screen)
                let capture = Capture(image: image, scale: screen.backingScaleFactor)
                // Floated at half size in the middle, so it doesn't look like the screen itself.
                let visible = screen.visibleFrame
                let size = ScreenGeometry.fitted(capture.pointSize, in: visible, margins: CGSize(width: 80, height: 80), maximumScale: 0.5)
                floating.keep(capture, sourceApp: sourceApp, at: ScreenGeometry.centered(size, in: visible), on: screen)
            } catch {
                NSLog("PixSnap full-screen capture failed: \(error)")
                PermissionGuide.showScreenCaptureAlert()
            }
        }
    }

    // MARK: Delayed

    /// For a delayed capture or a recording.
    private var isCountingDown: Bool { countdown != nil || recordings.isCountingDown }

    /// Select a region first; it stays outlined while a countdown runs beside it (time to open a
    /// menu, hover something, or let an animation get there), then what's in it right then is
    /// captured.
    func startDelayedCapture() {
        guard !isCountingDown else { return }
        selection.start(timing: CaptureTiming(), onRegion: { [weak self] selected in
            let region = selected.frame.integral
            guard region.width >= 1, region.height >= 1 else { return }
            self?.startCountdown(over: region, on: selected.screen, sourceApp: selected.sourceApp)
        })
    }

    /// Development: a delayed capture of `region` (global AppKit coordinates) without selecting it.
    func startDelayedCapture(of region: CGRect) {
        guard let screen = NSScreen.showing(region) else { return }
        startCountdown(over: region, on: screen, sourceApp: nil)
    }

    private func startCountdown(over region: CGRect, on screen: NSScreen, sourceApp: NSRunningApplication?) {
        let outline = RegionFrameWindow(region: region, screen: screen)
        let window = CountdownWindow(seconds: AppSettings.shared.captureDelay, beside: region, on: screen)
        window.onFinish = { [weak self] in
            outline.orderOut(nil)
            self?.countdown = nil
            Task {
                do {
                    let image = try await ScreenCapturer.shared.captureRegion(region, on: screen)
                    self?.floating.keep(Capture(image: image, scale: screen.backingScaleFactor), sourceApp: sourceApp, at: region, on: screen)
                } catch {
                    NSLog("PixSnap delayed capture failed: \(error)")
                    NSSound.beep()
                }
            }
        }
        window.onCancel = { [weak self] in
            outline.orderOut(nil)
            self?.countdown = nil
        }
        countdown = window
        outline.orderFrontRegardless()
        window.start()
    }

    // MARK: Scrolling

    /// A long screenshot: select the region as usual, then scroll its content while PixSnap
    /// stitches it together.
    func startScrollingCapture() {
        guard scrollSession == nil else { return }
        selection.start(timing: CaptureTiming(), onRegion: { [weak self] selected in
            let region = selected.frame.integral
            guard region.width >= 20, region.height >= 40 else { return }
            self?.startScrolling(in: region, on: selected.screen, sourceApp: selected.sourceApp)
        })
    }

    /// Development: a long screenshot of `region` (global AppKit coordinates) without selecting it,
    /// finished after `seconds`, also written to `output` as PNG.
    func startScrollingCapture(in region: CGRect, finishingAfter seconds: Double, writingTo output: URL, autoScrolling: Bool = false) {
        guard let screen = NSScreen.showing(region) else { return }
        let session = startScrolling(in: region, on: screen, sourceApp: nil, writingTo: output)
        if autoScrolling { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { session.toggleAutoScroll() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { session.finishNow() }
    }

    /// Runs the long screenshot over `region`; when it's done, it floats like any capture, shrunk
    /// to fit the screen, and goes into history.
    @discardableResult
    private func startScrolling(in region: CGRect, on screen: NSScreen, sourceApp: NSRunningApplication?, writingTo output: URL? = nil) -> ScrollCaptureSession {
        let session = ScrollCaptureSession(region: region, on: screen)
        session.onFinish = { [weak self] capture in
            self?.scrollSession = nil
            guard let self, let capture else { return }
            if let output, let png = ImageExporter.pngData(for: capture) { try? png.write(to: output) }
            // Its top where the region's top was, as tall as the screen allows.
            let frame = ScreenGeometry.floatingFrame(for: capture.pointSize, centerX: region.midX, top: region.maxY, in: screen.visibleFrame)
            floating.keep(capture, sourceApp: sourceApp, at: frame, on: screen)
        }
        scrollSession = session
        session.start()
        return session
    }

    // MARK: Recording

    /// Starts a screen recording (select a region or click a window first), or stops the one running.
    func toggleRecording() {
        guard !recordings.advance(), !isCountingDown else { return }
        selection.start(timing: CaptureTiming(), onRegion: { [weak self] selected in
            let region = selected.frame.integral
            guard region.width >= 16, region.height >= 16 else { return }
            self?.recordings.setUp(in: region, on: selected.screen)
        })
    }
}
