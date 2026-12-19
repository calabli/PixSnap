import Foundation
import PixSnapCore
import PixSnapRender

/// What 精修 was last set to, so the next recording starts the same.
enum StudioPreferences {
    /// The backgrounds to choose from; nil colors for none. Saved by index, so only add at the end.
    static let backgrounds: [(name: String, colors: (RGB, RGB)?)] = [
        ("蓝紫", (RGB(0.56, 0.72, 1), RGB(0.43, 0.42, 0.94))),
        ("暖色", (RGB(1, 0.81, 0.54), RGB(1, 0.54, 0.48))),
        ("薄荷", (RGB(0.61, 0.91, 0.77), RGB(0.25, 0.73, 0.63))),
        ("石墨", (RGB(0.36, 0.36, 0.38), RGB(0.17, 0.17, 0.18))),
        ("无背景", nil),
    ]
    private static let styleKey = "studioStyle"
    private static let keyNoiseKey = "studioRemovesKeyNoise"
    private static let presetKey = "studioPreset"

    /// Which of `backgrounds` `style` has; the first if it's none of them.
    static func backgroundIndex(of style: RecordingFinisher.Style) -> Int {
        backgrounds.firstIndex { entry in
            switch (entry.colors, style.background) {
            case (nil, nil): true
            case let (a?, b?): a.0 == b.0 && a.1 == b.1
            default: false
            }
        } ?? 0
    }

    static func style(in defaults: UserDefaults = .standard) -> RecordingFinisher.Style {
        var style = RecordingFinisher.Style()
        guard let saved = defaults.dictionary(forKey: styleKey) else { return style }
        style.zooms = saved["zooms"] as? Bool ?? style.zooms
        style.zoomScale = saved["zoomScale"] as? Double ?? style.zoomScale
        style.hold = saved["hold"] as? Double ?? style.hold
        style.padding = saved["padding"] as? Double ?? style.padding
        style.cornerRadius = saved["cornerRadius"] as? Double ?? style.cornerRadius
        style.clickEffects = saved["clickEffects"] as? Bool ?? style.clickEffects
        style.pointerHalo = saved["pointerHalo"] as? Bool ?? style.pointerHalo
        style.showsKeys = saved["showsKeys"] as? Bool ?? style.showsKeys
        if let index = saved["background"] as? Int, backgrounds.indices.contains(index) { style.background = backgrounds[index].colors }
        return style
    }

    static func save(_ style: RecordingFinisher.Style, in defaults: UserDefaults = .standard) {
        defaults.set(["zooms": style.zooms, "zoomScale": style.zoomScale, "hold": style.hold, "padding": style.padding,
                      "cornerRadius": style.cornerRadius, "background": backgroundIndex(of: style), "clickEffects": style.clickEffects,
                      "pointerHalo": style.pointerHalo, "showsKeys": style.showsKeys], forKey: styleKey)
    }

    static var removesKeyNoise: Bool {
        get { UserDefaults.standard.object(forKey: keyNoiseKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: keyNoiseKey) }
    }

    static var preset: ExportPreset {
        get { ExportPreset(rawValue: UserDefaults.standard.string(forKey: presetKey) ?? "") ?? .original }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: presetKey) }
    }
}
