import XCTest
@testable import PixSnapCore

final class FloatingLayoutTests: XCTestCase {
    private let visible = CGRect(x: 0, y: 0, width: 1000, height: 800)
    private let bar = CGSize(width: 300, height: 34)

    /// Wherever the bar goes, the image stays put on screen.
    private func layout(_ image: CGRect) -> FloatingLayout {
        let layout = FloatingLayout(imageFrame: image, barSize: bar, visible: visible)
        XCTAssertEqual(layout.image.offsetBy(dx: layout.window.minX, dy: layout.window.minY), image)
        return layout
    }

    func testBarUnderTheImageRightAligned() {
        let layout = layout(CGRect(x: 200, y: 300, width: 400, height: 200))
        XCTAssertEqual(layout.window, CGRect(x: 200, y: 260, width: 400, height: 240))
        XCTAssertEqual(layout.bar, CGRect(x: 100, y: 0, width: 300, height: 34))
    }

    func testNarrowImageWidensTheWindowToTheLeft() {
        let layout = layout(CGRect(x: 500, y: 300, width: 100, height: 100))
        XCTAssertEqual(layout.window, CGRect(x: 300, y: 260, width: 300, height: 140))
        XCTAssertEqual(layout.bar.minX, 0)
    }

    func testBarAboveAtTheBottomOfTheScreenAndInsideWhenThereIsNoRoom() {
        XCTAssertEqual(layout(CGRect(x: 200, y: 10, width: 400, height: 200)).bar.minY, 206)
        let inside = layout(CGRect(x: 0, y: 0, width: 1000, height: 800))
        XCTAssertEqual(inside.window, visible)
        XCTAssertEqual(inside.bar, CGRect(x: 692, y: 8, width: 300, height: 34))
    }

    func testKeepsItsCornerAndZoomAfterEditing() {
        let full = CGSize(width: 1000, height: 800)
        // Floating at half size: still half size when nothing was cropped.
        let half = CGRect(x: 100, y: 100, width: 500, height: 400)
        XCTAssertEqual(FloatingLayout.frame(half, resizedFrom: full, to: full), half)
        // Cropped: half of what's left, from the same top-left corner.
        XCTAssertEqual(FloatingLayout.frame(half, resizedFrom: full, to: CGSize(width: 400, height: 200)),
                       CGRect(x: 100, y: 400, width: 200, height: 100))
        // Too small to handle at that zoom: at its real size.
        XCTAssertEqual(FloatingLayout.frame(half, resizedFrom: full, to: CGSize(width: 20, height: 20)),
                       CGRect(x: 100, y: 480, width: 20, height: 20))
    }

    func testZoomSteps() {
        XCTAssertEqual(FloatingLayout.zoom(1, by: 1), 1.25)
        XCTAssertEqual(FloatingLayout.zoom(1, by: -1), 0.75)
        XCTAssertEqual(FloatingLayout.zoom(0.9, by: 1), 1)
        XCTAssertEqual(FloatingLayout.zoom(4, by: 1), 4)
        XCTAssertEqual(FloatingLayout.zoom(0.1, by: -1), 0.1)
        XCTAssertEqual(FloatingLayout.zoom(2.3, by: 0), 1)
        XCTAssertEqual(FloatingLayout.size(CGSize(width: 101, height: 50), atZoom: 0.5), CGSize(width: 51, height: 25))
        XCTAssertEqual(FloatingLayout.size(CGSize(width: 100, height: 50), atZoom: 9), CGSize(width: 400, height: 200))
        XCTAssertNil(FloatingLayout.size(CGSize(width: 100, height: 50), atZoom: 0.1))
    }
}
