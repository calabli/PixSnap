import AppKit
import PixSnapCore
import PixSnapRender
import XCTest
@testable import PixSnap

@MainActor
final class StudioTests: XCTestCase {
    private func state() -> StudioState {
        var timeline = RecordingTimeline(width: 800, height: 600)
        timeline.clicks = [.init(t: 2, x: 100, y: 100), .init(t: 20, x: 400, y: 300)]
        timeline.typing = [1, 5, 10]
        var state = StudioState(timeline: timeline, style: RecordingFinisher.Style())
        state.duration = 30
        return state
    }

    func testZoomsSwitchOffAndOn() {
        var state = state()
        XCTAssertEqual(state.zooms.map(\.on), [true, true])
        state.toggleZoom([2])
        XCTAssertEqual(state.zooms.map(\.on), [false, true])
        XCTAssertEqual(state.editedPlan.segments.count, 1)
        XCTAssertEqual(state.editedTimeline?.clicks.count, 2, "its click is still drawn")
        XCTAssertTrue(StudioInspector.zoomText(state).contains("2 次点击，合成 2 段放大（关掉了 1 段）"))
        state.toggleZoom([2])
        XCTAssertEqual(state.editedPlan.segments.count, 2)
        state.style.zooms = false
        XCTAssertTrue(state.zooms.isEmpty)
        XCTAssertEqual(StudioInspector.zoomText(state), "记录到 2 次点击。")
    }

    func testPlaysFromTheEndOfACut() {
        var state = state()
        state.edit.apply(.init(start: 4, end: 6, speed: 0))
        XCTAssertEqual(state.playTime(for: 3), 3, accuracy: 0.01)
        XCTAssertEqual(state.playTime(for: 5), 4, accuracy: 0.01)
        XCTAssertEqual(state.playTime(for: 10), 8, accuracy: 0.01)
        XCTAssertEqual(state.editedTyping, [1, 8], "typing in the cut is gone")
        state.removesKeyNoise = false
        XCTAssertTrue(state.editedTyping.isEmpty)
    }

    func testProjectComesBackAsItWas() {
        var state = state()
        state.edit.apply(.init(start: 4, end: 6, speed: 4))
        state.toggleZoom([20])
        state.mosaics = [MosaicRegion(x: 0.1, y: 0.1, width: 0.2, height: 0.2, start: 0, end: 3)]
        var other = self.state()
        other.project = state.project
        XCTAssertEqual(other.project, state.project)
        XCTAssertEqual(other.edit, state.edit)
    }

    func testStyleIsRemembered() throws {
        let name = "PixSnapTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(StudioPreferences.style(in: defaults), RecordingFinisher.Style())
        for background in StudioPreferences.backgrounds {
            var style = RecordingFinisher.Style(zooms: false, zoomScale: 2.5, hold: 3, background: background.colors, padding: 20, cornerRadius: 5)
            style.showsKeys = false
            StudioPreferences.save(style, in: defaults)
            XCTAssertEqual(StudioPreferences.style(in: defaults), style, background.name)
        }
    }

    func testEditBarSaysWhatIsSelectedOrSaved() {
        var edit = VideoEdit()
        XCTAssertTrue(StudioEditBar.text(selection: nil, edit: edit, duration: 90).hasPrefix("在轨道上拖选"))
        XCTAssertEqual(StudioEditBar.text(selection: 5 ... 65.5, edit: edit, duration: 90), "选中 0:05.0 – 1:05.5（60.5 秒）")
        edit.apply(.init(start: 0, end: 10, speed: 0))
        XCTAssertEqual(StudioEditBar.text(selection: nil, edit: edit, duration: 90), "成片 1:20.0，比原来短 10.0 秒。")
    }

    func testControlsSendTheWholeStyle() throws {
        var state = state()
        state.style = RecordingFinisher.Style(zoomScale: 2.5, hold: 3, background: nil, padding: 20, cornerRadius: 5)
        let inspector = StudioInspector(state: state)
        var sent: [RecordingFinisher.Style] = []
        inspector.onStyle = { sent.append($0) }
        try button("点击时自动放大", in: inspector).performClick(nil)
        state.style.zooms = false
        XCTAssertEqual(sent, [state.style], "only the zoom changed")
        var removes: [Bool] = []
        inspector.onRemovesKeyNoise = { removes.append($0) }
        try button("去掉键盘声", in: inspector).performClick(nil)
        XCTAssertEqual(removes, [false])
        var adds = 0
        inspector.onAddMosaic = { adds += 1 }
        try button("添加打码框", in: inspector).performClick(nil)
        XCTAssertEqual(adds, 1)
    }

    func testEditBarSendsTheSpeed() throws {
        let bar = StudioEditBar()
        var speeds: [Double?] = []
        bar.onChange = { speeds.append($0) }
        bar.show(selection: nil, edit: VideoEdit(), duration: 10)
        try button("剪掉", in: bar).performClick(nil)
        XCTAssertEqual(speeds, [], "nothing selected")
        bar.show(selection: 1 ... 2, edit: VideoEdit(), duration: 10)
        for title in ["剪掉", "加速 4×", "恢复原样"] { try button(title, in: bar).performClick(nil) }
        XCTAssertEqual(speeds, [0, 4, nil])
    }

    private func button(_ title: String, in view: NSView) throws -> NSButton {
        func find(_ view: NSView) -> NSButton? {
            if let button = view as? NSButton, button.title == title { return button }
            return view.subviews.lazy.compactMap(find).first
        }
        return try XCTUnwrap(find(view), title)
    }
}
