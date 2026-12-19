import XCTest
@testable import PixSnapCore

final class LaunchArgumentsTests: XCTestCase {
    private let arguments = LaunchArguments(["PixSnap", "--record", "10,-20,300.5,200", "3", "out.gif", "--bar", "--selection", "1,2,x,4"])

    func testValuesAfterAFlag() {
        XCTAssertTrue(arguments.contains("--bar"))
        XCTAssertFalse(arguments.contains("--edit"))
        XCTAssertEqual(arguments.number(after: "--record", position: 2), 3)
        XCTAssertEqual(arguments.file(after: "--record", position: 3)?.lastPathComponent, "out.gif")
        XCTAssertNil(arguments.value(after: "--edit"))
        // The last one has nothing after it.
        XCTAssertNil(arguments.value(after: "--selection", position: 2))
    }

    func testRects() {
        XCTAssertEqual(arguments.rect(after: "--record"), CGRect(x: 10, y: -20, width: 300.5, height: 200))
        XCTAssertNil(arguments.rect(after: "--selection"))
        XCTAssertNil(LaunchArguments(["PixSnap", "--record", "1,2,3"]).rect(after: "--record"))
        XCTAssertNil(LaunchArguments(["PixSnap", "--record", "1,2,3,4,x"]).rect(after: "--record"))
    }
}
