import XCTest
import MovieCutCore
@testable import MovieCut

/// V6 画面分割: メニューからの一括配置が全体で 1 回の Undo になること、対象外・ロックの扱い。
@MainActor
final class SplitLayoutAppTests: XCTestCase {
    private func makeModel() -> ProjectModel {
        var p = Project.new()
        var a = Clip(); a.id = "a"; a.type = .video; a.src = "/tmp/none-a.mp4"; a.start = 0; a.duration = 3
        var b = Clip(); b.id = "b"; b.type = .image; b.src = "/tmp/none-b.png"; b.start = 4; b.duration = 3
        var s = Clip(); s.id = "s"; s.type = .audio; s.src = "/tmp/none.wav"; s.start = 0; s.duration = 3
        p.tracks[0].clips = [a, b, s]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        m.setSelection(ClipSelection(ids: ["a", "b", "s"], primary: "a"))
        return m
    }

    func testSplitIsOneUndoAndSkipsAudio() async {
        let m = makeModel()
        let before = m.project
        AppMenu.perform(.splitLayout(.twoSide, false), model: m)
        await m.splitLayoutTask?.value
        XCTAssertEqual(m.clip("a")?.xOrDefault ?? 0, 0.25, accuracy: 1e-9)
        XCTAssertEqual(m.clip("b")?.xOrDefault ?? 0, 0.75, accuracy: 1e-9)
        XCTAssertEqual(m.clip("s"), before.allClips.first { $0.id == "s" }, "音声は対象外")
        XCTAssertEqual(m.effectiveUndoManager.undoActionName, "画面分割：2分割（左右）")
        m.effectiveUndoManager.undo()
        XCTAssertEqual(m.project, before)
        XCTAssertFalse(m.effectiveUndoManager.canUndo)
    }

    func testGapVariantAndOverflowStatus() async {
        let m = makeModel()
        AppMenu.perform(.splitLayout(.twoStack, true), model: m)
        await m.splitLayoutTask?.value
        XCTAssertEqual(m.effectiveUndoManager.undoActionName, "画面分割：2分割（上下）（余白あり）")
        XCTAssertLessThan(m.clip("a")?.yOrDefault ?? 1, 0.5)
        XCTAssertGreaterThan(m.clip("b")?.yOrDefault ?? 0, 0.5)
    }

    func testNothingSelectedOrAudioOnlyDoesNothing() async {
        let m = makeModel()
        m.setSelection(ClipSelection(ids: ["s"], primary: "s"))
        let before = m.project
        AppMenu.perform(.splitLayout(.grid2x2, false), model: m)
        await m.splitLayoutTask?.value
        XCTAssertEqual(m.project, before)
        XCTAssertFalse(m.effectiveUndoManager.canUndo)
    }

    func testMenuHasAllPresetsInBothVariants() {
        var s = MenuState(); s.hasDocument = true; s.canSplitLayout = true
        let items = AppMenuSpec.splitLayoutItems(s)
        XCTAssertEqual(items.count, SplitPreset.allCases.count * 2)
        XCTAssertTrue(items.allSatisfy(\.enabled))
        s.canSplitLayout = false
        XCTAssertTrue(AppMenuSpec.splitLayoutItems(s).allSatisfy { !$0.enabled })
    }

    /// ロックされたレイヤーの映像だけを選んだときは、モデル側(ロックを除く)と同じく無効になり、理由もロックと分かる。
    func testMenuDisabledWhenOnlyLockedVideoSelected() {
        let m = makeModel()
        m.project.tracks[0].locked = true
        m.setSelection(ClipSelection(ids: ["a"], primary: "a"))
        let s = MenuState(model: m)
        XCTAssertFalse(s.canSplitLayout)
        let spec = AppMenuSpec.splitLayoutItems(s)[0]
        XCTAssertFalse(spec.enabled)
        XCTAssertTrue(AppMenuSpec.disabledReason(for: spec, state: s)?.contains("ロック") ?? false)
    }

    /// ロック映像 + 非ロック音声: 「映像か画像を選んで」ではなくロックが原因と分かる文言になる。
    func testMenuReasonMentionsLockWhenLockedVideoAndUnlockedAudio() {
        let m = makeModel()
        var t2 = Track(); var au = Clip(); au.id = "au"; au.type = .audio; au.src = "/tmp/x.wav"; au.start = 0; au.duration = 3
        t2.clips = [au]
        m.project.tracks.append(t2)
        m.project.tracks[0].locked = true
        m.setSelection(ClipSelection(ids: ["a", "au"], primary: "a"))
        let s = MenuState(model: m)
        XCTAssertFalse(s.canSplitLayout)
        XCTAssertTrue(AppMenuSpec.disabledReason(for: AppMenuSpec.splitLayoutItems(s)[0], state: s)?.contains("ロック") ?? false)
    }
}
