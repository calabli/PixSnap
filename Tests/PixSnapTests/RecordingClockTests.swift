import CoreMedia
import XCTest
@testable import PixSnap

final class RecordingClockTests: XCTestCase {
    private func at(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }

    func testLeavesOutWhatWasCapturedDuringAPause() {
        var clock = RecordingClock()
        XCTAssertTrue(clock.records(at(1)))
        clock.pause(at: at(2))
        XCTAssertTrue(clock.isPaused)
        XCTAssertTrue(clock.records(at(1.9)), "captured before the pause, handed over during it")
        XCTAssertFalse(clock.records(at(3)))
        XCTAssertEqual(clock.end(at: at(4)), at(2))
        clock.resume(at: at(5))
        XCTAssertFalse(clock.records(at(4.9)), "captured during the pause, handed over after it")
        XCTAssertTrue(clock.records(at(5)))
        XCTAssertEqual(clock.pausedFor, at(3))
        XCTAssertEqual(clock.end(at: at(8)), at(5))
    }

    /// AVAssetWriter gives up on the file when a sample goes back in time.
    func testTimeNeverGoesBackAcrossPauses() {
        var clock = RecordingClock()
        var written: [CMTime] = []
        for step in 0 ..< 100 {
            // Handed over a little after it was captured.
            let now = Double(step) / 10, captured = at(now - 0.15)
            if step % 20 == 10 { clock.pause(at: at(now)) }
            if step % 20 == 15 { clock.resume(at: at(now)) }
            if clock.records(captured) { written.append(captured - clock.pausedFor) }
        }
        XCTAssertGreaterThan(written.count, 60)
        for (earlier, later) in zip(written, written.dropFirst()) { XCTAssertLessThan(earlier, later) }
    }

    func testPausingTwiceOrResumingWithoutAPauseChangesNothing() {
        var clock = RecordingClock()
        clock.resume(at: at(1))
        XCTAssertTrue(clock.records(at(0.5)))
        clock.pause(at: at(2))
        clock.pause(at: at(3))
        clock.resume(at: at(4))
        XCTAssertEqual(clock.pausedFor, at(2))
    }
}
