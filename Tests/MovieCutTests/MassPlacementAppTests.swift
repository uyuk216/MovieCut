import XCTest
import MovieCutCore
@testable import MovieCut

/// T3 量産配置: メニュー表・無効の理由、1 回の Undo、ロック、選択。
@MainActor
final class MassPlacementAppTests: XCTestCase {
    private func makeModel() -> ProjectModel {
        var p = Project.new()
        var a = Clip(); a.id = "a"; a.type = .audio; a.src = "/tmp/a.wav"; a.start = 1; a.duration = 0.5; a.srcDuration = 3; a.volume = 1
        var b = Clip(); b.id = "b"; b.type = .audio; b.src = "/tmp/b.wav"; b.start = 4; b.duration = 2; b.srcDuration = 3; b.volume = 1
        var i = Clip(); i.id = "i"; i.type = .image; i.src = "/tmp/none.png"; i.start = 0; i.duration = 1
        p.tracks[0].clips = [a]
        p.tracks[1].clips = [b]
        p.tracks[2].clips = [i]
        var v = Clip(); v.id = "v"; v.type = .voice; v.src = "/tmp/v.wav"; v.start = 8; v.duration = 1; v.srcDuration = 1; v.volume = 1
        while p.tracks.count < 4 { p.tracks.append(Track(name: "レイヤー\(p.tracks.count + 1)")) }
        p.tracks[3].clips = [v]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        return m
    }

    private func state(_ configure: (inout MenuState) -> Void = { _ in }) -> MenuState {
        var s = MenuState()
        s.hasDocument = true; s.canExport = true
        s.resolutionKey = "1920x1080"; s.codec = "h264"; s.bg = "#000000"
        configure(&s)
        return s
    }

    func testMenuItemsAndReasons() {
        let s0 = state()
        for item in [AppMenuSpec.intervalPlaceItem(s0), AppMenuSpec.sequencePlaceItem(s0)] {
            XCTAssertNil(item.shortcut)
            XCTAssertFalse(item.enabled)
            XCTAssertNotNil(AppMenuSpec.disabledReason(for: item, state: s0))
        }
        XCTAssertEqual(AppMenuSpec.intervalPlaceItem(s0).title, "等間隔にクリップを並べる…")
        XCTAssertEqual(AppMenuSpec.sequencePlaceItem(s0).title, "選択クリップを複製して量産配置…")
        XCTAssertTrue(AppMenuSpec.intervalPlaceItem(state { $0.canIntervalPlace = true }).enabled)
        XCTAssertTrue(AppMenuSpec.sequencePlaceItem(state { $0.canSequencePlace = true }).enabled)
        let all = AppMenuSpec.all(state())
        XCTAssertTrue(all.contains { $0.command == .intervalPlace })
        XCTAssertTrue(all.contains { $0.command == .sequencePlace })
    }

    func testMenuStateFollowsSelection() {
        let m = makeModel()
        var s = MenuState(model: m)
        XCTAssertFalse(s.canIntervalPlace); XCTAssertFalse(s.canSequencePlace)
        m.selectedClipId = "i"; s = MenuState(model: m)
        XCTAssertFalse(s.canIntervalPlace, "画像は等間隔配置の対象外(音のあるクリップのみ)")
        m.selectedClipId = "a"; s = MenuState(model: m)
        XCTAssertTrue(s.canIntervalPlace)
        m.setSelection(ClipSelection(ids: ["a", "b"], primary: "a")); s = MenuState(model: m)
        XCTAssertFalse(s.canIntervalPlace, "等間隔配置は 1 つだけ選んだとき")
        XCTAssertTrue(s.canSequencePlace)
    }

    /// 指摘2: ボイスだけを選んでいるときは量産配置が無効で、理由もボイス対象外と分かる。
    func testVoiceOnlySelectionDisablesSequencePlaceWithReason() {
        let m = makeModel()
        m.selectedClipId = "v"
        var s = MenuState(model: m)
        XCTAssertFalse(s.canSequencePlace)
        XCTAssertTrue(s.sequencePlaceVoiceOnly)
        let item = AppMenuSpec.sequencePlaceItem(s)
        XCTAssertFalse(item.enabled)
        XCTAssertTrue(AppMenuSpec.disabledReason(for: item, state: s)?.contains("ボイス") ?? false)
        m.setSelection(ClipSelection(ids: ["a", "v"], primary: "a")); s = MenuState(model: m)
        XCTAssertTrue(s.canSequencePlace, "ボイスが混ざっていても他に素材があれば有効(ボイスは使わない)")
        XCTAssertFalse(s.sequencePlaceVoiceOnly)
    }

