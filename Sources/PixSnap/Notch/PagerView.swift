import AppKit

/// "更早的还有 37 张" under the lines, with ↑ / ↓ buttons, when there's more history than fits.
@MainActor
final class PagerView: NSView {
    /// Room kept for it under the lines.
    static let band: CGFloat = 36

    var onPage: ((Int) -> Void)?

    private let label = NSTextField(labelWithString: "")
    private lazy var newer = button("chevron.up", tip: "较新的（↑ 或往上滚动）", step: -1)
    private lazy var older = button("chevron.down", tip: "更早的（↓ 或往下滚动）", step: 1)

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .white
        let stack = NSStackView(views: [newer, label, older])
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 2, left: 6, bottom: 2, right: 6)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func update(older count: Int, canGoNewer: Bool) {
        label.stringValue = count > 0 ? "更早的还有 \(count) 张" : "已经是最早的了"
        older.isEnabled = count > 0
        newer.isEnabled = canGoNewer
        layoutSubtreeIfNeeded()
        layer?.cornerRadius = fittingSize.height / 2
    }

    private func button(_ symbol: String, tip: String, step: Int) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip)!, target: self, action: #selector(clicked))
        button.isBordered = false
        button.contentTintColor = .white
        button.tag = step
        button.toolTip = tip
        button.widthAnchor.constraint(equalToConstant: 22).isActive = true
        button.heightAnchor.constraint(equalToConstant: 22).isActive = true
        return button
    }

    @objc private func clicked(_ sender: NSButton) { onPage?(sender.tag) }
}
