import XCTest
@testable import PixSnapCore

final class FileReplacementTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testMakesANewFileAndReplacesAnOldOne() async throws {
        let url = folder.appendingPathComponent("a.txt")
        for text in ["first", "second"] {
            try await FileManager.default.replaceFile(at: url) { temporary in
                XCTAssertNotEqual(temporary, url)
                try Data(text.utf8).write(to: temporary)
            }
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), text)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["a.txt"])
    }

    func testAFailureLeavesTheOldFile() async throws {
        let url = folder.appendingPathComponent("a.txt")
        try Data("kept".utf8).write(to: url)
        do {
            try await FileManager.default.replaceFile(at: url) { temporary in
                try Data("half".utf8).write(to: temporary)
                throw CocoaError(.fileWriteOutOfSpace)
            }
            XCTFail("should have thrown")
        } catch {
            XCTAssertEqual((error as? CocoaError)?.code, .fileWriteOutOfSpace)
        }
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "kept")
    }
}
