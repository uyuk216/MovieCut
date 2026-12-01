import XCTest
@testable import MovieCutCore

/// 全体精査 B-1(案B)の回帰テスト:
/// 読み込み時に型違いで退避した値が、型付きの値を一度保存で書いた後に空へ戻しても、古い退避で復活しないこと。
/// 編集していない退避は、これまでどおり書き戻ることも確かめる。
final class FullAuditB1FixTests: XCTestCase {

    private func jsonObject(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    /// マーカー: 壊れた配列(要素に型違い)を読む → 1件足して保存 → 全部消して保存 → 古い値が戻らない。
    func testClearedMarkersDoNotReviveFromSalvage() throws {
        let json = """
        {"name":"t","width":1920,"height":1080,"fps":60,
         "markers":[{"time":1,"name":"a"},1]}
        """
        var p = try Project.decode(from: Data(json.utf8))
        XCTAssertTrue(p.markers.isEmpty)   // 要素の型違いで配列としては読めず、退避される
        p.markers = [Marker(time: 2, name: "b")]
        let out1 = try jsonObject(p.encoded())
        let markers1 = try XCTUnwrap(out1["markers"] as? [[String: Any]])
        XCTAssertEqual(markers1.count, 1)
        XCTAssertEqual(markers1.first?["name"] as? String, "b")
        p.markers = []
        let out2 = try jsonObject(p.encoded())
        XCTAssertNil(out2["markers"], "消したマーカーが退避から復活した: \(out2)")
        let p2 = try Project.decode(from: try p.encoded())
        XCTAssertTrue(p2.markers.isEmpty)
    }

    /// 編集していない退避は、そのまま書き戻る(従来の往復の性質を壊さない)。
    func testUntouchedSalvageStillRoundTrips() throws {
        let json = """
        {"name":"t","width":1920,"height":1080,"fps":60,
         "markers":[{"time":1,"name":"a"},1]}
        """
        let p = try Project.decode(from: Data(json.utf8))
        let out = try jsonObject(p.encoded())
        let markers = try XCTUnwrap(out["markers"] as? [Any])
        XCTAssertEqual(markers.count, 2)   // 壊れた配列がそのまま残る
    }

    /// Track の hidden: 型違いで退避 → true にして保存 → nil に戻して保存 → 復活しない。
    func testTrackHiddenClearedDoesNotRevive() throws {
        let json = """
        {"name":"t","tracks":[{"name":"L","hidden":"yes","clips":[]}]}
        """
        var p = try Project.decode(from: Data(json.utf8))
        var track = try XCTUnwrap(p.tracks.first)
        XCTAssertNil(track.hidden)
        track.hidden = true
        p.tracks = [track]
        let out1 = try jsonObject(p.encoded())
        let t1 = try XCTUnwrap((out1["tracks"] as? [[String: Any]])?.first)
        XCTAssertEqual(t1["hidden"] as? Bool, true)
        track.hidden = nil
        p.tracks = [track]
        let out2 = try jsonObject(p.encoded())
        let t2 = try XCTUnwrap((out2["tracks"] as? [[String: Any]])?.first)
        XCTAssertNil(t2["hidden"], "外した hidden が退避から復活した: \(t2)")
    }

    /// Clip の locked: 型違いで退避 → true にして保存 → nil に戻して保存 → 復活しない。
    func testClipLockedClearedDoesNotRevive() throws {
        let json = """
        {"name":"t","tracks":[{"name":"L","clips":[{"type":"text","start":0,"duration":5,"locked":"x"}]}]}
        """
        var p = try Project.decode(from: Data(json.utf8))
        var clip = try XCTUnwrap(p.tracks.first?.clips.first)
        XCTAssertNil(clip.locked)
        clip.locked = true
        p.tracks[0].clips = [clip]
        let out1 = try jsonObject(p.encoded())
        let c1 = try XCTUnwrap(((out1["tracks"] as? [[String: Any]])?.first?["clips"] as? [[String: Any]])?.first)
        XCTAssertEqual(c1["locked"] as? Bool, true)
        clip.locked = nil
        p.tracks[0].clips = [clip]
        let out2 = try jsonObject(p.encoded())
        let c2 = try XCTUnwrap(((out2["tracks"] as? [[String: Any]])?.first?["clips"] as? [[String: Any]])?.first)
        XCTAssertNil(c2["locked"], "外した locked が退避から復活した: \(c2)")
    }
}
