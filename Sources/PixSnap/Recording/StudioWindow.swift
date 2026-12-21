@preconcurrency import AVFoundation
import AppKit
import PixSnapCore
import PixSnapRender
import UniformTypeIdentifiers

/// 精修: a recording played with its finish applied live, zooming in where it was clicked
/// (`ZoomPlan`, from the timeline saved beside it) on a background with room, rounded corners and a
/// shadow (`RecordingFinisher`). The track under the picture shows the zooms, clicks and keys:
/// drag across it to cut a stretch out or speed it up, click a zoom to switch it off. The controls
/// change it as it plays; 导出 writes it for a preset. The recording itself stays as it was.
///
/// What's done to the recording is a `StudioState`; the window changes it as its parts ask, shows
/// and saves the result, and has `StudioPlayback` play it.
@MainActor
final class StudioWindow: NSWindow {
    private static var open: [StudioWindow] = []

    /// Opens 精修 for the recording at `video` (its timeline, if any, is beside it); with
    /// `exportTo`, exports there straight away (`--studio-export`).
    static func show(video: URL, exportTo: URL? = nil, preset: ExportPreset? = nil, edit: VideoEdit = VideoEdit(), on screen: NSScreen? = nil) {
        if let existing = open.first(where: { $0.video == video }) {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let window = StudioWindow(video: video, overriding: edit)
        open.append(window)
        window.center()
        // On the screen it was recorded on, not wherever the menu bar is.
        if let visible = screen?.visibleFrame {
            var frame = window.frame
            frame.size.width = min(frame.width, visible.width)
            frame.size.height = min(frame.height, visible.height)
            frame.origin = CGPoint(x: visible.midX - frame.width / 2, y: visible.midY - frame.height / 2)
            window.setFrame(frame, display: false)
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        window.exportOnLoad = exportTo
        if let preset { window.exportBar.preset = preset }
        window.load()
    }

    private let video: URL
    private let asset: AVURLAsset
    private var state: StudioState {
        didSet { playback.state = state }
    }
    private let playback: StudioPlayback
    private let overlay = MosaicOverlayView()
    private let track = StudioTrackView()
    private let editBar = StudioEditBar()
    private let inspector: StudioInspector
    private let exportBar: StudioExportBar
    private var selection: ClosedRange<Double>?
    private var pendingRefinish: Task<Void, Never>?
    private var exportOnLoad: URL?
    private var isClosed = false

    /// `override`: `--studio-edit`'s edit, if any, in place of the cuts made last time.
    private init(video: URL, overriding override: VideoEdit) {
        self.video = video
        asset = AVURLAsset(url: video)
        var state = StudioState(timeline: JSONFile.read(RecordingTimeline.self, from: TimelineRecorder.url(forVideo: video)),
                                style: StudioPreferences.style())
        state.removesKeyNoise = StudioPreferences.removesKeyNoise
        state.project = JSONFile.read(StudioProject.self, from: StudioProject.url(forVideo: video)) ?? StudioProject()
        if !override.changes.isEmpty { state.edit = override }
        self.state = state
        playback = StudioPlayback(asset: asset, state: state)
        inspector = StudioInspector(state: state)
        exportBar = StudioExportBar(steps: state.timeline.map { StepGuide.steps(from: $0).count } ?? 0)
        super.init(contentRect: CGRect(x: 0, y: 0, width: 1180, height: 760), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                   backing: .buffered, defer: false)
        title = "精修"
        isReleasedWhenClosed = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        contentMinSize = CGSize(width: 900, height: 560)
        contentView = makeContent()
        connect()
        track.timeline = state.timeline
        select(nil)
        showState()
    }

    override func close() {
        isClosed = true
        playback.close()
        pendingRefinish?.cancel()
        super.close()
        Self.open.removeAll { $0 === self }
    }

    private func makeContent() -> NSView {
        let content = NSView(), player = playback.view
        for view in [player, overlay, track, editBar, inspector, exportBar] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            player.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            player.topAnchor.constraint(equalTo: content.topAnchor),
            player.bottomAnchor.constraint(equalTo: track.topAnchor),
            player.trailingAnchor.constraint(equalTo: inspector.leadingAnchor),
            overlay.leadingAnchor.constraint(equalTo: player.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: player.trailingAnchor),
            overlay.topAnchor.constraint(equalTo: player.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: player.bottomAnchor),
            track.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            track.trailingAnchor.constraint(equalTo: inspector.leadingAnchor),
            track.heightAnchor.constraint(equalToConstant: 164),
            track.bottomAnchor.constraint(equalTo: editBar.topAnchor),
            editBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            editBar.trailingAnchor.constraint(equalTo: inspector.leadingAnchor),
            editBar.heightAnchor.constraint(equalToConstant: 34),
            editBar.bottomAnchor.constraint(equalTo: exportBar.topAnchor),
            inspector.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            inspector.topAnchor.constraint(equalTo: content.topAnchor),
            inspector.widthAnchor.constraint(equalToConstant: 280),
            exportBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            exportBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            exportBar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            exportBar.heightAnchor.constraint(equalToConstant: 48),
        ])
        return content
    }

