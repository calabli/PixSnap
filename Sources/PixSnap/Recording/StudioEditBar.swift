import AppKit
import PixSnapCore

/// Under 精修's track: what's selected on it, and what can be done with that.
@MainActor
final class StudioEditBar: NSStackView {
    /// The selected stretch is to play at this speed: 0 cuts it out, nil puts it back as it was.
    var onChange: ((Double?) -> Void)?

    private let label = NSTextField(labelWithString: "")
    private let cutButton = NSButton(title: "剪掉", target: nil, action: nil)
    private let speedButton = NSButton(title: "加速 4×", target: nil, action: nil)
    private let restoreButton = NSButton(title: "恢复原样", target: nil, action: nil)

    init() {
        super.init(frame: .zero)
        for (button, action) in [(cutButton, #selector(cutClicked)), (speedButton, #selector(speedClicked)), (restoreButton, #selector(restoreClicked))] {
            button.target = self
            button.action = action
            button.bezelStyle = .rounded
            button.controlSize = .small
        }
        cutButton.keyEquivalent = "\u{8}"
        cutButton.toolTip = "把选中的这段去掉（⌫）"
        speedButton.toolTip = "选中的这段快放 4 倍，不出声——等加载、等进度条时用"
        restoreButton.toolTip = "选中的这段恢复成原来的样子"
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for view in [label, NSView(), cutButton, speedButton, restoreButton] { addArrangedSubview(view) }
        spacing = 6
        edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.14, alpha: 1).cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(selection: ClosedRange<Double>?, edit: VideoEdit, duration: Double) {
        for button in [cutButton, speedButton, restoreButton] { button.isEnabled = selection != nil }
        label.stringValue = Self.text(selection: selection, edit: edit, duration: duration)
    }

    static func text(selection: ClosedRange<Double>?, edit: VideoEdit, duration: Double) -> String {
        if let selection {
            return String(format: "选中 %@ – %@（%.1f 秒）", clock(selection.lowerBound), clock(selection.upperBound),
                          selection.upperBound - selection.lowerBound)
        }
        if edit.changes.isEmpty { return "在轨道上拖选一段，可以剪掉或加速；点一下跳到那里。" }
        let edited = edit.editedDuration(of: duration)
        return String(format: "成片 %@，比原来短 %.1f 秒。", clock(edited), duration - edited)
    }

    private static func clock(_ t: Double) -> String {
        String(format: "%d:%04.1f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60))
    }

    @objc private func cutClicked() { onChange?(0) }
    @objc private func speedClicked() { onChange?(4) }
    @objc private func restoreClicked() { onChange?(nil) }
}
