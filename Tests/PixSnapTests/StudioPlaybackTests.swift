import AVFoundation
import PixSnapCore
import PixSnapRender
import XCTest
@testable import PixSnap

/// 精修's playing and exporting when one change comes right on top of another.
@MainActor
final class StudioPlaybackTests: XCTestCase {
    private var video: URL!

    override func setUp() async throws {
        video = FileManager.default.temporaryDirectory.appendingPathComponent("StudioPlaybackTests-\(UUID().uuidString).mp4")
        try await Self.writeVideo(to: video, seconds: 3)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: video)
    }

    func testALookChangedWhileLoadingStillGetsThere() async {
        let playback = makePlayback()
        await waitForFinish(of: playback) {
            playback.start()
            playback.refinish()
        }
        XCTAssertNotNil(playback.view.player?.currentItem?.videoComposition)
        playback.close()
    }

    func testALookChangedRightAfterACutPlaysTheCut() async throws {
        let playback = makePlayback()
        await waitForFinish(of: playback) { playback.start() }
        await waitForFinish(of: playback) {
            playback.state.edit.apply(.init(start: 1, end: 2, speed: 0))
            playback.rebuild(at: 1)
            playback.state.style.zooms = false
            playback.refinish()
        }
        let item = try XCTUnwrap(playback.view.player?.currentItem)
        let duration = try await item.asset.load(.duration).seconds
        XCTAssertEqual(duration, 2, accuracy: 0.1)
        playback.close()
    }

    func testCannotExportTwiceAtOnce() throws {
        let bar = StudioExportBar(steps: 0)
        let export = try XCTUnwrap(bar.arrangedSubviews.compactMap { $0 as? NSButton }.first { $0.title.hasPrefix("导出") })
        XCTAssertFalse(export.isEnabled)
        bar.canExport = true
        XCTAssertTrue(export.isEnabled)
        bar.exportStarted()
        // Changing the look during an export says there's something to export again.
        bar.canExport = true
        XCTAssertFalse(export.isEnabled)
        bar.exportEnded("好了")
        XCTAssertTrue(export.isEnabled)
    }

    private func makePlayback() -> StudioPlayback {
        var state = StudioState(timeline: nil, style: RecordingFinisher.Style())
        state.duration = 3
        state.videoSize = CGSize(width: 64, height: 64)
        return StudioPlayback(asset: AVURLAsset(url: video), state: state)
    }

    private func waitForFinish(of playback: StudioPlayback, after change: () -> Void) async {
        let finished = expectation(description: "the finish is on the picture")
        finished.assertForOverFulfill = false
        playback.onFinished = { finished.fulfill() }
        change()
        await fulfillment(of: [finished], timeout: 15)
        playback.onFinished = nil
    }

    private static func writeVideo(to url: URL, seconds: Int) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        for frame in 0 ..< seconds * 10 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
            XCTAssertTrue(adaptor.append(try XCTUnwrap(buffer), withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(seconds), timescale: 1))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }
}
