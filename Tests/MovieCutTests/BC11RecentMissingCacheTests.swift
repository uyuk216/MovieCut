import XCTest
import MovieCutCore
@testable import MovieCut

/// BC11-02/03/11/12: メニュー・画面の再評価で走っていたファイル確認・キーチェーン読みを、キャッシュに置き換えた回帰テスト。
@MainActor
final class BC11RecentMissingCacheTests: XCTestCase {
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

    // MARK: BC11-11

    func testRecentMissingIsCachedUntilListChanges() {
        let store = MemoryRecentProjectsStore()
        var calls = 0
        let c = RecentProjectsController(store: store, fileExists: { _ in calls += 1; return false })
        c.record(url: URL(fileURLWithPath: "/tmp/bc11-a.moviecut"))
        c.record(url: URL(fileURLWithPath: "/tmp/bc11-b.moviecut"))
        XCTAssertEqual(c.recents.entries.count, 2)
        for _ in 0..<10 { for e in c.recents.entries { XCTAssertTrue(c.isMissing(e)) } }
        XCTAssertEqual(calls, 2, "一覧が変わらないあいだは件数ぶんの 1 回だけ")
        c.record(url: URL(fileURLWithPath: "/tmp/bc11-c.moviecut"))
        for e in c.recents.entries { _ = c.isMissing(e) }
        XCTAssertEqual(calls, 2 + 3, "一覧が変わったら読み直す")
    }

}
