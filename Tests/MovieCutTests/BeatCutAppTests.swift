import XCTest
import MovieCutCore
@testable import MovieCut

/// T2 拍でカット: モデルの操作(全体で 1 回の Undo・拍が無いとき)とメニュー。
@MainActor
final class BeatCutAppTests: XCTestCase {
    private func makeModel(markers: [Double], type: ClipType = .video) -> ProjectModel {
        var c = Clip(); c.id = "a"; c.type = type; c.src = "/tmp/none.mp4"; c.start = 2; c.duration = 4; c.srcDuration = 100
        var p = Project.new()
        p.tracks[0].clips = [c]
        p.markers = markers.map { Marker(time: $0, name: "ビート") }
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        m.selectedClipId = "a"
        return m
    }

    func testCutIsOneUndo() {
        let m = makeModel(markers: [3, 4, 5, 9])
        AppMenu.perform(.beatCut(nil), model: m)
        XCTAssertEqual(m.project.tracks[0].clips.map(\.start).sorted(), [2, 3, 4, 5])
        XCTAssertEqual(m.effectiveUndoManager.undoActionName, "拍でカット")
        m.effectiveUndoManager.undo()
        XCTAssertEqual(m.project.tracks[0].clips.count, 1)
        XCTAssertEqual(m.clip("a")?.duration, 4)
        XCTAssertFalse(m.effectiveUndoManager.canUndo)
    }

    func testCutWithTransitionIsOneUndo() {
        let m = makeModel(markers: [3, 4, 5])
        AppMenu.perform(.beatCut(.flash), model: m)
        let cs = m.project.tracks[0].clips.sorted { $0.start < $1.start }
        XCTAssertEqual(cs.count, 4)
        XCTAssertEqual(cs.compactMap(\.transitionOut).map(\.kind), ["flash", "flash", "flash"])
        XCTAssertEqual(cs.compactMap(\.transitionIn).map(\.kind), ["flash", "flash", "flash"])
        m.effectiveUndoManager.undo()
        XCTAssertEqual(m.project.tracks[0].clips.count, 1)
        XCTAssertNil(m.project.tracks[0].clips[0].transitionOut)
        XCTAssertFalse(m.effectiveUndoManager.canUndo)
    }

    func testNoBeatsDoesNothingAndMenuIsDisabledWithReason() {
        let m = makeModel(markers: [20])
        XCTAssertFalse(m.beatCutSelected())
        XCTAssertEqual(m.project.tracks[0].clips.count, 1)
        XCTAssertFalse(m.effectiveUndoManager.canUndo)
        XCTAssertTrue(m.statusText.contains("マーカー"))
        let s = MenuState(model: m)
        for item in AppMenuSpec.beatCutItems(s) {
            XCTAssertFalse(item.enabled)
            XCTAssertNotNil(AppMenuSpec.disabledReason(for: item, state: s))
        }
    }

    func testAudioClipOnlyOffersPlainCut() {
        let m = makeModel(markers: [3], type: .audio)
        let s = MenuState(model: m)
        let items = AppMenuSpec.beatCutItems(s)
        XCTAssertEqual(items.count, 5)
        XCTAssertTrue(items.first { $0.command == .beatCut(nil) }!.enabled)
        XCTAssertFalse(items.first { $0.command == .beatCut(.whiteOut) }!.enabled)
        XCTAssertTrue(m.beatCutSelected())
        XCTAssertEqual(m.project.tracks[0].clips.count, 2)
    }
}
