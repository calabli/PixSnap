import AppKit
import XCTest
@testable import PixSnap

/// That the buttons and menus say what they should. Nothing here may touch `HistoryLibrary.shared`:
/// it would be the history of whoever runs the tests.
@MainActor
final class FloatingActionTests: XCTestCase {
    private func buttons(in view: NSView) -> [NSButton] {
        view.subviews.flatMap { ($0 as? NSButton).map { [$0] } ?? buttons(in: $0) }
    }

    func testBarButtonsSendTheirActions() throws {
        let bar = FloatingActionBar()
        var sent: [FloatingAction] = []
        bar.onAction = { sent.append($0) }
        bar.setUndoEnabled(true)
        let expected: [(tip: String, action: FloatingAction)] = [
            ("撤销", .undo), ("钉住", .pin), ("智能美化", .beautify), ("保存", .save), ("隔空投送", .airDrop), ("关闭", .close), ("复制", .copy),
        ]
        for (tip, action) in expected {
            let button = try XCTUnwrap(buttons(in: bar).first { $0.toolTip?.contains(tip) ?? false }, tip)
            button.performClick(nil)
            XCTAssertEqual(sent.last, action, tip)
        }
        XCTAssertEqual(sent.count, expected.count)
    }

    func testDeletingTakesTwoClicksAndOnlyInHistory() throws {
        let bar = FloatingActionBar()
        var sent: [FloatingAction] = []
        bar.onAction = { sent.append($0) }
        let delete = try XCTUnwrap(buttons(in: bar).first { $0.toolTip?.hasPrefix("删除") ?? false })
        delete.performClick(nil)
        XCTAssertEqual(sent, [])
        delete.performClick(nil)
        XCTAssertEqual(sent, [.delete])
        bar.isInHistory = false
        XCTAssertTrue(delete.isHidden)
    }

    func testMenuItemRunsItsHandler() {
        var chosen = 0
        let menu = NSMenu()
        menu.addItem(ActionMenuItem("翻译", symbol: "translate", key: "t", isOn: true) { chosen += 1 })
        menu.addItem(ActionMenuItem("没有", isEnabled: false) { chosen += 10 })
        XCTAssertEqual(menu.items[0].state, .on)
        XCTAssertNotNil(menu.items[0].image)
        XCTAssertEqual(menu.items[0].keyEquivalentModifierMask, [])
        menu.performActionForItem(at: 0)
        XCTAssertEqual(chosen, 1)
    }
}
