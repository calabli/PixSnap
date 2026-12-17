import XCTest
@testable import PixSnapCore

/// The development Mac's built-in display: 1800×1169 points with a 38-point notch.
final class NotchGeometryTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)
    private let left = CGRect(x: 0, y: 1131, width: 800, height: 38)
    private let right = CGRect(x: 1000, y: 1131, width: 800, height: 38)

    func testFindsTheNotchBetweenTheMenuBarAreas() {
        XCTAssertEqual(NotchGeometry.notchRect(screenFrame: screen, topLeftArea: left, topRightArea: right, safeAreaTop: 38),
                       CGRect(x: 800, y: 1131, width: 200, height: 38))
        XCTAssertNil(NotchGeometry.notchRect(screenFrame: screen, topLeftArea: nil, topRightArea: nil, safeAreaTop: 0))
    }

    func testStandInHangsFromTheTopCenter() {
        let monitor = CGRect(x: -903, y: 1169, width: 3360, height: 1890)
        XCTAssertEqual(NotchGeometry.standInRect(screenFrame: monitor), CGRect(x: 717, y: 3051, width: 120, height: 8))
    }

    func testHoverGrowsDownAndOutward() {
        let notch = CGRect(x: 800, y: 1131, width: 200, height: 38)
        let hover = NotchGeometry.hoverRect(for: notch)
        XCTAssertEqual(hover.maxY, notch.maxY)
        XCTAssertEqual(hover.midX, notch.midX)
        XCTAssertEqual(hover.size, CGSize(width: 240, height: 58))
    }

    func testHandleSizeKeepsNotchHeightAndCenter() {
        let notch = CGRect(x: 800, y: 1131, width: 200, height: 38)
        XCTAssertEqual(NotchGeometry.handleRect(notch, size: .medium, isNotch: true), notch)
        XCTAssertEqual(NotchGeometry.handleRect(notch, size: .large, isNotch: true), CGRect(x: 750, y: 1131, width: 300, height: 38))
        XCTAssertEqual(NotchGeometry.handleRect(notch, size: .small, isNotch: true), CGRect(x: 825, y: 1131, width: 150, height: 38))
    }

    func testHandleSizeScalesStandInBarFromTop() {
        let bar = NotchGeometry.standInRect(screenFrame: CGRect(x: 0, y: 0, width: 1000, height: 800))
        XCTAssertEqual(NotchGeometry.handleRect(bar, size: .large, isNotch: false), CGRect(x: 410, y: 788, width: 180, height: 12))
        XCTAssertEqual(NotchGeometry.handleRect(bar, size: .small, isNotch: false), CGRect(x: 455, y: 794, width: 90, height: 6))
    }

    func testBesideRectKeepsClearOfTheNotch() {
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        let notch = CGRect(x: 790, y: 1131, width: 220, height: 38)
        let right = NotchGeometry.besideRect(notch: notch, screenFrame: screen, size: .medium, position: .right)
        XCTAssertEqual(right, CGRect(x: 1020, y: 1161, width: 120, height: 8))
        let left = NotchGeometry.besideRect(notch: notch, screenFrame: screen, size: .large, position: .left)
        XCTAssertEqual(left, CGRect(x: 600, y: 1157, width: 180, height: 12))
    }

    func testBesideRectWithoutNotchAvoidsTheMiddle() {
        let screen = CGRect(x: -903, y: 1169, width: 3360, height: 1890)
        let right = NotchGeometry.besideRect(notch: nil, screenFrame: screen, size: .medium, position: .right)
        XCTAssertEqual(right.minX, screen.midX + 110 + 10)
        XCTAssertEqual(right.maxY, screen.maxY)
    }
}

