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
    /// The rebuild that isn't on screen yet: the recording time to go on from, and whether to play
    /// from there. Whatever interrupts it has to do it over.
    private var unfinished: (time: Double, plays: Bool)?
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
        rebuild(at: 0, playing: true)
    }

    func pause() {
        player.pause()
        unfinished?.plays = false
    }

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
        unfinished?.time = t
        player.seek(to: playerTime(for: t), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func playerTime(for t: Double) -> CMTime { CMTime(seconds: state.playTime(for: t), preferredTimescale: 600) }

    /// Plays the recording as edited from recording time `t`.
    func rebuild(at t: Double) {
        rebuild(at: t, playing: unfinished?.plays ?? (player.rate > 0))
    }

    private func rebuild(at t: Double, playing plays: Bool) {
        composing?.cancel()
        unfinished = (t, plays)
        let edit = state.edit, duration = state.duration, asset = asset
        composing = Task {
            let edited: AVAsset
            do {
                edited = try await StudioMedia.edited(asset, edit: edit, duration: duration)
            } catch {
                if !Task.isCancelled { NSLog("PixSnap could not put an edited recording together: \(error)") }
                return
            }
            guard !Task.isCancelled else { return }
            playing = edited
            player.replaceCurrentItem(with: AVPlayerItem(asset: edited))
            await applyKeyNoise()
            await applyFinish()
            guard !Task.isCancelled, let goOn = unfinished else { return }
            await player.seek(to: playerTime(for: goOn.time), toleranceBefore: .zero, toleranceAfter: .zero)
            guard !Task.isCancelled else { return }
            // Paused while it was seeking counts too.
            if unfinished?.plays == true { player.play() }
            unfinished = nil
        }
    }

    /// The finish for the current state, applied to what's playing.
    func refinish() {
        // The cut on its way still has to get there; it takes on the new finish as it does.
        if let unfinished { return rebuild(at: unfinished.time, playing: unfinished.plays) }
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
