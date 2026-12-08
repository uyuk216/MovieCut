import XCTest
@testable import MovieCut
import MovieCutCore

/// BC11-28: 台本編集シートの編集中の行は、「AIでセリフ案…」への切り替えで捨てられず、保存と同じ経路で書き戻される。
@MainActor
final class BC11ScriptTableSwitchTests: XCTestCase {
    private func makeModel() -> ProjectModel {
        var p = Project.new()
        var a = Clip(); a.id = "v1"; a.type = .voice; a.start = 0; a.duration = 2; a.text = "元のセリフ"
        var b = Clip(); b.id = "v2"; b.type = .voice; b.start = 2; b.duration = 2; b.text = "二つ目"
        p.tracks[0].clips = [a, b]
        return ProjectModel(project: p)
    }

    func testEditedRowsAreCommittedBeforeSwitching() {
        let m = makeModel()
        m.showScriptTableSheet = true
        var lines = m.scriptTableLines()
        lines[0].spoken = "編集したセリフ"
        let r = m.openDialogueSuggestionsFromScriptTable(committing: lines)
        XCTAssertEqual(r.applied, 1)
        XCTAssertFalse(r.blocked)
        XCTAssertEqual(m.project.tracks[0].clips[0].text, "編集したセリフ", "編集中の行が書き戻されている")
        XCTAssertFalse(m.showScriptTableSheet)
        XCTAssertTrue(m.showDialogueSuggestionSheet)
    }

    func testSwitchWithoutEditsStillSwitches() {
        let m = makeModel()
        m.showScriptTableSheet = true
        m.openDialogueSuggestionsFromScriptTable(committing: m.scriptTableLines())
        XCTAssertTrue(m.showDialogueSuggestionSheet)
    }

    func testEmptyRowKeepsTheSheetOpenInsteadOfDiscarding() {
        let m = makeModel()
        m.showScriptTableSheet = true
        var lines = m.scriptTableLines()
        lines[0].spoken = "編集したセリフ"
        lines[1].spoken = "  "
        let r = m.openDialogueSuggestionsFromScriptTable(committing: lines)
        XCTAssertEqual(r.emptyCount, 1)
        XCTAssertEqual(r.applied, 1)
        XCTAssertTrue(m.showScriptTableSheet, "空行が残るので切り替えない")
        XCTAssertFalse(m.showDialogueSuggestionSheet)
    }

    func testLockedDoesNotSwitch() {
        let m = makeModel()
        m.showScriptTableSheet = true
        m.busyMessage = "音声を作っています"
        var lines = m.scriptTableLines()
        lines[0].spoken = "編集したセリフ"
        let r = m.openDialogueSuggestionsFromScriptTable(committing: lines)
        XCTAssertTrue(r.blocked)
        XCTAssertTrue(m.showScriptTableSheet)
        XCTAssertFalse(m.showDialogueSuggestionSheet)
    }
}

/// BC11-33: 空のセリフ行があるとき、反映した行と取り込めなかった行を正確に伝え、未保存風の案内を出さない。
@MainActor
final class BC11ScriptTableSaveNoticeTests: XCTestCase {
    func testSaveCountsEmptyRowsBeforeApplyingAndReportsBoth() {
        var p = Project.new()
        var a = Clip(); a.id = "v1"; a.type = .voice; a.start = 0; a.duration = 2; a.text = "A"
        var b = Clip(); b.id = "v2"; b.type = .voice; b.start = 2; b.duration = 2; b.text = "B"
        p.tracks[0].clips = [a, b]
        let m = ProjectModel(project: p)
        var lines = m.scriptTableLines()
        lines[0].spoken = "新しいA"
        lines[1].spoken = ""
        let r = m.saveScriptTableRows(lines)
        XCTAssertEqual(r.applied, 1)
        XCTAssertEqual(r.emptyCount, 1)
        XCTAssertEqual(m.project.tracks[0].clips[1].text, "B", "空の行は取り込まれない")
        let msg = ProjectModel.scriptTableEmptyNotice(r)
        XCTAssertTrue(msg.contains("1 行は取り込まれませんでした"))
        XCTAssertTrue(msg.contains("反映済み"))
        XCTAssertTrue(msg.contains("戻りません"), "キャンセルで戻るかのような案内は出さない")
        XCTAssertFalse(msg.contains("キャンセルで閉じてください"))
    }
}
