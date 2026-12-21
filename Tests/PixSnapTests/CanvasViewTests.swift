import AppKit
import PixSnapCore
import XCTest
@testable import PixSnap

@MainActor
final class CanvasViewTests: XCTestCase {
    func testRestylingTheSelectionChangesOnlyWhatWasPicked() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let capture = Capture(image: try XCTUnwrap(context.makeImage()), scale: 1)
        let arrow = Annotation(shape: .arrow(from: CGPoint(x: 20, y: 50), to: CGPoint(x: 180, y: 50)), color: .red,
                               lineWidth: StrokeWidth.thick.lineWidth, arrowStyle: .double)
        var history = EditHistory(AnnotationDocument(canvasSize: capture.pointSize))
        history.apply { $0.add(arrow) }
        let canvas = CanvasView(capture: capture, history: history)
        let window = NSWindow(contentRect: canvas.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = canvas

        canvas.tool = .select
        canvas.strokeWidth = .thin
        canvas.arrowStyle = .open
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: 100, y: 50), modifierFlags: [], timestamp: 0,
                                                     windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        canvas.mouseDown(with: click)
        canvas.mouseUp(with: click)

        canvas.color = .blue
        canvas.applyColorToSelection()
        var expected = arrow
        expected.color = .blue
        XCTAssertEqual(canvas.history.current.annotations, [expected], "its width and style stay")

        canvas.applyWidthToSelection()
        expected.lineWidth = StrokeWidth.thin.lineWidth
        XCTAssertEqual(canvas.history.current.annotations, [expected])
    }
}
