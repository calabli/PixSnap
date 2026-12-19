@preconcurrency import AVFoundation
import CoreImage
import PixSnapCore
import PixSnapRender

/// 精修's media: the recording with its cuts and speed-ups (`VideoEdit`) as one composition, the
/// finish drawn over it, and writing that out for a preset.
enum StudioMedia {
    /// The recording as edited: cut stretches gone, sped-up ones faster and silent (sound at 4× is
    /// only noise). Every audio track is kept, to be mixed into one on export.
    @MainActor
    static func edited(_ asset: AVAsset, edit: VideoEdit, duration: Double) async throws -> AVAsset {
        guard !edit.changes.isEmpty else { return asset }
        guard let source = try await asset.loadTracks(withMediaType: .video).first else { throw CocoaError(.fileReadCorruptFile) }
        let sounds = try await asset.loadTracks(withMediaType: .audio)
        let composition = AVMutableComposition()
        guard let picture = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw CocoaError(.featureUnsupported)
        }
        picture.preferredTransform = try await source.load(.preferredTransform)
        let soundTracks = sounds.compactMap { _ in composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) }
        let assetDuration = try await asset.load(.duration)

        func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 6000) }
        var cursor = CMTime.zero
        for piece in edit.pieces(duration: duration) where piece.speed > 0 {
            let range = CMTimeRange(start: time(piece.start), end: CMTimeMinimum(time(piece.end), assetDuration))
            guard range.duration > .zero else { continue }
            try picture.insertTimeRange(range, of: source, at: cursor)
            if piece.speed > 1 {
                let fast = CMTimeMultiplyByFloat64(range.duration, multiplier: 1 / piece.speed)
                picture.scaleTimeRange(CMTimeRange(start: cursor, duration: range.duration), toDuration: fast)
                for track in soundTracks { track.insertEmptyTimeRange(CMTimeRange(start: cursor, duration: fast)) }
                cursor = cursor + fast
            } else {
                for (track, sound) in zip(soundTracks, sounds) {
                    try? track.insertTimeRange(range, of: sound, at: cursor)
                }
                cursor = cursor + range.duration
            }
        }
        return composition
    }

    /// The finish `state` has, over `asset` (already edited), its frames `outputSize` if that's not
    /// the finished size. `plan` is the state's `editedPlan`.
    @MainActor
    static func composition(for asset: AVAsset, state: StudioState, plan: ZoomPlan, outputSize: CGSize? = nil) async throws -> AVVideoComposition {
        let style = state.style, scale = state.pixelsPerPoint, timeline = state.editedTimeline, mosaics = state.editedMosaics
        let full = state.outputSize
        let size = outputSize ?? full
        let shrink = size.width / max(full.width, 1)
        let composition = try await AVMutableVideoComposition.videoComposition(with: asset) { request in
            var frame = RecordingFinisher.frame(request.sourceImage, at: request.compositionTime.seconds, plan: plan, scale: scale, style: style,
                                                timeline: timeline, mosaics: mosaics)
            if abs(shrink - 1) > 0.001 {
                frame = frame.transformed(by: CGAffineTransform(scaleX: shrink, y: size.height / max(full.height, 1)))
            }
            request.finish(with: frame, context: nil)
        }
        composition.renderSize = size
        return composition
    }

    /// 去掉键盘声: the microphone's track (the mono one; the Mac's sound is stereo) turned down
    /// around each key press in `typing` (times on `asset`). Nil when there's nothing to do.
    @MainActor
    static func keyNoiseMix(for asset: AVAsset, typing: [Double]) async -> AVAudioMix? {
        guard !typing.isEmpty, let tracks = try? await asset.loadTracks(withMediaType: .audio) else { return nil }
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        let ranges = KeyNoise.quietRanges(typing: typing, duration: duration)
        var parameters: [AVAudioMixInputParameters] = []
        for track in tracks {
            let formats = (try? await track.load(.formatDescriptions)) ?? []
            let channels = formats.compactMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame }.max() ?? 0
            guard channels == 1 else { continue }
            let input = AVMutableAudioMixInputParameters(track: track)
            func time(_ seconds: Double) -> CMTime { CMTime(seconds: max(0, seconds), preferredTimescale: 48000) }
            let ramp = KeyNoise.ramp, level = Float(KeyNoise.level)
            for range in ranges where range.upperBound - range.lowerBound > ramp * 2 {
                input.setVolumeRamp(fromStartVolume: 1, toEndVolume: level,
                                    timeRange: CMTimeRange(start: time(range.lowerBound), duration: time(ramp)))
                input.setVolume(level, at: time(range.lowerBound + ramp))
                input.setVolumeRamp(fromStartVolume: level, toEndVolume: 1,
                                    timeRange: CMTimeRange(start: time(range.upperBound - ramp), duration: time(ramp)))
            }
            parameters.append(input)
        }
        guard !parameters.isEmpty else { return nil }
        let mix = AVMutableAudioMix()
        mix.inputParameters = parameters
        return mix
    }

    /// Writes `asset` with `composition` as an H.264 MP4 at `bitRate`, its sound mixed into one
    /// AAC track. `progress` gets 0…1 as it goes. A file already at `url` is only replaced once
    /// the new one is done.
    static func write(_ asset: AVAsset, composition: AVVideoComposition, audioMix: AVAudioMix? = nil, bitRate: Double, to url: URL,
                      progress: @escaping @Sendable (Double) -> Void) async throws {
        try await FileManager.default.replaceFile(at: url) { temporary in
            try await encode(asset, composition: composition, audioMix: audioMix, bitRate: bitRate, to: temporary, progress: progress)
        }
    }

    private static func encode(_ asset: AVAsset, composition: AVVideoComposition, audioMix: AVAudioMix?, bitRate: Double, to url: URL,
                               progress: @escaping @Sendable (Double) -> Void) async throws {
        let duration = try await asset.load(.duration).seconds
        let pictures = try await asset.loadTracks(withMediaType: .video)
        let sounds = try await asset.loadTracks(withMediaType: .audio)
        let reader = try AVAssetReader(asset: asset)
        let pictureOut = AVAssetReaderVideoCompositionOutput(videoTracks: pictures, videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        pictureOut.videoComposition = composition
        reader.add(pictureOut)

        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let size = composition.renderSize
        let pictureIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: Int(bitRate),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalDurationKey: 2,
            ] as [String: Any],
        ])
        pictureIn.expectsMediaDataInRealTime = false
        writer.add(pictureIn)
        var pumps = [SamplePump(input: pictureIn) {
            let sample = pictureOut.copyNextSampleBuffer()
            if let sample { progress(min(1, CMSampleBufferGetPresentationTimeStamp(sample).seconds / max(duration, 0.01))) }
            return sample
        }]

        if !sounds.isEmpty {
            let soundOut = AVAssetReaderAudioMixOutput(audioTracks: sounds, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
            ])
            soundOut.audioMix = audioMix
            reader.add(soundOut)
            let soundIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: Int(ExportPreset.audioBitRate),
            ])
            writer.add(soundIn)
            pumps.append(SamplePump(input: soundIn, output: soundOut))
        }

        guard reader.startReading(), writer.startWriting() else { throw writer.error ?? reader.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        let allWritten = await withTaskGroup(of: Bool.self) { group in
            for pump in pumps { group.addTask { await pump.run() } }
            var allWritten = true
            for await written in group where !written {
                allWritten = false
                // The writer has given up (a full disk, say) and won't ask the others for more.
                pumps.forEach { $0.cancel() }
            }
            return allWritten
        }
        guard allWritten else {
            let error = writer.error
            reader.cancelReading()
            if writer.status == .writing { writer.cancelWriting() }
            throw error ?? CocoaError(.fileWriteUnknown)
        }
        await writer.finishWriting()
        guard reader.status == .completed, writer.status == .completed else {
            throw writer.error ?? reader.error ?? CocoaError(.fileWriteUnknown)
        }
    }
}

