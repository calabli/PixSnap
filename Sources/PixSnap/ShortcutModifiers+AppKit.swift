import AppKit
import PixSnapCore

extension ShortcutModifiers {
    private static let pairs: [(modifier: ShortcutModifiers, flag: NSEvent.ModifierFlags)] = [
        (.control, .control), (.option, .option), (.shift, .shift), (.command, .command),
    ]

    /// ⌃⌥⇧⌘ out of an event's flags; the rest (Caps Lock, fn) don't count.
    init(_ flags: NSEvent.ModifierFlags) {
        self = Self.pairs.reduce(into: []) { if flags.contains($1.flag) { $0.insert($1.modifier) } }
    }

    /// The same keys as AppKit's flags, for a menu item.
    var eventFlags: NSEvent.ModifierFlags {
        Self.pairs.reduce(into: []) { if contains($1.modifier) { $0.insert($1.flag) } }
    }
}
