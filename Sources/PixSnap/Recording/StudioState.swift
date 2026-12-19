import Foundation
import PixSnapCore
import PixSnapRender

/// A recording in 精修 and everything done to it: all that playing or exporting it needs. Times
/// are on the recording unless they say edited.
struct StudioState {
    /// Nil for a recording without one beside it.
    let timeline: RecordingTimeline?
    /// The recording's own, known once it's read.
    var duration = 0.0
    var videoSize = CGSize(width: 1920, height: 1080)
    var pixelsPerPoint: CGFloat = 2

    var style: RecordingFinisher.Style
    var removesKeyNoise = true
    /// What's been cut or sped up.
    var edit = VideoEdit()
    /// Clicks (by their time) whose zoom was switched off.
    var disabledClicks: Set<Double> = []
    /// Boxes covered with mosaic.
    var mosaics: [MosaicRegion] = []

    init(timeline: RecordingTimeline?, style: RecordingFinisher.Style) {
        self.timeline = timeline
        self.style = style
    }

    /// The part kept beside the recording.
    var project: StudioProject {
        get { StudioProject(changes: edit.changes, disabledClicks: disabledClicks.sorted(), mosaics: mosaics) }
        set {
            edit = VideoEdit(changes: newValue.changes)
            disabledClicks = Set(newValue.disabledClicks)
            mosaics = newValue.mosaics
        }
    }

    /// The finished video's size in pixels.
    var outputSize: CGSize { RecordingFinisher.outputSize(video: videoSize, scale: pixelsPerPoint, style: style) }

    // MARK: Zooms

    /// Every zoom the clicks make, and whether it's on; none when zooming is off.
    var zooms: [(segment: ZoomPlan.Segment, on: Bool)] {
        style.plan(for: timeline).segments.map { segment in
            (segment, !segment.focus.allSatisfy { disabledClicks.contains($0.t) })
        }
    }

    /// Switches the zoom made by `clicks` off, or back on.
    mutating func toggleZoom(_ clicks: [Double]) {
        if clicks.allSatisfy(disabledClicks.contains) {
            disabledClicks.subtract(clicks)
        } else {
            disabledClicks.formUnion(clicks)
        }
    }

    // MARK: On the edited time

    var editedTimeline: RecordingTimeline? { timeline?.edited(by: edit, duration: duration) }

    /// The zooms that are on.
    var editedPlan: ZoomPlan {
        guard var zoomed = timeline else { return ZoomPlan(segments: []) }
        zoomed.clicks.removeAll { disabledClicks.contains($0.t) }
        return style.plan(for: zoomed.edited(by: edit, duration: duration))
    }

    var editedMosaics: [MosaicRegion] { project.mosaics(editedBy: edit, duration: duration) }

    /// The typing to quiet; nothing when 去掉键盘声 is off.
    var editedTyping: [Double] {
        guard removesKeyNoise, let timeline else { return [] }
        return timeline.typing.compactMap { edit.editedTime($0, duration: duration) }
    }

    /// Where recording time `t` plays: the end of a cut it falls in.
    func playTime(for t: Double) -> Double {
        if let time = edit.editedTime(t, duration: duration) { return time }
        let cut = edit.changes.first { $0.isCut && $0.start <= t && t <= $0.end }
        return cut.flatMap { edit.editedTime($0.end + 0.001, duration: duration) } ?? 0
    }
}