    private func connect() {
        playback.onTime = { [weak self] time in self?.showPlayhead(time) }
        // Boxes show when it stops.
        playback.onPlayingChanged = { [weak self] in self?.updateOverlay() }
        playback.onFinished = { [weak self] in self?.finishApplied() }
        track.onSeek = { [weak self] t in self?.seek(to: t) }
        track.onSelect = { [weak self] range in self?.select(range) }
        track.onToggleZoom = { [weak self] clicks in self?.toggleZoom(clicks) }
        track.onSelectMosaic = { [weak self] id in self?.selectMosaic(id) }
        overlay.onCreate = { [weak self] rect in self?.addMosaic(rect) }
        overlay.onChange = { [weak self] region in self?.mosaicChanged(region) }
        overlay.onSelect = { [weak self] id in self?.track.selectedMosaic = id }
        overlay.onDelete = { [weak self] id in self?.deleteMosaic(id) }
        editBar.onChange = { [weak self] speed in self?.changeSelection(toSpeed: speed) }
        inspector.onStyle = { [weak self] style in self?.styleChanged(style) }
        inspector.onRemovesKeyNoise = { [weak self] removes in self?.keyNoiseChanged(removes) }
        inspector.onAddMosaic = { [weak self] in self?.startDrawingMosaic() }
        exportBar.onGuide = { [weak self] in self.map { GuideWindow.show(video: $0.video) } }
        exportBar.onExport = { [weak self] in self?.chooseExport() }
    }

    // MARK: State

    private func showState() {
        inspector.show(state)
        track.zooms = state.zooms
        track.edit = state.edit
        track.mosaics = state.mosaics
        updateOverlay()
    }

    /// Kept beside the recording; nothing done leaves no file.
    private func saveProject() {
        let url = StudioProject.url(forVideo: video), project = state.project
        if project.isEmpty {
            try? FileManager.default.removeItem(at: url)
        } else {
            JSONFile.write(project, to: url)
        }
    }

    private func styleChanged(_ style: RecordingFinisher.Style) {
        state.style = style
        StudioPreferences.save(style)
        showState()
        playback.refinish()
    }

    private func keyNoiseChanged(_ removes: Bool) {
        state.removesKeyNoise = removes
        StudioPreferences.removesKeyNoise = removes
        playback.requiet()
    }

    // MARK: Playing

    private func load() {
        exportBar.status = "正在读取录屏…"
        Task {
            if let videoTrack = try? await asset.loadTracks(withMediaType: .video).first, let size = try? await videoTrack.load(.naturalSize) {
                state.videoSize = size
                if let timeline = state.timeline, timeline.width > 0 { state.pixelsPerPoint = max(1, size.width / timeline.width) }
            }
            state.duration = (try? await asset.load(.duration).seconds) ?? 0
            guard !isClosed else { return }
            guard state.duration > 0 else {
                NSLog("PixSnap could not read the recording at \(video.path)")
                exportBar.status = "读不了这段录屏，文件可能损坏或已被移走。"
                return
            }
            track.duration = max(state.duration, 0.1)
            select(nil)
            playback.start()
        }
    }

    private func finishApplied() {
        updateOverlay()
        exportBar.canExport = true
        if exportBar.status.hasPrefix("正在读取") {
            exportBar.status = "边播放边看效果；在下面的轨道上拖选一段可以剪掉或加速。"
        }
        if let url = exportOnLoad {
            exportOnLoad = nil
            export(to: url)
        }
    }

    private func showPlayhead(_ playerTime: Double) {
        guard playerTime.isFinite else { return }
        track.playhead = state.edit.originalTime(playerTime, duration: state.duration)
        updateOverlay()
    }