    func testIntervalPlaceIsOneUndoStep() {
        let m = makeModel()
        m.selectedClipId = "a"
        let before = m.project
        m.openIntervalPlaceSheet()
        XCTAssertTrue(m.showIntervalPlaceSheet)
        XCTAssertTrue(m.applyIntervalPlace(clipId: "a", value: 0.75, unit: .seconds, count: 4, beatsOnly: false, pitchStep: 0))
        XCTAssertEqual(m.project.tracks[0].clips.map(\.start), [1, 1.75, 2.5, 3.25])
        XCTAssertEqual(m.selectedClipIDs.count, 4)
        XCTAssertEqual(m.effectiveUndoManager.undoActionName, "等間隔にクリップを並べる")
        m.effectiveUndoManager.undo()
        XCTAssertEqual(m.project, before, "1 回の Undo で全部戻る")
        XCTAssertFalse(m.effectiveUndoManager.canUndo)
    }

    func testIntervalOnMarkersMatchesMarkerTimes() {
        let m = makeModel()
        m.project.markers = [1, 1.5, 2, 2.5, 3].map { Marker(time: $0, name: "ビート") }
        m.selectedClipId = "a"
        XCTAssertTrue(m.applyIntervalPlace(clipId: "a", value: 2, unit: .markers, count: 8, beatsOnly: true, pitchStep: 0))
        XCTAssertEqual(m.project.tracks[0].clips.map(\.start), [1, 2, 3])
    }

    func testSequencePlaceIsOneUndoStepAndKeepsOriginals() {
        let m = makeModel()
        m.setSelection(ClipSelection(ids: ["a", "b"], primary: "a"))
        m.currentTime = 10
        let before = m.project
        m.openSequencePlaceSheet()
        XCTAssertTrue(m.showSequencePlaceSheet)
        let o = MassPlacement.SequenceOptions(count: 4, length: 0.25)
        XCTAssertTrue(m.applySequencePlace(clipIds: m.sequencePlaceClipIds, start: m.currentTime, options: o))
        XCTAssertEqual(m.project.allClips.count, before.allClips.count + 4)
        XCTAssertEqual(m.project.tracks[0].clips.map(\.start), [1, 10, 10.5], "a の複製は a のレイヤーへ(元は動かさない)")
        XCTAssertEqual(m.project.tracks[1].clips.map(\.start), [4, 10.25, 10.75])
        XCTAssertEqual(m.selectedClipIDs.count, 4, "選択は新しいクリップ")
        XCTAssertEqual(m.effectiveUndoManager.undoActionName, "クリップを複製して量産配置")
        m.effectiveUndoManager.undo()
        XCTAssertEqual(m.project, before)
        XCTAssertFalse(m.effectiveUndoManager.canUndo)
    }

    /// N2: ボイスが素材から外れたときは、ステータスにその個数を出す(黙って外さない)。
    func testSequencePlaceStatusMentionsSkippedVoices() {
        let m = makeModel()
        XCTAssertTrue(m.applySequencePlace(clipIds: ["a", "v"], start: 10, options: .init(count: 2)))
        XCTAssertTrue(m.statusText.contains("ボイス 1 個は対象外"), m.statusText)
        let n = makeModel()
        XCTAssertTrue(n.applySequencePlace(clipIds: ["a"], start: 10, options: .init(count: 2)))
        XCTAssertFalse(n.statusText.contains("ボイス"))
    }

    func testLockedLayerAndNothingToDoRefuse() {
        let m = makeModel()
        m.project.tracks[0].locked = true
        m.selectedClipId = "a"
        m.openIntervalPlaceSheet()
        XCTAssertFalse(m.showIntervalPlaceSheet)
        m.openSequencePlaceSheet()
        XCTAssertFalse(m.showSequencePlaceSheet, "ロックされた素材だけなら開かない")
        XCTAssertFalse(m.applySequencePlace(clipIds: ["a"], start: 1, options: .init(count: 3)))
        XCTAssertFalse(m.applyIntervalPlace(clipId: "a", value: 0.5, unit: .seconds, count: 3, beatsOnly: false, pitchStep: 0))
        XCTAssertFalse(m.effectiveUndoManager.canUndo)
    }
}
