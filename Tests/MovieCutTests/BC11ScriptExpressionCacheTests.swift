import XCTest
import MovieCutCore
@testable import MovieCut

/// BC11-02/03/11/12: メニュー・画面の再評価で走っていたファイル確認・キーチェーン読みを、キャッシュに置き換えた回帰テスト。
@MainActor
final class BC11ScriptExpressionCacheTests: XCTestCase {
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

    // MARK: BC11-03

    func testScriptMissingExpressionsIsCachedUntilScriptOrProjectChanges() {
        var p = Project.new()
        p.characters[0].name = "キャラ1"
        p.characters[0].expressions = ["怒り": "/c/angry.png"]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        var calls = 0
        m.existsMemo.probe = { _ in calls += 1; return false }
        m.scriptText = "キャラ1: [怒り]待って"
        XCTAssertEqual(m.scriptMissingExpressions, ["キャラ1: 怒り"])
        let first = calls
        XCTAssertEqual(first, 1)
        // body の再評価(2 回読み含む)では走らない
        for _ in 0..<20 { _ = m.scriptMissingExpressions }
        XCTAssertEqual(calls, first)
        // 台本が変わったら計算し直す(同じパスは TTL 内なので probe は増えないが、結果は新しい台本に追随)
        m.scriptText = "キャラ1: ふつう"
        XCTAssertEqual(m.scriptMissingExpressions, [])
        // キャラの構成が変わったときも追随
        m.scriptText = "キャラ1: [怒り]もう一度"
        m.edit("表情を消す") { $0.characters[0].expressions = [:] }
        XCTAssertEqual(m.scriptMissingExpressions, [])
    }

}
