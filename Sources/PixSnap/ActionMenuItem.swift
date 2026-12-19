import AppKit

/// A menu item that runs a closure, so menus don't need a selector for each of their items.
@MainActor
final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, symbol: String? = nil, key: String = "", modifiers: NSEvent.ModifierFlags = [],
         isOn: Bool = false, isEnabled: Bool = true, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(chosen), keyEquivalent: key)
        keyEquivalentModifierMask = modifiers
        image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: title) }
        state = isOn ? .on : .off
        self.isEnabled = isEnabled
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func chosen() { handler() }
}
