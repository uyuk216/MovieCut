import XCTest
@testable import MovieCut
import MovieCutCore

/// BC11-27: 基準の登録は背景でレンダリングし、編集の成否を戻り値に反映する。
@MainActor
final class BC11MatchGuideRegisterTests: XCTestCase {
    private func makeModel() -> ProjectModel {
        var p = Project.new()
        var c = Clip(); c.id = "c1"; c.type = .image; c.start = 0; c.duration = 10
        p.tracks[0].clips = [c]
        let m = ProjectModel(project: p)
        m.selectedClipId = "c1"
        m.currentTime = 1
        return m
    }

    func testRegisterRendersAndStoresReference() async {
        let m = makeModel()
        let ok = await m.registerMatchGuideReference()
        XCTAssertTrue(ok)
        XCTAssertNotNil(m.matchGuide?.imageBase64)
        XCTAssertEqual(m.matchGuide?.referenceClipId, "c1")
    }

    func testRegisteringTheSameFrameAgainStillSucceeds() async {
        let m = makeModel()
        let first = await m.registerMatchGuideReference()
        let again = await m.registerMatchGuideReference()
        XCTAssertTrue(first)
        XCTAssertTrue(again, "同じ基準の取り直しは中身が変わらなくても失敗扱いにしない")
    }

    func testUpdateMatchGuideReportsWhetherTheEditWasApplied() {
        let m = makeModel()
        XCTAssertTrue(m.updateMatchGuide("変更") { $0.verticalLines = [0.25] })
        XCTAssertFalse(m.updateMatchGuide("変化なし") { _ in }, "反映されなかった編集は false")
    }

    /// 複合クリップがロックされていて edit が断られたら、登録は false でガイドは変わらず、ロックの理由が状態欄に残る
    /// (シートはこの false を赤字のエラー表示に変える)。
    func testRegisterFailsAndKeepsGuideWhenTheEditIsRefusedByALock() async throws {
        func img(_ id: String, _ start: Double) -> Clip {
            var c = Clip(); c.id = id; c.type = .image; c.start = start; c.duration = 4; return c
        }
        var p = Project.new()
        p.tracks[0].clips = [img("a", 0)]
        p.tracks[1].clips = [img("b", 1)]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        m.selectedClipIDs = ["a", "b"]; m.selectedClipId = "a"
        XCTAssertTrue(m.groupSelectedCompound())
        let id = try XCTUnwrap(m.selectedClipId)
        XCTAssertTrue(m.edit("ロック") { p in
            let t = p.tracks.firstIndex { $0.clips.contains { $0.id == id } }!
            p.tracks[t].locked = true
        })
        XCTAssertTrue(m.enterCompound(id))
        m.selectedClipId = "a"
        m.currentTime = 1
        let ok = await m.registerMatchGuideReference()
        XCTAssertFalse(ok, "ロックで編集が断られたら登録は失敗")
        XCTAssertNil(m.matchGuide, "ガイドは変えない")
        XCTAssertEqual(m.statusText, ProjectModel.lockedNotice)
    }
}
