import AppKit

/// Asks before deleting a capture from history for good, since there's no going back.
@MainActor
enum DeletionAlert {
    /// `level` is for asking above windows that sit over everything.
    static func confirm(_ title: String = "永久删除这张截图？", level: NSWindow.Level? = nil) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = "会从截图历史里删除，不进洗衣篮，无法恢复。已经用“保存”存到别处的文件不受影响。"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "删除").hasDestructiveAction = true
        alert.addButton(withTitle: "取消")
        if let level { alert.window.level = level }
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }
}
