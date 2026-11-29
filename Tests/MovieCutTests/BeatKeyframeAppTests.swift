import XCTest
import MovieCutCore
@testable import MovieCut

/// V7 ビートでアニメーション: モデルの操作(Undo・拍が無いとき)とメニュー。
@MainActor
final class BeatKeyframeAppTests: XCTestCase {
    private func makeModel(markers: [Double]) -> ProjectModel {
        var c = Clip(); c.id = "a"; c.type = .image; c.src = "/tmp/none.png"; c.start = 2; c.duration = 4
        var p = Project.new()
        p.tracks[0].clips = [c]
        p.markers = markers.map { Marker(time: $0, name: "ビート") }
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        m.selectedClipId = "a"
        return m
    }

    func testPulseWritesKeysWithOneUndo() {
        let m = makeModel(markers: [2, 2.5, 3, 9])
        AppMenu.perform(.beatKeyframe(.pulseMedium), model: m)
        XCTAssertEqual(m.clip("a")?.keyframes["scale"]?.contains { abs($0.t - 0.5) < 1e-9 && abs($0.v - 1.15) < 1e-9 }, true)
        XCTAssertEqual(m.effectiveUndoManager.undoActionName, "ビートでアニメーション: 拍で拡大パルス（中）")
        m.effectiveUndoManager.undo()
        XCTAssertTrue(m.clip("a")!.keyframes.isEmpty)
    }

    func testNoBeatsDoesNothingAndSaysSo() {
        let m = makeModel(markers: [20])
        XCTAssertFalse(m.applyBeatKeyframe(.pulseMedium))
        XCTAssertTrue(m.clip("a")!.keyframes.isEmpty)
        XCTAssertFalse(m.effectiveUndoManager.canUndo)
        XCTAssertTrue(m.statusText.contains("マーカー"))
        // メニューも無効で、理由が出る。シェイクは拍が無くても使える
        let s = MenuState(model: m)
        let items = AppMenuSpec.beatKeyframeItems(s)
        XCTAssertFalse(items.first { $0.command == .beatKeyframe(.pulseMedium) }!.enabled)
        XCTAssertNotNil(AppMenuSpec.disabledReason(for: items.first { $0.command == .beatKeyframe(.pulseMedium) }!, state: s))
        XCTAssertTrue(items.first { $0.command == .beatKeyframe(.shakeMedium) }!.enabled)
        XCTAssertTrue(m.applyBeatKeyframe(.shakeMedium))
        XCTAssertFalse(m.clip("a")!.keyframes["x"]!.isEmpty)
    }
}
