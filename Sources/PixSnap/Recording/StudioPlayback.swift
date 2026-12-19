@preconcurrency import AVFoundation
import AVKit
import AppKit
import PixSnapCore
import PixSnapRender

/// Plays a recording in 精修 as edited, with its finish applied live. Whoever changes `state` says
/// how much of it to redo: `rebuild` after a cut, `refinish` for the look, `requiet` for the sound.
@MainActor
final class StudioPlayback {
    var state: StudioState
    let view = AVPlayerView()
    /// The player's time moved (on the edited time).
    var onTime: ((Double) -> Void)?
    /// It started or stopped, however it did.
    var onPlayingChanged: (() -> Void)?
    /// The finish for the current state is on the picture.
    var onFinished: (() -> Void)?

    /// The zoom plan playing now, for placing the mosaic boxes.
    private(set) var plan = ZoomPlan(segments: [])

    private let asset: AVAsset
    private let player = AVPlayer()
    /// What's playing: the recording as edited.
    private var playing: AVAsset?
    private var composing: Task<Void, Never>?
    private var timeObserver: Any?
    private var statusObserver: NSKeyValueObservation?

    init(asset: AVAsset, state: StudioState) {
        self.asset = asset
        self.state = state
        view.player = player
        view.controlsStyle = .inline
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor(white: 0.1, alpha: 1).cgColor
    }

    var isPaused: Bool { player.rate == 0 && playing != nil }
    /// On the edited time.
    var time: Double {
        let time = player.currentTime().seconds
        return time.isFinite ? time : 0
    }

    func start() {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.onTime?(time.seconds) }
        }
        statusObserver = player.observe(\.timeControlStatus) { [weak self] _, _ in
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.onPlayingChanged?() } }
        }
        rebuild(at: 0)
        player.play()
    }

    func pause() { player.pause() }

    /// Stops for good.
    func close() {
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        statusObserver = nil
        composing?.cancel()
    }

    /// To recording time `t`.
    func seek(to t: Double) {
        player.seek(to: playerTime(for: t), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func playerTime(for t: Double) -> CMTime { CMTime(seconds: state.playTime(for: t), preferredTimescale: 600) }

    /// Plays the recording as edited from recording time `t`.
    func rebuild(at t: Double) {
        composing?.cancel()
        let edit = state.edit, duration = state.duration, asset = asset, wasPlaying = player.rate > 0
        composing = Task {
            guard let edited = try? await StudioMedia.edited(asset, edit: edit, duration: duration), !Task.isCancelled else { return }
            playing = edited
            player.replaceCurrentItem(with: AVPlayerItem(asset: edited))
            await applyKeyNoise()
            await applyFinish()
            await player.seek(to: playerTime(for: t), toleranceBefore: .zero, toleranceAfter: .zero)
            if wasPlaying, !Task.isCancelled { player.play() }
        }
    }

    /// The finish for the current state, applied to what's playing.
    func refinish() {
        composing?.cancel()
        composing = Task { await applyFinish() }
    }

    /// 去掉键盘声 as the current state has it.
    func requiet() {
        Task { await applyKeyNoise() }
    }

    private func applyFinish() async {
        guard let playing else { return }
        let plan = state.editedPlan
        guard let composition = try? await StudioMedia.composition(for: playing, state: state, plan: plan), !Task.isCancelled else { return }
        player.currentItem?.videoComposition = composition
        self.plan = plan
        // Paused, the picture only redraws when asked.
        if player.rate == 0, let item = player.currentItem {
            await player.seek(to: item.currentTime(), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        onFinished?()
    }

    private func applyKeyNoise() async {
        guard let playing, let item = player.currentItem else { return }
        item.audioMix = await StudioMedia.keyNoiseMix(for: playing, typing: state.editedTyping)
    }
}
