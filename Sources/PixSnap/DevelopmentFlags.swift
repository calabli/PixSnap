import AppKit
import PixSnapCore
import PixSnapRender

/// Runs what the command line asked for at launch (docs/DEVELOPMENT.md lists the flags): opening
/// windows on given files, and making captures and recordings without anyone at the mouse.
@MainActor
struct DevelopmentFlags {
    let coordinator: CaptureCoordinator
    let notch: NotchController
    let settingsWindow: SettingsWindowController
    /// Starts a capture as its shortcut would.
    let start: (CaptureAction) -> Void

    private let arguments = LaunchArguments.current

    init(coordinator: CaptureCoordinator, notch: NotchController, settingsWindow: SettingsWindowController,
         start: @escaping (CaptureAction) -> Void) {
        self.coordinator = coordinator
        self.notch = notch
        self.settingsWindow = settingsWindow
        self.start = start
    }

    /// Returns the benchmark if one was asked for: it has to be kept while it runs.
    func run() -> CaptureBenchmark? {
        openImages()
        openWindows()
        capture()
        record()
        return benchmark()
    }

    /// `--edit <image>` opens an image in the annotation editor; `--pin <image>` floats it on screen
    /// (`--pinned`: pinned there); `--overlay <image>` selects from it as if it were the screen.
    private func openImages() {
        if let capture = image(after: "--edit"), let screen = NSScreen.main { coordinator.floating.edit(capture, on: screen) }
        if let capture = image(after: "--pin"), let window = coordinator.floating.pinInMiddle(capture) { use(window) }
        if let capture = image(after: "--overlay") {
            coordinator.startCapture(over: capture.image, selecting: arguments.rect(after: "--selection"))
        }
        // `--history-add <image>`: into history, as if it had just been captured.
        if let capture = image(after: "--history-add") {
            HistoryLibrary.shared.add(capture, sourceApp: NSWorkspace.shared.frontmostApplication)
        }
        // 截图翻译 on the newest capture in history, as its menus do.
        if arguments.contains("--translate-newest"), let newest = HistoryLibrary.shared.recent(limit: 1).first {
            coordinator.floating.translate(newest)
        }
        // `--beautify-samples <image> <folder>`: 美化's guess for the image, and every style written to the folder.
        if let image = arguments.file(after: "--beautify-samples"),
           let folder = arguments.file(after: "--beautify-samples", position: 2, isDirectory: true) {
            writeBeautifySamples(imageAt: image, to: folder)
        }
    }

    private func image(after flag: String) -> Capture? {
        arguments.file(after: flag).flatMap(Capture.init(contentsOf:))
    }

    /// What else was asked of the image `--pin` floated.
    private func use(_ window: FloatingCaptureWindow) {
        if arguments.contains("--pinned") { window.setPinned(true) }
        if arguments.contains("--bar") { window.showBar() }
        let actions: [(String, FloatingAction)] = [("--select-text", .selectText), ("--bigbang", .bigBang), ("--beautify", .beautify),
                                                   ("--translate", .translate), ("--airdrop", .airDrop)]
        for (flag, action) in actions where arguments.contains(flag) { window.perform(action) }
    }

    /// Prints 美化's guess for an image file, writes every style to `folder` as PNG, then quits.
    private func writeBeautifySamples(imageAt url: URL, to folder: URL) {
        guard let capture = Capture(contentsOf: url) else { return }
        Task {
            let signals = await ContentAnalyzer.signals(for: capture.image, sourceApp: nil)
            let kind = ContentClassifier.classify(signals)
            print("\(url.lastPathComponent): \(kind.title) — lines \(signals.lines.count), code \(String(format: "%.2f", ContentClassifier.codeScore(signals.lines))), "
                + "text \(String(format: "%.2f", signals.textCoverage)), flat \(String(format: "%.2f", signals.flatness)), "
                + "conc \(String(format: "%.2f", signals.concentration)), bright \(String(format: "%.2f", signals.brightness)), "
                + "chat \(ContentClassifier.looksLikeChat(signals)), accent \(signals.accent)")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let stem = url.deletingPathExtension().lastPathComponent
            for (index, style) in BeautifyStyle.choices(for: kind, signals).enumerated() {
                guard let image = Beautifier.render(capture.image, scale: capture.scale, style: style),
                      let png = ImageExporter.pngData(for: Capture(image: image, scale: capture.scale)) else { continue }
                try? png.write(to: folder.appendingPathComponent("\(stem)-\(index)-\(style.name).png"))
            }
            exit(0)
        }
    }