    private func seek(to t: Double) {
        playback.seek(to: t)
        track.playhead = t
    }

    // MARK: Track

    private func select(_ range: ClosedRange<Double>?) {
        selection = range
        editBar.show(selection: range, edit: state.edit, duration: state.duration)
    }

    /// 0 cuts the selected stretch out; nil puts it back as it was.
    private func changeSelection(toSpeed speed: Double?) {
        guard let range = selection else { return }
        if let speed {
            state.edit.apply(.init(start: range.lowerBound, end: range.upperBound, speed: speed))
        } else {
            state.edit.clear(from: range.lowerBound, to: range.upperBound)
        }
        track.edit = state.edit
        track.clearSelection()
        saveProject()
        playback.rebuild(at: range.lowerBound)
    }

    private func toggleZoom(_ clicks: [Double]) {
        state.toggleZoom(clicks)
        saveProject()
        showState()
        playback.refinish()
    }

    // MARK: Mosaic

    /// The boxes showing where the player is paused; none while it plays.
    private func updateOverlay() {
        let paused = playback.isPaused
        overlay.videoRect = overlay.convert(playback.view.videoBounds, from: playback.view)
        overlay.outputSize = state.outputSize
        overlay.placement = RecordingFinisher.Placement(video: state.videoSize, scale: state.pixelsPerPoint, style: state.style,
                                                        plan: playback.plan, time: playback.time)
        let showing = paused ? state.mosaics.filter { $0.isShowing(at: track.playhead) } : []
        if overlay.regions != showing { overlay.regions = showing }
        if !paused, overlay.drawing { overlay.drawing = false }
    }

    private func startDrawingMosaic() {
        playback.pause()
        overlay.drawing = true
        makeFirstResponder(overlay)
        updateOverlay()
    }

    private func addMosaic(_ rect: CGRect) {
        let span = selection ?? 0 ... state.duration
        let region = MosaicRegion(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height,
                                  start: span.lowerBound, end: span.upperBound).clamped()
        state.mosaics.append(region)
        overlay.selected = region.id
        track.selectedMosaic = region.id
        mosaicsChanged()
    }

    private func mosaicChanged(_ region: MosaicRegion) {
        guard let index = state.mosaics.firstIndex(where: { $0.id == region.id }) else { return }
        state.mosaics[index] = region
        mosaicsChanged()
    }

    private func deleteMosaic(_ id: UUID) {
        state.mosaics.removeAll { $0.id == id }
        overlay.selected = nil
        track.selectedMosaic = nil
        mosaicsChanged()
    }

    private func selectMosaic(_ id: UUID) {
        guard let region = state.mosaics.first(where: { $0.id == id }) else { return }
        playback.pause()
        overlay.selected = id
        track.selectedMosaic = id
        if !region.isShowing(at: track.playhead) { seek(to: region.start) }
        makeFirstResponder(overlay)
    }

    /// Shown and saved now; the picture follows a moment later, so dragging stays smooth.
    private func mosaicsChanged() {
        showState()
        saveProject()
        pendingRefinish?.cancel()
        pendingRefinish = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            playback.refinish()
        }
    }

    // MARK: Exporting

    private func chooseExport() {
        let panel = NSSavePanel(), preset = exportBar.preset
        panel.title = "导出精修后的录屏"
        panel.allowedContentTypes = [preset == .gif ? .gif : .mpeg4Movie]
        panel.canCreateDirectories = true
        panel.directoryURL = AppSettings.shared.saveFolder
        let name = video.deletingPathExtension().lastPathComponent
        panel.nameFieldStringValue = "\(name.hasPrefix("PixSnap") ? name : "PixSnap 录屏") 精修.\(preset.fileExtension)"
        panel.beginSheetModal(for: self) { [weak self] response in
            MainActor.assumeIsolated {
                guard response == .OK, let url = panel.url else { return }
                self?.export(to: url)
            }
        }
    }

    private func export(to url: URL) {
        exportBar.exportStarted()
        let state = state, preset = exportBar.preset
        Task {
            do {
                let bytes = try await StudioExporter.export(asset, state, preset: preset, to: url) { self.exportBar.status = $0 }
                exportBar.exportEnded("已导出到“\(url.deletingLastPathComponent().lastPathComponent)”，\(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))")
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                NSLog("PixSnap could not export a finished recording: \(error)")
                exportBar.exportEnded("导出失败：\(error.localizedDescription)")
            }
        }
    }
}
