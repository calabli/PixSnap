@preconcurrency import AVFoundation
import PixSnapCore
import PixSnapRender

/// Writes a recording as 精修 has it.
@MainActor
enum StudioExporter {
    /// To `url` for `preset`, or as a GIF if that's what `url` is. `status` gets how it's going,
    /// in words. Returns the file's size in bytes.
    static func export(_ asset: AVAsset, _ state: StudioState, preset: ExportPreset, to url: URL,
                       status: @escaping @MainActor @Sendable (String) -> Void) async throws -> Int {
        let preset = url.pathExtension.lowercased() == "gif" ? .gif : preset
        let edited = try await StudioMedia.edited(asset, edit: state.edit, duration: state.duration)
        let length = state.edit.editedDuration(of: state.duration)
        let settings = preset.settings(size: state.outputSize, duration: length)
        let composition = try await StudioMedia.composition(for: edited, state: state, plan: state.editedPlan, outputSize: settings.size)
        // A GIF is made from a video written first.
        let target = preset == .gif ? FileManager.default.temporaryDirectory.appendingPathComponent("PixSnap-\(UUID().uuidString).mp4") : url
        // Made for this export and never changed after.
        nonisolated(unsafe) let audioMix = await StudioMedia.keyNoiseMix(for: edited, typing: state.editedTyping)
        try await StudioMedia.write(edited, composition: composition, audioMix: audioMix, bitRate: settings.bitRate, to: target) { fraction in
            Task { @MainActor in status(String(format: "正在导出… %d%%", Int(fraction * 100))) }
        }
        if preset == .gif {
            status("正在做 GIF…")
            defer { try? FileManager.default.removeItem(at: target) }
            try await GIFExporter.export(target, duration: length, to: url)
        }
        return (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }
}
