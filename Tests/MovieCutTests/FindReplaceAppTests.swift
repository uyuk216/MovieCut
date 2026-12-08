import XCTest
import MovieCutCore
@testable import MovieCut

/// 編集 ▸ 検索と置換…: モデルの一括置換(Undo は 1 回・何も変えないなら登録しない・セリフは音声を作り直す)、
/// 件数の表示、メニューの項目。
@MainActor
final class FindReplaceAppTests: XCTestCase {
    private func text(_ id: String, _ s: String, start: Double = 0) -> Clip {
        var c = Clip(); c.id = id; c.type = .text; c.text = s; c.start = start; c.duration = 2; c.fontSize = 80
        return c
    }

    private func voice(_ id: String, _ s: String, charId: String, start: Double = 3) -> Clip {
        var c = Clip(); c.id = id; c.type = .voice; c.text = s; c.start = start; c.duration = 2; c.charId = charId; c.src = "/tmp/none.wav"
        return c
    }

    private func makeModel() -> (ProjectModel, String) {
        var p = Project.new()
        let charId = p.characters[0].id
        p.tracks[0].clips = [text("t1", "キャラ1のテロップ"), voice("v1", "キャラ1です", charId: charId)]
        p.tracks[1].clips = [text("t2", "キャラ3とキャラ1", start: 0)]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        m.voiceProviderFactory = { _ in ToneVoiceProvider(durations: [1.0], frequencies: [330]) }
        return (m, charId)
    }

    private func undoCount(_ m: ProjectModel) -> Int {
        let u = m.effectiveUndoManager
        var n = 0
        while u.canUndo { u.undo(); n += 1 }
        for _ in 0..<n { u.redo() }
        return n
    }

    func testReplaceAllIsOneUndoStepAndUndoRestoresEverything() async {
        let (m, _) = makeModel()
        let before = m.project
        let n = await m.replaceAllText("キャラ1", with: "キャラ1さん", options: TextSearch.Options(), selectionOnly: false)
        XCTAssertEqual(n, 3)
        XCTAssertEqual(m.project.allClips.first { $0.id == "t1" }?.text, "キャラ1さんのテロップ")
        XCTAssertEqual(m.project.allClips.first { $0.id == "t2" }?.text, "キャラ3とキャラ1さん")
        XCTAssertEqual(m.effectiveUndoManager.undoActionName, ProjectModel.findReplaceUndoName)
        XCTAssertEqual(undoCount(m), 1)
        m.effectiveUndoManager.undo()
        XCTAssertEqual(m.project, before)
    }

    func testNoOpRegistersNothing() async {
        let (m, _) = makeModel()
        let n = await m.replaceAllText("キャラ1", with: "キャラ1", options: TextSearch.Options(), selectionOnly: false)
        XCTAssertEqual(n, 0)
        XCTAssertFalse(m.effectiveUndoManager.canUndo)
        let none = await m.replaceAllText("存在しない", with: "x", options: TextSearch.Options(), selectionOnly: false)
        XCTAssertEqual(none, 0)
        XCTAssertFalse(m.effectiveUndoManager.canUndo)
    }

    func testVoiceLineChangeRegeneratesAudioInSameUndoStep() async {
        let (m, _) = makeModel()
        let oldSrc = m.project.allClips.first { $0.id == "v1" }?.src
        _ = await m.replaceAllText("キャラ1", with: "キャラ1ちゃん", options: TextSearch.Options(), selectionOnly: false)
        let v = m.project.allClips.first { $0.id == "v1" }
        XCTAssertEqual(v?.text, "キャラ1ちゃんです")
        XCTAssertNotNil(v?.src)
        XCTAssertNotEqual(v?.src, oldSrc, "セリフの文字が変わったので音声を作り直す")
        XCTAssertEqual(v?.offset, 0)
        XCTAssertEqual(undoCount(m), 1)
    }

    func testSelectionOnlyLeavesOtherClipsAlone() async {
        let (m, _) = makeModel()
        m.selectedClipIDs = ["t2"]
        m.selectedClipId = "t2"
        XCTAssertEqual(m.findTextMatchCount("キャラ1", selectionOnly: true, options: TextSearch.Options()), 1)
        let n = await m.replaceAllText("キャラ1", with: "X", options: TextSearch.Options(), selectionOnly: true)
        XCTAssertEqual(n, 1)
        XCTAssertEqual(m.project.allClips.first { $0.id == "t1" }?.text, "キャラ1のテロップ")
        XCTAssertEqual(m.project.allClips.first { $0.id == "t2" }?.text, "キャラ3とX")
    }

    func testCountFollowsCaseOption() {
        let (m, _) = makeModel()
        XCTAssertEqual(m.findTextMatchCount("REIMU", selectionOnly: false, options: TextSearch.Options()), 0)
        XCTAssertEqual(m.findTextMatchCount("キャラ1", selectionOnly: false, options: TextSearch.Options(caseSensitive: true)), 3)
    }

    func testFindReplaceMenuItemIsInEditMenuWithoutShortcut() {
        let (m, _) = makeModel()
        let s = MenuState(model: m)
        let item = AppMenuSpec.findReplace(s)
        XCTAssertEqual(item.title, "検索と置換…")
        XCTAssertNil(item.shortcut)
        XCTAssertTrue(item.enabled)
        XCTAssertTrue(AppMenuSpec.all(s).contains(item))
        // 文字もセリフもないプロジェクトでは無効
        let empty = ProjectModel(project: Project.new())
        XCTAssertFalse(AppMenuSpec.findReplace(MenuState(model: empty)).enabled)
    }

