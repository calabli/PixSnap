import XCTest
@testable import PixSnapCore

final class ReadingOrderTests: XCTestCase {
    private func sorted(_ boxes: [String: CGRect]) -> [String] {
        ReadingOrder.sorted(boxes.sorted { $0.key < $1.key }, box: \.value).map(\.key)
    }

    func testRowsFromTheTopEachFromTheLeft() {
        XCTAssertEqual(sorted([
            "a": CGRect(x: 0.6, y: 0.901, width: 0.2, height: 0.04), "b": CGRect(x: 0.1, y: 0.9, width: 0.2, height: 0.04),
            "c": CGRect(x: 0.1, y: 0.8, width: 0.2, height: 0.04),
        ]), ["b", "a", "c"])
    }

    /// Each level with the next but the first not with the last: no order fits every pair, and a
    /// sort comparing pairs gives a different one for each order they come in.
    func testSlopingTextComesOutTheSameHoweverItComesIn() {
        let boxes = [CGRect(x: 0.6, y: 0.53, width: 0.2, height: 0.1), CGRect(x: 0.3, y: 0.49, width: 0.2, height: 0.1),
                     CGRect(x: 0, y: 0.45, width: 0.2, height: 0.1)]
        let expected = [boxes[1], boxes[0], boxes[2]]
        for order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] {
            XCTAssertEqual(ReadingOrder.sorted(order.map { boxes[$0] }, box: { $0 }), expected)
        }
    }
}
