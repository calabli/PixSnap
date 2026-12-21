import AVFoundation
import PixSnapCore
import ScreenCaptureKit

/// Which samples go into a recording that can be paused, and how much earlier they move. A sample
/// counts by when it was captured, not when it's handed over: one from during a pause can arrive
/// after it, and moved as if it came later it would land before the last one written, which
/// AVAssetWriter answers by giving up on the whole file. All times are the host clock's.
struct RecordingClock {
    /// Time spent paused so far, taken off every sample.
    private(set) var pausedFor = CMTime.zero
    /// While paused, when the pause began.
    private var pausedAt: CMTime?
    /// When the last pause ended.
    private var resumedAt: CMTime?

    var isPaused: Bool { pausedAt != nil }

    mutating func pause(at time: CMTime) {
        if pausedAt == nil { pausedAt = time }
    }

    mutating func resume(at time: CMTime) {
        guard let pausedAt else { return }
        pausedFor = pausedFor + (time - pausedAt)
        self.pausedAt = nil
        resumedAt = time
    }

    /// Whether a sample captured at `time` belongs in the recording.
    func records(_ time: CMTime) -> Bool {
        if let pausedAt, time >= pausedAt { return false }
        if let resumedAt, time < resumedAt { return false }
        return true
    }

    /// Where the recording ends, on its own time, when it's stopped at `time`.
    func end(at time: CMTime) -> CMTime { (pausedAt ?? time) - pausedFor }
}