    /// 置き換える一致がすべてロックされたレイヤーにあるとき、「一致しない」ではなく「ロックのため変えていない」と出す。
    func testAllMatchesOnLockedLayerSaysLockedNotNoMatch() async {
        var p = Project.new()
        p.tracks[1].clips = [text("t2", "キャラ3")]
        p.tracks[1].locked = true
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        let before = m.project
        let n = await m.replaceAllText("キャラ3", with: "アリス", options: TextSearch.Options(), selectionOnly: false)
        XCTAssertEqual(n, 0)
        XCTAssertEqual(m.project, before)
        XCTAssertTrue(m.statusText.contains("ロック"), "状態欄: \(m.statusText)")
        XCTAssertFalse(m.effectiveUndoManager.canUndo)
    }

    /// 空の検索語は何も変えず、件数も 0(シートの「すべて置換」も押せない条件と同じ)。
    func testEmptyNeedleChangesNothingAndCountsZero() async {
        let (m, _) = makeModel()
        let before = m.project
        XCTAssertEqual(m.findTextMatchCount("", selectionOnly: false, options: TextSearch.Options()), 0)
        let n = await m.replaceAllText("", with: "x", options: TextSearch.Options(), selectionOnly: false)
        XCTAssertEqual(n, 0)
        XCTAssertEqual(m.project, before)
        XCTAssertFalse(m.effectiveUndoManager.canUndo)
    }

    /// BC11-01: 台本は開いたときの値(project.scriptText)ではなく、いま台本欄にある文字が対象。置換は画面と保存に届く。
    func testScriptReplaceTargetsLiveScriptAndReachesSave() async {
        let (m, _) = makeModel()
        m.scriptText = "キャラ1: こんにちは\nキャラ1: またね"   // 未保存の編集(project.scriptText は空のまま)
        XCTAssertEqual(m.project.scriptText, "")
        // 一致数: クリップ 3 + 台本 2
        XCTAssertEqual(m.findTextMatchCount("キャラ1", selectionOnly: false, options: TextSearch.Options()), 5)
        let n = await m.replaceAllText("キャラ1", with: "ミナ", options: TextSearch.Options(), selectionOnly: false)
        XCTAssertEqual(n, 5)
        XCTAssertEqual(m.scriptText, "ミナ: こんにちは\nミナ: またね", "台本欄の表示")
        XCTAssertEqual(m.savedProject.scriptText, "ミナ: こんにちは\nミナ: またね", "保存される台本")
        XCTAssertTrue(m.statusText.contains("台本 2 箇所"), m.statusText)
        // クリップ側は従来どおり Undo 1 回
        XCTAssertEqual(undoCount(m), 1)
    }

    func testScriptOnlyMatchStillReplaces() async {
        let m = ProjectModel(project: Project.new())
        m.notices = OneTimeNotices()
        m.scriptText = "あいうあ"
        let n = await m.replaceAllText("あ", with: "か", options: TextSearch.Options(), selectionOnly: false)
        XCTAssertEqual(n, 2)
        XCTAssertEqual(m.scriptText, "かいうか")
        XCTAssertEqual(m.savedProject.scriptText, "かいうか")
    }

    /// BC11-01: クリップ変更が無く台本だけ一致のときは、Undo 項目を積まない(台本は Undo 対象外)。
    func testScriptOnlyMatchRegistersNoUndoStep() async {
        let m = ProjectModel(project: Project.new())
        m.notices = OneTimeNotices()
        m.scriptText = "あいうあ"
        let n = await m.replaceAllText("あ", with: "か", options: TextSearch.Options(), selectionOnly: false)
        XCTAssertEqual(n, 2)
        XCTAssertEqual(m.scriptText, "かいうか")
        XCTAssertFalse(m.effectiveUndoManager.canUndo, "戻しても何も変わらない Undo 項目を作らない")
    }

    /// BC11-01: edit が断られた(複合クリップのロック)ときは、台本も変えず成功表示も出さない。
    func testEditRefusedLeavesScriptAndStatusUntouched() async throws {
        var p = Project.new()
        var a = Clip(); a.id = "a"; a.type = .text; a.text = "キャラ1です"; a.start = 0; a.duration = 2; a.fontSize = 80
        var b = Clip(); b.id = "b"; b.type = .image; b.start = 1; b.duration = 2
        p.tracks[0].clips = [a]; p.tracks[1].clips = [b]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        m.selectedClipIDs = ["a", "b"]; m.selectedClipId = "a"
        XCTAssertTrue(m.groupSelectedCompound())
        let cid = try XCTUnwrap(m.selectedClipId)
        XCTAssertTrue(m.edit("ロック") { q in
            let t = q.tracks.firstIndex { $0.clips.contains { $0.id == cid } }!
            q.tracks[t].locked = true
        })
        XCTAssertTrue(m.enterCompound(cid))
        m.scriptText = "キャラ1: こんにちは"
        m.statusText = ""
        let innerBefore = m.project
        let undoBefore = m.effectiveUndoManager.canUndo
        let n = await m.replaceAllText("キャラ1", with: "ミナ", options: TextSearch.Options(), selectionOnly: false)
        XCTAssertEqual(n, 0)
        XCTAssertEqual(m.project, innerBefore)
        XCTAssertEqual(m.scriptText, "キャラ1: こんにちは", "断られたら台本も変えない")
        XCTAssertEqual(m.statusText, ProjectModel.lockedNotice, "成功表示ではなくロックの理由が残る")
        XCTAssertEqual(m.effectiveUndoManager.canUndo, undoBefore)
    }
}
