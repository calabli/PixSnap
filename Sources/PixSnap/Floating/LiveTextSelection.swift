import AppKit
import VisionKit

/// 选取文字: Live Text over a floating capture. The text in its picture is highlighted and can be
/// selected like a document's.
@MainActor
final class LiveTextSelection: NSObject, ImageAnalysisOverlayViewDelegate {
    /// Goes exactly over the picture.
    let overlay = ImageAnalysisOverlayView()
    /// Reading the text, or showing it.
    private(set) var isOn = false
    private var reading: Task<Void, Never>?

    private static let analyzer = ImageAnalyzer()

    static var isSupported: Bool { ImageAnalyzer.isSupported }

    override init() {
        super.init()
        overlay.isHidden = true
        overlay.delegate = self
        // The bar's button already turns it on and off.
        overlay.isSupplementaryInterfaceHidden = true
    }

    /// Reads `image` for text. `completion` says whether there was any (it's off again if not);
    /// it isn't called when turned off meanwhile.
    func turnOn(for image: CGImage, completion: @escaping (Bool) -> Void) {
        isOn = true
        reading?.cancel()
        reading = Task {
            let analysis = try? await Self.analyzer.analyze(image, orientation: .up, configuration: ImageAnalyzer.Configuration([.text]))
            guard !Task.isCancelled else { return }
            guard let analysis, analysis.hasResults(for: .text) else {
                turnOff()
                return completion(false)
            }
            overlay.analysis = analysis
            overlay.preferredInteractionTypes = .textSelection
            overlay.selectableItemsHighlighted = true
            overlay.isHidden = false
            completion(true)
        }
    }

    func turnOff() {
        isOn = false
        reading?.cancel()
        reading = nil
        overlay.isHidden = true
        overlay.preferredInteractionTypes = []
        overlay.analysis = nil
    }

    /// The selected text, or all of it when nothing is selected, onto the clipboard. Returns what
    /// to say about it; nil when there was nothing to copy.
    func copy() -> String? {
        let selected = overlay.selectedText
        let text = selected.isEmpty ? (overlay.analysis?.transcript ?? "") : selected
        guard !text.isEmpty else { return nil }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        return selected.isEmpty ? "已复制全部文字" : "已复制"
    }

    /// The image fills the overlay exactly.
    func contentsRect(for overlayView: ImageAnalysisOverlayView) -> CGRect {
        CGRect(x: 0, y: 0, width: 1, height: 1)
    }
}
