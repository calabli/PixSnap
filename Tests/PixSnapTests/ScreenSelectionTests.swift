import AppKit
import XCTest
@testable import PixSnap

/// Selecting over an image, as the overlay does over the frozen screen.
@MainActor
final class ScreenSelectionTests: XCTestCase {
    private let selection = ScreenSelection()
    private var regions: [ScreenSelection.Region] = []
    private var windows: [ScreenSelection.Window] = []

    /// Starts with `rect` selected and returns the overlay's view; skipped with no screen under the mouse.
    private func start(selecting rect: CGRect) throws -> SelectionView {
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) else {
            throw XCTSkip("no screen under the mouse")
        }
        let scale = screen.backingScaleFactor
        let context = try XCTUnwrap(CGContext(data: nil, width: Int(screen.frame.width * scale), height: Int(screen.frame.height * scale), bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        selection.start(over: try XCTUnwrap(context.makeImage()), selecting: rect,
                        onRegion: { [weak self] in self?.regions.append($0) }, onWindow: { [weak self] in self?.windows.append($0) })
        XCTAssertTrue(selection.isActive)
        return try XCTUnwrap(overlays.first).selectionView
    }

    private var overlays: [SelectionWindow] { NSApp.windows.compactMap { $0 as? SelectionWindow }.filter(\.isVisible) }

    private func press(_ keyCode: UInt16, in view: SelectionView) throws {
        view.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                                          characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: keyCode)))
    }

    func testReturnTakesTheRegionWhereItWas() throws {
        let rect = CGRect(x: 60, y: 80, width: 300, height: 200)
        let view = try start(selecting: rect)
        try press(36, in: view)
        XCTAssertEqual(regions.count, 1)
        let region = try XCTUnwrap(regions.first), screen = region.screen
        XCTAssertEqual(region.frame, rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY))
        XCTAssertEqual(region.pixelRect.size, CGSize(width: 300 * screen.backingScaleFactor, height: 200 * screen.backingScaleFactor))
        XCTAssertFalse(selection.isActive)
        XCTAssertTrue(overlays.isEmpty)
    }

    func testEscapeEndsItWithNothing() throws {
        let view = try start(selecting: CGRect(x: 60, y: 80, width: 300, height: 200))
        try press(53, in: view)
        XCTAssertFalse(selection.isActive)
        XCTAssertTrue(overlays.isEmpty)
        XCTAssertTrue(regions.isEmpty && windows.isEmpty)
    }
}
