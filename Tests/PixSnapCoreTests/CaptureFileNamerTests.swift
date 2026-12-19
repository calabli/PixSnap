import XCTest
@testable import PixSnapCore

final class CaptureFileNamerTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private let date = Date(timeIntervalSince1970: 1_793_000_000) // 2026-10-26 07.33.20 UTC

    func testBaseNameUsesSortableTimestamp() {
        XCTAssertEqual(CaptureFileNamer.baseName(for: date, timeZone: utc), "PixSnap 2026-10-26 07.33.20")
    }

    func testUniqueURLAddsCounterOnCollision() {
        let folder = URL(fileURLWithPath: "/tmp/shots", isDirectory: true)
        let taken: Set<String> = ["PixSnap 2026-10-26 07.33.20.png", "PixSnap 2026-10-26 07.33.20 (2).png"]
        let url = CaptureFileNamer.uniqueURL(in: folder, for: date, timeZone: utc) { taken.contains($0.lastPathComponent) }
        XCTAssertEqual(url.lastPathComponent, "PixSnap 2026-10-26 07.33.20 (3).png")
    }

    func testRecordingsSaySoInTheirName() {
        let folder = URL(fileURLWithPath: "/tmp", isDirectory: true)
        let url = CaptureFileNamer.uniqueURL(in: folder, for: date, label: CaptureFileNamer.recordingLabel, pathExtension: "mp4", timeZone: utc) { _ in false }
        XCTAssertEqual(url.lastPathComponent, "PixSnap 录屏 2026-10-26 07.33.20.mp4")
    }

    func testTitlesBecomeFileNames() {
        XCTAssertEqual(CaptureFileNamer.fileName(from: "操作步骤（12/3）"), "操作步骤（12-3）")
        XCTAssertEqual(CaptureFileNamer.fileName(from: "../a:b"), "-a-b")
        XCTAssertEqual(CaptureFileNamer.fileName(from: "..."), "")
        XCTAssertEqual(CaptureFileNamer.fileName(from: String(repeating: "长", count: 200)).count, 60)
    }
}
