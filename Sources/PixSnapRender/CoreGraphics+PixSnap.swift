import CoreGraphics
import CoreImage
import PixSnapCore

extension CGColorSpace {
    /// What everything PixSnap draws itself is in.
    static let pixSnap = CGColorSpace(name: CGColorSpace.sRGB)!
}

extension CGContext {
    /// An 8-bit sRGB bitmap to draw in, its pixels RGBA with no padding between rows; nil when it
    /// can't be made that big.
    public static func rgba(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: .pixSnap, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// A copy of the pixels of a context made with `rgba(width:height:)`, top row first.
    public var rgbaBytes: [UInt8] {
        guard let data else { return [] }
        return [UInt8](UnsafeRawBufferPointer(start: data, count: bytesPerRow * height))
    }
}

extension CIContext {
    /// Making one sets up a GPU pipeline, so every filter shares this one; it's safe from any thread.
    /// It keeps no intermediate results, which would hold on to a screenful of memory.
    static let pixSnap = CIContext(options: [.cacheIntermediates: false])
}

extension RGB {
    var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
}