/// Copies one track's samples into a writer input as fast as the writer takes them.
final class SamplePump: @unchecked Sendable {
    let input: AVAssetWriterInput
    let next: () -> CMSampleBuffer?
    private let queue = DispatchQueue(label: "com.pixsnap.PixSnap.export")
    /// While it runs; only touched on `queue`.
    private var running: CheckedContinuation<Bool, Never>?

    init(input: AVAssetWriterInput, output: AVAssetReaderOutput) {
        self.input = input
        next = { output.copyNextSampleBuffer() }
    }

    init(input: AVAssetWriterInput, next: @escaping () -> CMSampleBuffer?) {
        self.input = input
        self.next = next
    }

    /// Returns when every sample is written, or false when the writer failed or it was cancelled.
    func run() async -> Bool {
        await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            queue.sync { running = done }
            input.requestMediaDataWhenReady(on: queue) { [self] in
                while running != nil, input.isReadyForMoreMediaData {
                    guard let sample = next() else { return finish(true) }
                    guard input.append(sample) else { return finish(false) }
                }
            }
        }
    }

    func cancel() {
        queue.async { self.finish(false) }
    }

    private func finish(_ written: Bool) {
        guard let running else { return }
        self.running = nil
        input.markAsFinished()
        running.resume(returning: written)
    }
}
