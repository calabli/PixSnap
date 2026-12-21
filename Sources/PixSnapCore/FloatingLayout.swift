import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Where a floating capture and the bar under it go, and the steps it zooms in.
public struct FloatingLayout: Equatable, Sendable {
    /// In global coordinates.
    public let window: CGRect
    /// In the window.
    public let image: CGRect
    public let bar: CGRect

    /// Between the image and the bar.
    private static let gap: CGFloat = 6

    /// The bar goes under the image, right-aligned. When the image reaches the bottom of the screen
    /// it goes above instead, and when there's no room either way it sits inside the image's bottom edge.
    public init(imageFrame: CGRect, barSize: CGSize, visible: CGRect) {
        let width = max(imageFrame.width, barSize.width)
        let imageX = width - imageFrame.width
        let barX = width - barSize.width
        let outsideHeight = barSize.height + Self.gap
        let imageY: CGFloat
        if imageFrame.minY - outsideHeight >= visible.minY {
            window = CGRect(x: imageFrame.maxX - width, y: imageFrame.minY - outsideHeight, width: width, height: imageFrame.height + outsideHeight)
            imageY = outsideHeight
            bar = CGRect(origin: CGPoint(x: barX, y: 0), size: barSize)
        } else if imageFrame.maxY + outsideHeight <= visible.maxY {
            window = CGRect(x: imageFrame.maxX - width, y: imageFrame.minY, width: width, height: imageFrame.height + outsideHeight)
            imageY = 0
            bar = CGRect(origin: CGPoint(x: barX, y: imageFrame.height + Self.gap), size: barSize)
        } else {
            window = CGRect(x: imageFrame.maxX - width, y: imageFrame.minY, width: width, height: imageFrame.height)
            imageY = 0
            bar = CGRect(origin: CGPoint(x: max(0, barX - 8), y: 8), size: barSize)
        }
        image = CGRect(x: imageX, y: imageY, width: imageFrame.width, height: imageFrame.height)
    }

    /// Where an image floating at `frame` goes when editing has changed its size from `old` to `new`
    /// (a crop): its top-left corner stays, and so does its zoom, unless that leaves it too small.
    public static func frame(_ frame: CGRect, resizedFrom old: CGSize, to new: CGSize) -> CGRect {
        let zoomed = size(new, atZoom: old.width > 0 ? frame.width / old.width : 1) ?? new
        return CGRect(x: frame.minX, y: frame.maxY - zoomed.height, width: zoomed.width, height: zoomed.height)
    }

    // MARK: Zoom

    /// 1 is the image's real size.
    private static let zoomSteps: [CGFloat] = [0.1, 0.25, 0.33, 0.5, 0.67, 0.75, 1, 1.25, 1.5, 2, 3, 4]

    /// `step` -1 goes out a step from `zoom`, 1 in a step, 0 back to 100%.
    public static func zoom(_ zoom: CGFloat, by step: Int) -> CGFloat {
        switch step {
        case ..<0: zoomSteps.last { $0 < zoom - 0.005 } ?? zoomSteps[0]
        case 1...: zoomSteps.first { $0 > zoom + 0.005 } ?? zoomSteps[zoomSteps.count - 1]
        default: 1
        }
    }

    /// An image of `size` at `zoom`, kept within the smallest and largest step; nil when it would
    /// be too small to handle.
    public static func size(_ size: CGSize, atZoom zoom: CGFloat) -> CGSize? {
        let clamped = min(max(zoom, zoomSteps[0]), zoomSteps[zoomSteps.count - 1])
        let zoomed = CGSize(width: (size.width * clamped).rounded(), height: (size.height * clamped).rounded())
        return zoomed.width >= 16 && zoomed.height >= 16 ? zoomed : nil
    }
}
