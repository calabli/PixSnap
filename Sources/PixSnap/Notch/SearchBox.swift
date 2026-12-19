import AppKit

/// The search box above the lines: type to keep only the captures whose text (or app) has it.
/// ⌘F or a click puts the cursor in it; Esc clears it, then leaves it. While it has the cursor,
/// keys type into it rather than acting on the photos.
@MainActor
final class SearchBox: NSView, NSSearchFieldDelegate {
    var onChange: ((String) -> Void)?
    /// Esc with nothing typed: give the keyboard back to the lines.
    var onLeave: (() -> Void)?

    /// How much room it takes above the lines, and its own size.
    static let band: CGFloat = 40
    static let size = CGSize(width: 320, height: 28)

    /// How many captures matched, while searching.
    var found: Int? {
        didSet { showCount() }
    }

    private let field = NSSearchField()
    private let count = NSTextField(labelWithString: "")

    override init(frame: CGRect) {
        super.init(frame: CGRect(origin: frame.origin, size: Self.size))
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
        layer?.cornerRadius = Self.size.height / 2
        appearance = NSAppearance(named: .darkAqua)

        field.placeholderString = "搜索截图里的文字或应用（⌘F）"
        field.font = .systemFont(ofSize: 12)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = self
        field.sendsSearchStringImmediately = true
        field.frame = CGRect(x: 6, y: 3, width: Self.size.width - 84, height: 22)
        addSubview(field)

        count.font = .systemFont(ofSize: 11)
        count.textColor = NSColor(white: 1, alpha: 0.6)
        count.alignment = .right
        count.frame = CGRect(x: Self.size.width - 80, y: 6, width: 68, height: 16)
        addSubview(count)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func focus() {
        window?.makeFirstResponder(field)
    }

    func reset() {
        field.stringValue = ""
        found = nil
    }

    func type(_ text: String) {
        field.stringValue = text
    }

    /// A short note in place of the count ("已复制 3 行文字").
    func flash(_ note: String) {
        count.stringValue = note
        count.textColor = .systemGreen
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.count.textColor = NSColor(white: 1, alpha: 0.6)
            self?.showCount()
        }
    }

    private func showCount() {
        count.stringValue = found.map { $0 == 0 ? "没有找到" : "找到 \($0) 张" } ?? ""
    }

    func controlTextDidChange(_ notification: Notification) {
        onChange?(field.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        if field.stringValue.isEmpty {
            onLeave?()
        } else {
            field.stringValue = ""
            onChange?("")
        }
        return true
    }
}