    private func openWindows() {
        if arguments.contains("--settings") { settingsWindow.show() }
        if arguments.contains("--check-update") { Updater.shared.check(userInitiated: true) }
        // `--clothesline` opens the clothesline; add `--preview` to also preview the newest photo,
        // `--basket` to open the laundry basket, or `--throw` to throw the newest photo into it.
        if arguments.contains("--clothesline") {
            notch.openOnScreenUnderMouse(previewingNewest: arguments.contains("--preview"), openingBasket: arguments.contains("--basket"),
                                         throwingNewest: arguments.contains("--throw"), searching: arguments.value(after: "--search"),
                                         olderBy: arguments.number(after: "--older").map { Int($0) } ?? 0)
        }
        // `--guide <video.mp4> [--guide-export <folder>]`: 图文教程 for a recording, optionally exported straight away.
        if let video = arguments.file(after: "--guide") {
            GuideWindow.show(video: video, exportTo: arguments.file(after: "--guide-export", isDirectory: true))
        }
        // `--studio <video.mp4>`: 精修 for a recording (its timeline beside it, if any), with
        // `--studio-export <file>`, `--studio-preset wechat` and `--studio-edit` if wanted.
        if let video = arguments.file(after: "--studio") {
            StudioWindow.show(video: video, exportTo: arguments.file(after: "--studio-export"),
                              preset: arguments.value(after: "--studio-preset").flatMap(ExportPreset.init(rawValue:)), edit: studioEdit())
        }
    }

    /// `--studio-edit 2-4:0,6-10:4`: 2–4 s cut, 6–10 s at 4×.
    private func studioEdit() -> VideoEdit {
        var edit = VideoEdit()
        for item in arguments.value(after: "--studio-edit")?.split(separator: ",") ?? [] {
            let parts = item.split { $0 == "-" || $0 == ":" }.compactMap { Double($0) }
            if parts.count == 3 { edit.apply(.init(start: parts[0], end: parts[1], speed: parts[2])) }
        }
        return edit
    }

    /// Regions are in global AppKit coordinates.
    private func capture() {
        // `--capture region|fullScreen|scrolling|delayed|window|recording` starts that capture, as its shortcut would.
        if let action = arguments.value(after: "--capture").flatMap(CaptureAction.init(rawValue:)) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { start(action) }
        }
        // `--delayed-capture x,y,w,h`: the countdown and capture over that region.
        if let region = arguments.rect(after: "--delayed-capture") { coordinator.startDelayedCapture(of: region) }
        // `--scroll-capture x,y,w,h seconds output.png`: a long screenshot of that region, finished
        // after `seconds` and written to `output.png`; with `--auto`, scrolling by itself.
        if let region = arguments.rect(after: "--scroll-capture"), let output = arguments.file(after: "--scroll-capture", position: 3) {
            coordinator.startScrollingCapture(in: region, finishingAfter: arguments.number(after: "--scroll-capture", position: 2) ?? 5,
                                              writingTo: output, autoScrolling: arguments.contains("--auto"))
        }
    }

    private func record() {
        // `--recording-setup x,y,w,h`: the panel before recording, for that region; with
        // `--auto-start seconds`, starts it and stops that long into the recording.
        if let region = arguments.rect(after: "--recording-setup") {
            coordinator.recordings.setUp(of: region, autoStart: arguments.number(after: "--auto-start"))
        }
        // `--record x,y,w,h seconds [out.gif]`: records that region for that long, and exports a GIF
        // too if a path is given.
        if let region = arguments.rect(after: "--record") {
            let gif = arguments.file(after: "--record", position: 3).flatMap { $0.pathExtension == "gif" ? $0 : nil }
            coordinator.recordings.record(region, for: arguments.number(after: "--record", position: 2) ?? 3, gif: gif)
        }
    }

    /// `--benchmark-capture [runs] [--benchmark-output <file>]`
    private func benchmark() -> CaptureBenchmark? {
        guard arguments.contains("--benchmark-capture") else { return nil }
        let output = arguments.file(after: "--benchmark-output")
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("pixsnap-benchmark.txt")
        let runs = arguments.number(after: "--benchmark-capture").map { Int($0) } ?? 10
        let benchmark = CaptureBenchmark(coordinator: coordinator, runs: runs, outputURL: output)
        benchmark.start()
        return benchmark
    }
}
