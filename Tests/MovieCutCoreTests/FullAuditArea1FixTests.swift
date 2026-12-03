import XCTest
@testable import MovieCutCore

/// 全体精査 領域1 の確定バグ（A1-2／A1-3／B-2）の回帰テスト（仮コードの動作確認用）。
final class FullAuditArea1FixTests: XCTestCase {

    /// A1-2: シーン内クリップの巨大値も本体と同じ範囲に収まる。
    func testSceneClipValuesAreSanitized() throws {
        let json = """
        {"name":"t","width":1920,"height":1080,"fps":60,
         "scenes":[{"id":"s1","name":"S","tracks":[{"name":"L","clips":[{"type":"text","start":1e300,"duration":5,"x":1e300}]}]}]}
        """
        let p = try Project.decode(from: Data(json.utf8))
        let clip = try XCTUnwrap(p.scenes.first?.tracks.first?.clips.first)
        XCTAssertEqual(clip.start, InputLimits.maxSeconds)
        XCTAssertEqual(clip.x, 1e5)
    }

    /// B-2: 深い入れ子（10段）の複合クリップの最深部も検査される。
    func testDeeplyNestedCompoundClipIsSanitized() throws {
        func nest(_ depth: Int) -> String {
            if depth == 0 { return "{\"type\":\"text\",\"start\":1e300,\"duration\":5}" }
            return "{\"type\":\"compound\",\"tracks\":[{\"clips\":[\(nest(depth - 1))]}]}"
        }
        let json = "{\"name\":\"t\",\"tracks\":[{\"clips\":[\(nest(10))]}]}"
        let p = try Project.decode(from: Data(json.utf8))
        var clip = try XCTUnwrap(p.tracks.first?.clips.first)
        var hops = 0
        while let sub = clip.tracks?.first?.clips.first, hops < 20 { clip = sub; hops += 1 }
        XCTAssertEqual(hops, 10)
        XCTAssertEqual(clip.start, InputLimits.maxSeconds)
    }

    /// A1-3: Track の hidden／muted が型違いでも退避され、保存で書き戻る。
    func testTrackHiddenMutedWrongTypeRoundTrips() throws {
        let json = """
        {"name":"t","tracks":[{"name":"L1","hidden":"yes","muted":1,"locked":"z","clips":[]}]}
        """
        let p = try Project.decode(from: Data(json.utf8))
        // 出力は整形されるので、文字列一致ではなく JSON として読み直して確かめる
        let obj = try JSONSerialization.jsonObject(with: try p.encoded()) as? [String: Any]
        let track = try XCTUnwrap((obj?["tracks"] as? [[String: Any]])?.first)
        XCTAssertEqual(track["hidden"] as? String, "yes")
        XCTAssertEqual((track["muted"] as? NSNumber)?.intValue, 1)
        XCTAssertEqual(track["locked"] as? String, "z")
    }
}
