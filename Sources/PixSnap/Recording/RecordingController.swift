import AppKit
import PixSnapCore

/// A recording from its region to its result: the setup panel, 讲解's countdown, the recording
/// itself, then history and the window it's shown in.
@MainActor
final class RecordingController {
    /// The panel before a recording, while it's open.
    private var setupPanel: RecordingSetupPanel?
    private var countdown: CountdownWindow?
    private var session: RecordingSession?
    private var results: [RecordingResultWindow] = []
    private var isQuitting = false

    var isRecording: Bool { session != nil }
    var isCountingDown: Bool { countdown != nil }

    /// The recording shortcut while one is under way: stops it, or starts it from the setup panel.
    /// False if there's nothing to go on with, so a region is to be selected first.
    func advance() -> Bool {
        if let session {
            session.stop()
            return true
        }
        if let setupPanel {
            setupPanel.start()
            return true
        }
        return false
    }

    /// The setup panel first (普通 or 讲解, sound, camera), then — after a countdown in 讲解 — the recording.
    func setUp(in region: CGRect, on screen: NSScreen) {
        let outline = RegionFrameWindow(region: region, screen: screen)
        let panel = RecordingSetupPanel(region: region, on: screen)
        panel.onCancel = { [weak self] in
            outline.orderOut(nil)
            self?.setupPanel = nil
        }
        panel.onStart = { [weak self] in
            guard let self else { return }
            setupPanel = nil
            let camera = panel.cameraBubble
            guard AppSettings.shared.recordsTutorial else {
                outline.orderOut(nil)
                start(in: region, on: screen, tutorial: false, camera: camera)
                return
            }
            let countdown = CountdownWindow(seconds: 3, beside: region, on: screen)
            countdown.onFinish = { [weak self] in
                outline.orderOut(nil)
                self?.countdown = nil
                self?.start(in: region, on: screen, tutorial: true, camera: camera)
            }
            countdown.onCancel = { [weak self] in
                outline.orderOut(nil)
                camera?.close()
                self?.countdown = nil
            }
            self.countdown = countdown
            countdown.start()
        }
        setupPanel = panel
        outline.orderFrontRegardless()
        panel.show()
    }

    private func start(in region: CGRect, on screen: NSScreen, tutorial: Bool = false, camera: CameraBubble? = nil) {
        let session = RecordingSession(region: region, on: screen, tutorial: tutorial, camera: camera)
        let sourceApp = NSWorkspace.shared.frontmostApplication
        session.onFinish = { [weak self] result in
            guard let self else { return }
            self.session = nil
            guard let (url, duration) = result else { return }
            let size = recordingPixelSize(points: region.size, scale: screen.backingScaleFactor)
            // Into history (and onto the clothesline) like a screenshot.
            let entry = HistoryLibrary.shared.addRecording(url, duration: duration, pixelSize: size, scale: screen.backingScaleFactor,
                                                           sourceApp: sourceApp)
            let video = entry.flatMap { HistoryLibrary.shared.videoURL(for: $0) } ?? url
            guard !isQuitting else {
                if entry == nil { Self.keepInSaveFolder(video) }
                return
            }
            if tutorial {
                // Straight into 精修 (and the guide), where the zooms, pointer and keys go on.
                StudioWindow.show(video: video, on: screen)
                if AppSettings.shared.opensGuideAfterTutorial { GuideWindow.show(video: video) }
                return
            }
            show(video, duration: duration, pixelSize: size, near: region, on: screen, historyID: entry?.id)
        }
        session.onFailure = { [weak self] message in
            // Quitting doesn't wait for an answer.
            guard let self, !isQuitting else { return }
            // Once the session is over, so the alert doesn't hold it open; and not through the main
            // queue, which would stand still until it's answered.
            RunLoop.main.perform { MainActor.assumeIsolated { Self.showFailure(message) } }
        }
        self.session = session
        Task { await session.start() }
    }

    private static func showFailure(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "这次录屏没有成功"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "好")
        NSApp.activate()
        alert.runModal()
    }

    // MARK: Results

    /// A recording from history, in the middle of the screen under the cursor.
    func show(_ entry: HistoryEntry) {
        guard let duration = entry.recordingDuration, let video = HistoryLibrary.shared.videoURL(for: entry),
              let screen = NSScreen.underMouse else { return }
        let size = CGSize(width: CGFloat(entry.pixelWidth) / entry.scale, height: CGFloat(entry.pixelHeight) / entry.scale)
        show(video, duration: duration, pixelSize: CGSize(width: entry.pixelWidth, height: entry.pixelHeight),
             near: ScreenGeometry.centered(size, in: screen.visibleFrame), on: screen, historyID: entry.id)
    }

    private func show(_ video: URL, duration: Double, pixelSize: CGSize, near region: CGRect, on screen: NSScreen, historyID: UUID?) {
        let window = RecordingResultWindow(video: video, duration: duration, pixelSize: pixelSize, near: region, on: screen, historyID: historyID)
        window.onClosed = { [weak self] closed in self?.results.removeAll { $0 === closed } }
        results.append(window)
        window.orderFrontRegardless()
    }

    // MARK: Quitting

    /// Stops the recording that's running, if any, and returns when it's been kept.
    func finishBeforeQuitting() async {
        guard let session else { return }
        isQuitting = true
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let keep = session.onFinish
            session.onFinish = { result in
                keep(result)
                done.resume()
            }
            session.stop()
        }
    }

    /// With history off there's no window to save it from any more, so it goes where saved
    /// recordings do.
    private static func keepInSaveFolder(_ video: URL) {
        let folder = ImageExporter.saveFolder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = CaptureFileNamer.uniqueURL(in: folder, for: Date(), label: CaptureFileNamer.recordingLabel, pathExtension: video.pathExtension)
            try FileManager.default.moveItem(at: video, to: url)
        } catch {
            NSLog("PixSnap could not save a recording while quitting: \(error)")
        }
    }

    // MARK: Development

    /// The setup panel for `region` (global AppKit coordinates), as if just selected. With
    /// `autoStart`, presses 开始录制 a second later and stops that many seconds into the recording.
    func setUp(of region: CGRect, autoStart: Double? = nil) {
        guard let screen = NSScreen.showing(region) else { return }
        setUp(in: region, on: screen)
        guard let seconds = autoStart else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.setupPanel?.start()
            let countdown = AppSettings.shared.recordsTutorial ? 3.5 : 0.5
            DispatchQueue.main.asyncAfter(deadline: .now() + countdown + seconds) { [weak self] in self?.session?.stop() }
        }
    }

    /// Records `region` (global AppKit coordinates) for `seconds` without selecting it, and if
    /// `gif` is given, also exports the result there.
    func record(_ region: CGRect, for seconds: Double, gif: URL?) {
        guard let screen = NSScreen.showing(region) else { return }
        start(in: region, on: screen)
        if let gif, let session {
            let show = session.onFinish
            // Exported before it's shown: keeping it in history moves the video.
            session.onFinish = { result in
                guard let (url, duration) = result else { return show(result) }
                Task {
                    do { try await GIFExporter.export(url, duration: duration, to: gif) } catch { NSLog("PixSnap GIF export failed: \(error)") }
                    show(result)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in self?.session?.stop() }
    }
}
