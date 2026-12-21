import AppKit
import PixSnapCore

/// The bottom of 精修: how it's going, 图文教程, and exporting for a preset.
@MainActor
final class StudioExportBar: NSStackView {
    var onGuide: (() -> Void)?
    var onExport: (() -> Void)?

    /// Set from outside, only for this window; chosen here, remembered for the next.
    var preset = StudioPreferences.preset {
        didSet { selectPreset() }
    }
    var status: String {
        get { statusLabel.stringValue }
        set { statusLabel.stringValue = newValue }
    }
    /// There's something to export. While an export is going on, another still has to wait.
    var canExport = false {
        didSet { updateExportButton() }
    }
    private var isExporting = false {
        didSet { updateExportButton() }
    }

    private let spinner = NSProgressIndicator()
    private let statusLabel = NSTextField(labelWithString: "")
    private let guideButton = NSButton(title: "图文教程", target: nil, action: nil)
    private let presetPopup = NSPopUpButton()
    private let exportButton = NSButton(title: "导出视频…", target: nil, action: nil)

    /// `steps`: how many 图文教程 would have.
    init(steps: Int) {
        super.init(frame: .zero)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        guideButton.target = self
        guideButton.action = #selector(guideClicked)
        guideButton.bezelStyle = .rounded
        guideButton.title = steps > 0 ? "图文教程（\(steps) 步）" : "图文教程"
        guideButton.isEnabled = steps > 0
        guideButton.toolTip = steps > 0 ? "每次点击一步，自动配图和标题，导出长图或 Markdown" : "这段录屏没有记录到点击，做不了图文教程"
        presetPopup.addItems(withTitles: ExportPreset.allCases.map(\.title))
        presetPopup.target = self
        presetPopup.action = #selector(presetChanged)
        presetPopup.toolTip = "导出成什么样：原尺寸最清楚；发微信会压到 25 MB 以内；GIF 不带声音"
        selectPreset()
        exportButton.target = self
        exportButton.action = #selector(exportClicked)
        exportButton.keyEquivalent = "\r"
        exportButton.isEnabled = false
        for view in [spinner, statusLabel, NSView(), guideButton, presetPopup, exportButton] { addArrangedSubview(view) }
        spacing = 8
        edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 12, right: 16)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func exportStarted() {
        isExporting = true
        spinner.startAnimation(nil)
        status = "正在导出…"
    }

    func exportEnded(_ message: String) {
        status = message
        spinner.stopAnimation(nil)
        isExporting = false
    }

    private func updateExportButton() {
        exportButton.isEnabled = canExport && !isExporting
    }

    private func selectPreset() {
        presetPopup.selectItem(at: ExportPreset.allCases.firstIndex(of: preset) ?? 0)
    }

    @objc private func presetChanged() {
        preset = ExportPreset.allCases[max(0, presetPopup.indexOfSelectedItem)]
        StudioPreferences.preset = preset
    }

    @objc private func guideClicked() { onGuide?() }
    @objc private func exportClicked() { onExport?() }
}
