import AppKit
import PixSnapCore
import PixSnapRender

/// The controls at 精修's right: zoom, pointer and keys, background, mosaic, sound.
@MainActor
final class StudioInspector: NSView {
    /// The style as the controls now have it.
    var onStyle: ((RecordingFinisher.Style) -> Void)?
    var onRemovesKeyNoise: ((Bool) -> Void)?
    var onAddMosaic: (() -> Void)?

    private let zoomBox = NSButton(checkboxWithTitle: "点击时自动放大", target: nil, action: nil)
    private let scaleSlider = NSSlider(value: 2, minValue: 1.5, maxValue: 3, target: nil, action: nil)
    private let holdSlider = NSSlider(value: 1.5, minValue: 0.5, maxValue: 4, target: nil, action: nil)
    private let zoomInfo = StudioInspector.note()
    private let clickBox = NSButton(checkboxWithTitle: "点击效果", target: nil, action: nil)
    private let haloBox = NSButton(checkboxWithTitle: "鼠标光晕", target: nil, action: nil)
    private let keysBox = NSButton(checkboxWithTitle: "显示按键（写出 Command 等）", target: nil, action: nil)
    private let backgroundPopup = NSPopUpButton()
    private let paddingSlider = NSSlider(value: 48, minValue: 0, maxValue: 120, target: nil, action: nil)
    private let radiusSlider = NSSlider(value: 14, minValue: 0, maxValue: 30, target: nil, action: nil)
    private let mosaicButton = NSButton(title: "添加打码框", target: nil, action: nil)
    private let mosaicInfo = StudioInspector.note()
    private let keyNoiseBox = NSButton(checkboxWithTitle: "去掉键盘声", target: nil, action: nil)
    private var valueLabels: [NSSlider: NSTextField] = [:]

    init(state: StudioState) {
        super.init(frame: .zero)
        for box in [zoomBox, clickBox, haloBox, keysBox] {
            box.target = self
            box.action = #selector(styleChanged)
        }
        backgroundPopup.addItems(withTitles: StudioPreferences.backgrounds.map(\.name))
        backgroundPopup.target = self
        backgroundPopup.action = #selector(styleChanged)
        mosaicButton.target = self
        mosaicButton.action = #selector(mosaicClicked)
        mosaicButton.bezelStyle = .rounded
        keyNoiseBox.target = self
        keyNoiseBox.action = #selector(keyNoiseChanged)
        keyNoiseBox.state = state.removesKeyNoise ? .on : .off
        let typed = state.timeline?.typing.isEmpty == false
        keyNoiseBox.isEnabled = typed
        keyNoiseBox.toolTip = typed ? "按键的那一瞬间把麦克风压低，打字的咔嗒声几乎听不到，说话不受影响"
            : "这段录屏没有记录按键时间（更新到这一版之前录的，或没有打字），用不了"

        let backgroundRow = NSStackView(views: [NSTextField(labelWithString: "背景"), backgroundPopup])
        backgroundRow.spacing = 8
        let radiusRow = row("圆角", radiusSlider)
        let stack = NSStackView(views: [
            heading("放大"), zoomBox, row("倍数", scaleSlider), row("停留", holdSlider), zoomInfo,
            heading("鼠标和按键"), clickBox, haloBox, keysBox,
            heading("背景"), backgroundRow, row("边距", paddingSlider), radiusRow,
            heading("打码"), mosaicButton, mosaicInfo,
            heading("声音"), keyNoiseBox,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        // Room before each heading.
        for view in [zoomInfo, keysBox, radiusRow, mosaicInfo] { stack.setCustomSpacing(22, after: view) }
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        show(state)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func note() -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: "")
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = 240
        return label
    }

    private func heading(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .secondaryLabelColor
        return label
    }

    /// A slider with its name before it and its value after.
    private func row(_ name: String, _ slider: NSSlider) -> NSView {
        slider.target = self
        slider.action = #selector(styleChanged)
        slider.isContinuous = false
        let value = NSTextField(labelWithString: "")
        value.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        value.textColor = .secondaryLabelColor
        valueLabels[slider] = value
        let label = NSTextField(labelWithString: name)
        let stack = NSStackView(views: [label, slider, value])
        stack.spacing = 8
        label.widthAnchor.constraint(equalToConstant: 34).isActive = true
        value.widthAnchor.constraint(equalToConstant: 38).isActive = true
        return stack
    }

    // MARK: Showing

    func show(_ state: StudioState) {
        let style = state.style, hasTimeline = state.timeline != nil
        zoomBox.state = style.zooms ? .on : .off
        zoomBox.isEnabled = hasTimeline
        show(style.zoomScale, String(format: "%.1f×", style.zoomScale), on: scaleSlider, enabled: hasTimeline && style.zooms)
        show(style.hold, String(format: "%.1f 秒", style.hold), on: holdSlider, enabled: hasTimeline && style.zooms)
        for (box, on) in [(clickBox, style.clickEffects), (haloBox, style.pointerHalo), (keysBox, style.showsKeys)] {
            box.state = on ? .on : .off
            box.isEnabled = hasTimeline
        }
        backgroundPopup.selectItem(at: StudioPreferences.backgroundIndex(of: style))
        show(style.padding, "\(Int(style.padding))", on: paddingSlider, enabled: style.background != nil)
        show(style.cornerRadius, "\(Int(style.cornerRadius))", on: radiusSlider, enabled: style.background != nil)
        zoomInfo.stringValue = Self.zoomText(state)
        mosaicInfo.stringValue = state.mosaics.isEmpty
            ? "盖住密码、手机号、名字。先在轨道上选一段，就只在这段打码；不选就整段都打。"
            : "\(state.mosaics.count) 处打码。暂停时在画面上拖动、拉右下角改大小，⌫ 删除。"
    }

    private func show(_ value: Double, _ text: String, on slider: NSSlider, enabled: Bool) {
        slider.doubleValue = value
        slider.isEnabled = enabled
        valueLabels[slider]?.stringValue = text
    }

    static func zoomText(_ state: StudioState) -> String {
        guard let timeline = state.timeline else { return "这段录屏没有记录点击（更新到这一版之前录的），只能加背景。" }
        if timeline.clicks.isEmpty { return "录制时没有点击，不会放大。" }
        let recorded = "记录到 \(timeline.clicks.count) 次点击"
        guard state.style.zooms else { return recorded + "。" }
        let zooms = state.zooms, off = zooms.count { !$0.on }
        return recorded + "，合成 \(zooms.count) 段放大\(off > 0 ? "（关掉了 \(off) 段）" : "")。点下面橙色的一段可以关掉它。"
    }

    // MARK: Actions

    @objc private func styleChanged() {
        var style = RecordingFinisher.Style()
        style.zooms = zoomBox.state == .on
        style.clickEffects = clickBox.state == .on
        style.pointerHalo = haloBox.state == .on
        style.showsKeys = keysBox.state == .on
        style.zoomScale = (scaleSlider.doubleValue * 10).rounded() / 10
        style.hold = (holdSlider.doubleValue * 2).rounded() / 2
        style.padding = paddingSlider.doubleValue.rounded()
        style.cornerRadius = radiusSlider.doubleValue.rounded()
        style.background = StudioPreferences.backgrounds[max(0, backgroundPopup.indexOfSelectedItem)].colors
        onStyle?(style)
    }

    @objc private func keyNoiseChanged() { onRemovesKeyNoise?(keyNoiseBox.state == .on) }
    @objc private func mosaicClicked() { onAddMosaic?() }
}
