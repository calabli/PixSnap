import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Multi-display geometry in AppKit's global coordinates: bottom-left origin at the primary
/// display's bottom-left corner. Other displays can sit at negative x or above the primary.
public enum ScreenGeometry {
    /// Converts a CoreGraphics global rect (window bounds, display bounds), whose origin is the
    /// primary display's top-left corner with y growing down, to AppKit coordinates.
    public static func appKitRect(fromCGRect rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryScreenHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Whether `point` is on the screen with `frame`, using AppKit's mouse rules: the left and top
    /// edges belong to the screen, the right and bottom edges to its neighbours.
    public static func screen(_ frame: CGRect, containsMouse point: CGPoint) -> Bool {
        point.x >= frame.minX && point.x < frame.maxX && point.y > frame.minY && point.y <= frame.maxY
    }

    /// Indices of `frames` with the screen under `point` first and the rest in their original order.
    public static func indicesStartingWithScreen(under point: CGPoint, in frames: [CGRect]) -> [Int] {
        let under = frames.indices.filter { screen(frames[$0], containsMouse: point) }
        return under + frames.indices.filter { !under.contains($0) }
    }

    /// Whether at least `minimumVisible` points of `frame`, in both directions, are on some screen,
    /// so its window can still be seen and dragged back.
    public static func isReachable(_ frame: CGRect, on screens: [CGRect], minimumVisible: CGFloat = 40) -> Bool {
        screens.contains { screen in
            let overlap = frame.intersection(screen)
            return !overlap.isNull && overlap.width >= minimumVisible && overlap.height >= minimumVisible
        }
    }

    /// `size` centered in `container`, rounded to whole points.
    public static func centered(_ size: CGSize, in container: CGRect) -> CGRect {
        CGRect(
            x: (container.midX - size.width / 2).rounded(),
            y: (container.midY - size.height / 2).rounded(),
            width: size.width,
            height: size.height
        )
    }

    /// `size` shrunk to leave at least `margins` (both sides together) of `container` free, and to
    /// at most `maximumScale` of itself; never enlarged. Rounded to whole points.
    public static func fitted(_ size: CGSize, in container: CGRect, margins: CGSize, maximumScale: CGFloat = 1) -> CGSize {
        let scale = min(maximumScale, (container.width - margins.width) / max(size.width, 1), (container.height - margins.height) / max(size.height, 1))
        return CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
    }

    /// Where a floating capture of `size` goes: centered on `center` as far as it fits in
    /// `visible`, shrunk when it's too big, with room left under it for its bar.
    public static func floatingFrame(for size: CGSize, around center: CGPoint, in visible: CGRect) -> CGRect {
        let fitted = floatingSize(for: size, in: visible)
        return CGRect(origin: CGPoint(x: floatingX(width: fitted.width, around: center.x, in: visible),
                                      y: min(max(center.y - fitted.height / 2, visible.minY + 50), visible.maxY - fitted.height - 10)),
                      size: fitted)
    }

    /// Like `floatingFrame(for:around:in:)`, hanging down from `top` (or the top of `visible`)
    /// instead of centered: a long screenshot starts where its region did.
    public static func floatingFrame(for size: CGSize, centerX: CGFloat, top: CGFloat, in visible: CGRect) -> CGRect {
        let fitted = floatingSize(for: size, in: visible)
        return CGRect(origin: CGPoint(x: floatingX(width: fitted.width, around: centerX, in: visible),
                                      y: min(top, visible.maxY - 10) - fitted.height),
                      size: fitted)
    }

    /// The size a floating capture gets on a screen: its own, or what fits with the bar under it.
    public static func floatingSize(for size: CGSize, in visible: CGRect) -> CGSize {
        fitted(size, in: visible, margins: CGSize(width: 40, height: 60))
    }

    private static func floatingX(width: CGFloat, around center: CGFloat, in visible: CGRect) -> CGFloat {
        min(max(center - width / 2, visible.minX + 10), visible.maxX - width - 10)
    }
}