/// Records a region of a display to an MP4 (H.264) file: ScreenCaptureKit streams the region's
/// frames (leaving out the recording's own frame and controls), and AVAssetWriter encodes them as they come.
/// The system's sound and the microphone, when asked for, go into AAC tracks of their own. Pausing
/// drops what comes in meanwhile and closes the gap, so the video plays straight through.
final class ScreenRecorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    /// The file being written, in Caches until saved somewhere.
    let url: URL
    let pixelSize: CGSize
    /// The system ended the recording by itself (the display went away, or it was stopped from the
    /// menu bar). What was recorded is still there to `stop()` and keep. Set before starting.
    var onInterrupted: (@Sendable () -> Void)?

    /// Made last, as it needs the recorder for its delegate.
    private var stream: SCStream!
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let systemAudio: AVAssetWriterInput?
    private let microphone: AVAssetWriterInput?
    /// Frames arrive and are written here; the timing fields are only touched on it.
    private let queue = DispatchQueue(label: "com.pixsnap.PixSnap.recording")
    private var firstTime: CMTime?
    private var lastTime: CMTime?
    private var clock = RecordingClock()
    private var hasReportedFailure = false

    /// Where recordings are written until they're saved; cleaned up after a day.
    static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("com.pixsnap.PixSnap/Recordings", isDirectory: true)

    init(filter: SCContentFilter, sourceRect: CGRect, pixelSize: CGSize, fps: Int, showsCursor: Bool,
         recordsSystemAudio: Bool = false, recordsMicrophone: Bool = false, microphoneID: String? = nil) throws {
        self.pixelSize = pixelSize
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        url = Self.folder.appendingPathComponent("\(UUID().uuidString).mp4")

        let configuration = SCStreamConfiguration()
        configuration.sourceRect = sourceRect
        configuration.width = Int(pixelSize.width)
        configuration.height = Int(pixelSize.height)
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = showsCursor
        configuration.queueDepth = 6
        configuration.capturesAudio = recordsSystemAudio
        configuration.excludesCurrentProcessAudio = true
        configuration.sampleRate = 48000
        configuration.channelCount = 2
        let usesMicrophone: Bool
        if #available(macOS 15, *), recordsMicrophone {
            configuration.captureMicrophone = true
            configuration.microphoneCaptureDeviceID = microphoneID.flatMap { AVCaptureDevice(uniqueID: $0)?.uniqueID }
                ?? AVCaptureDevice.default(for: .audio)?.uniqueID
            usesMicrophone = true
        } else {
            usesMicrophone = false
        }
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        // Enough for sharp text; scales with size and frame rate.
        let bitRate = min(40_000_000, max(2_000_000, Int(pixelSize.width * pixelSize.height * Double(fps) * 0.12)))
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(pixelSize.width),
            AVVideoHeightKey: Int(pixelSize.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitRate,
                AVVideoMaxKeyFrameIntervalKey: fps * 2,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ])
        input.expectsMediaDataInRealTime = true
        systemAudio = recordsSystemAudio ? Self.audioInput(channels: 2) : nil
        microphone = usesMicrophone ? Self.audioInput(channels: 1) : nil
        super.init()
        stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        writer.add(input)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if let systemAudio {
            writer.add(systemAudio)
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        }
        if #available(macOS 15, *), let microphone {
            writer.add(microphone)
            try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue)
        }
    }

    private static func audioInput(channels: Int) -> AVAssetWriterInput {
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48000,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: channels * 64000,
        ])
        input.expectsMediaDataInRealTime = true
        return input
    }

    /// Stops taking in frames and sound until `resume()`.
    func pause() {
        queue.sync { clock.pause(at: Self.now) }
    }

    func resume() {
        queue.sync { clock.resume(at: Self.now) }
    }

    private static var now: CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }

    /// Seconds into the video at `hostSeconds` (the clock `NSEvent.timestamp` and
    /// `ProcessInfo.systemUptime` use), or nil before the first frame or while paused.
    func videoTime(atHostSeconds hostSeconds: TimeInterval) -> Double? {
        queue.sync {
            guard let firstTime, !clock.isPaused else { return nil }
            return max(0, hostSeconds - clock.pausedFor.seconds - firstTime.seconds)
        }
    }

    func start() async throws {
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        try await stream.startCapture()
    }

    /// Stops and finishes the file. Returns how long the recording is, or nil if nothing was
    /// recorded (there's no file then).
    func stop() async -> Double? {
        // Frames only come when something changes, so the last one can be long ago; the video
        // still runs until now, showing it.
        let stopped = queue.sync { clock.end(at: Self.now) }
        try? await stream.stopCapture()
        let times: (first: CMTime, last: CMTime)? = queue.sync {
            guard writer.status == .writing, let firstTime, let lastTime else { return nil }
            finishInputs()
            return (firstTime, max(lastTime, stopped))
        }
        guard let times else {
            discard()
            return nil
        }
        writer.endSession(atSourceTime: times.last)
        await writer.finishWriting()
        guard writer.status == .completed else {
            discard()
            return nil
        }
        return max(0, (times.last - times.first).seconds)
    }

    /// Why the file couldn't be written (the disk filled up, say), once it couldn't.
    var failure: Error? { queue.sync { writer.error } }

    /// Stops and throws the file away.
    func cancel() async {
        try? await stream.stopCapture()
        discard()
    }

    private func finishInputs() {
        input.markAsFinished()
        systemAudio?.markAsFinished()
        microphone?.markAsFinished()
    }

    private func discard() {
        queue.sync {
            if let error = writer.error { NSLog("PixSnap recording failed: \(error)") }
            if writer.status == .writing { writer.cancelWriting() }
        }
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        NSLog("PixSnap recording was stopped by the system: \(error)")
        onInterrupted?()
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        if writer.status == .failed, !hasReportedFailure {
            // Nothing more can be written: stop now rather than let it seem to go on.
            hasReportedFailure = true
            onInterrupted?()
        }
        guard sampleBuffer.isValid, clock.records(sampleBuffer.presentationTimeStamp), writer.status == .writing else { return }
        if type == .screen {
            guard Self.isComplete(sampleBuffer), let buffer = shifted(sampleBuffer) else { return }
            let time = buffer.presentationTimeStamp
            if firstTime == nil {
                firstTime = time
                writer.startSession(atSourceTime: time)
            }
            guard input.isReadyForMoreMediaData, input.append(buffer) else { return }
            lastTime = max(lastTime ?? time, time)
            return
        }
        // Sound starts with the first frame, so the tracks line up.
        let audio: AVAssetWriterInput?
        if type == .audio {
            audio = systemAudio
        } else if #available(macOS 15, *), type == .microphone {
            audio = microphone
        } else {
            audio = nil
        }
        guard let audio, let firstTime, let buffer = shifted(sampleBuffer) else { return }
        let time = buffer.presentationTimeStamp
        guard time >= firstTime, audio.isReadyForMoreMediaData, audio.append(buffer) else { return }
        lastTime = max(lastTime ?? time, time + buffer.duration)
    }

    /// The sample moved earlier by the time spent paused.
    private func shifted(_ buffer: CMSampleBuffer) -> CMSampleBuffer? {
        let pausedFor = clock.pausedFor
        guard pausedFor != .zero else { return buffer }
        var count: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(buffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        var timing = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: max(count, 1))
        guard CMSampleBufferGetSampleTimingInfoArray(buffer, entryCount: timing.count, arrayToFill: &timing, entriesNeededOut: &count) == noErr else {
            return nil
        }
        for index in timing.indices {
            timing[index].presentationTimeStamp = timing[index].presentationTimeStamp - pausedFor
            if timing[index].decodeTimeStamp.isValid { timing[index].decodeTimeStamp = timing[index].decodeTimeStamp - pausedFor }
        }
        var copy: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: buffer, sampleTimingEntryCount: timing.count,
                                              sampleTimingArray: &timing, sampleBufferOut: &copy)
        return copy
    }

    /// Only frames with new pixels; the stream also sends "nothing changed" and blank ones.
    private static func isComplete(_ buffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, let status = SCFrameStatus(rawValue: raw) else { return false }
        return status == .complete
    }

    /// Removes recordings from earlier days that were never saved.
    static func removeOldRecordings() {
        let manager = FileManager.default
        guard let files = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let dayAgo = Date().addingTimeInterval(-24 * 60 * 60)
        for file in files where ((try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) < dayAgo {
            try? manager.removeItem(at: file)
        }
    }
}
