import XCTest
import MovieCutCore
@testable import MovieCut

/// BC11-02/03/11/12: メニュー・画面の再評価で走っていたファイル確認・キーチェーン読みを、キャッシュに置き換えた回帰テスト。
@MainActor
final class BC11MissingMediaCacheTests: XCTestCase {
    private func imageClip(_ id: String, src: String) -> Clip {
        var c = Clip(); c.id = id; c.type = .image; c.src = src; c.start = 0; c.duration = 2
        return c
    }

    private func makeModel(srcs: [String]) -> ProjectModel {
        var p = Project.new()
        p.tracks[0].clips = srcs.enumerated().map { imageClip("i\($0.offset)", src: $0.element) }
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        return m
    }

    // MARK: BC11-02

    func testHasMissingMediaIsCachedAcrossMenuStateRebuilds() {
        let m = makeModel(srcs: ["/nonexistent/a.png", "/nonexistent/b.png"])
        var calls = 0
        m.existsMemo.probe = { _ in calls += 1; return false }
        XCTAssertTrue(MenuState(model: m).hasMissingMedia)
        let first = calls
        XCTAssertEqual(first, 2)
        // 再生の tick 相当: プロジェクトが変わらないまま何度作り直しても、存在確認は走らない
        for _ in 0..<50 { _ = MenuState(model: m) }
        XCTAssertEqual(calls, first)
    }

    func testHasMissingMediaRefreshesRightAfterEdit() {
        let m = makeModel(srcs: ["/nonexistent/a.png"])
        var present = Set<String>()
        m.existsMemo.probe = { present.contains($0) }
        XCTAssertTrue(m.hasMissingMedia)
        // 素材を、あるファイルへ差し替える編集 → 直後のメニューに反映される
        present.insert("/exists/b.png")
        m.edit("差し替え") { p in p.tracks[0].clips[0].src = "/exists/b.png" }
        XCTAssertFalse(MenuState(model: m).hasMissingMedia)
        m.edit("戻す") { p in p.tracks[0].clips[0].src = "/nonexistent/a.png" }
        XCTAssertTrue(MenuState(model: m).hasMissingMedia)
    }

    func testExistsMemoReprobesAfterTTL() {
        var now = Date(timeIntervalSince1970: 1000)
        var calls = 0
        let memo = ExistsMemo(ttl: 5, clock: { now }, probe: { _ in calls += 1; return true })
        _ = memo.exists("/x"); _ = memo.exists("/x")
        XCTAssertEqual(calls, 1)
        now = now.addingTimeInterval(6)
        _ = memo.exists("/x")
        XCTAssertEqual(calls, 2)
    }

}
