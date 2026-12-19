import XCTest
@testable import PixSnapCore

final class FallPathTests: XCTestCase {
    func testLandsInTheBasketWhateverItsSpeed() throws {
        let end = CGPoint(x: 900, y: 120)
        for velocity in [CGVector(dx: 0, dy: 40), CGVector(dx: 0, dy: 380), CGVector(dx: 1200, dy: -300), CGVector(dx: -900, dy: 0)] {
            let path = FallPath(from: CGPoint(x: 400, y: 800), to: end, velocity: velocity, angle: 0.1, scale: 1, endScale: 0.2)
            XCTAssertEqual(path.points.first, CGPoint(x: 400, y: 800))
            let last = try XCTUnwrap(path.points.last)
            XCTAssertEqual(last.x, end.x, accuracy: 0.01)
            XCTAssertEqual(last.y, end.y, accuracy: 0.01)
            XCTAssertEqual(try XCTUnwrap(path.scales.last), 0.2, accuracy: 0.0001)
            XCTAssertEqual(path.angles.first, 0.1)
            XCTAssertTrue((0.38...1.1).contains(path.duration))
        }
    }

    func testFromBelowTheRimItGoesUpAndOver() throws {
        let path = FallPath(from: CGPoint(x: 100, y: 50), to: CGPoint(x: 300, y: 120), velocity: .zero, angle: 0, scale: 0.1, endScale: 0.5)
        XCTAssertGreaterThan(try XCTUnwrap(path.points.map(\.y).max()), 120)
        XCTAssertEqual(try XCTUnwrap(path.points.last).y, 120, accuracy: 0.01)
        // Never grows on its way in.
        XCTAssertEqual(path.scales.last, 0.1)
    }
}
