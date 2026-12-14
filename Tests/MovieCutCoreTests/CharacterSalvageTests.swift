import XCTest
@testable import MovieCutCore

/// 夜間フルチェック A2(2026-12-14): Character の型違い既知キーの退避(B-1 案B)。
/// Project / Track / Clip にはある退避が Character だけ無く、型違いで読めなかった値が
/// 次の保存で消えることの回帰テスト。
final class CharacterSalvageTests: XCTestCase {

    private func jsonObject(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func firstCharacter(_ out: [String: Any]) throws -> [String: Any] {
        try XCTUnwrap((out["characters"] as? [[String: Any]])?.first)
    }

    /// 型違いの speaker(文字列)は読めないが、捨てずにそのまま書き戻る。
    func testCharacterMistypedSpeakerSurvivesRoundTrip() throws {
        let json = """
        {"name":"t","characters":[{"name":"c","speaker":"abc"}]}
        """
        let p = try Project.decode(from: Data(json.utf8))
        XCTAssertNil(p.characters.first?.speaker)
        let out = try jsonObject(p.encoded())
        let c = try firstCharacter(out)
        XCTAssertEqual(c["speaker"] as? String, "abc", "型違いの speaker が保存で消えた: \(c)")
    }

    /// 型違いの speed(オブジェクト)も同様に書き戻る。
    func testCharacterMistypedSpeedSurvivesRoundTrip() throws {
        let json = """
        {"name":"t","characters":[{"name":"c","speed":{"x":1}}]}
        """
        let p = try Project.decode(from: Data(json.utf8))
        XCTAssertNil(p.characters.first?.speed)
        let out = try jsonObject(p.encoded())
        let c = try firstCharacter(out)
        XCTAssertNotNil(c["speed"], "型違いの speed が保存で消えた: \(c)")
    }

    /// 退避した speaker を実値にして保存 → 空に戻して保存 → 古い退避が復活しない。
    func testCharacterSalvageDoesNotReviveAfterClear() throws {
        let json = """
        {"name":"t","characters":[{"name":"c","speaker":"abc"}]}
        """
        var p = try Project.decode(from: Data(json.utf8))
        var ch = try XCTUnwrap(p.characters.first)
        ch.speaker = 7
        p.characters = [ch]
        let out1 = try jsonObject(p.encoded())
        XCTAssertEqual(try firstCharacter(out1)["speaker"] as? Int, 7)
        ch.speaker = nil
        p.characters = [ch]
        let out2 = try jsonObject(p.encoded())
        let c2 = try firstCharacter(out2)
        XCTAssertNil(c2["speaker"], "消した speaker が退避から復活した: \(c2)")
    }
}

extension CharacterSalvageTests {
    /// 型違いの imgClosed(数値)も保持される(legacy の null 書きで消えない)。原文文字列で重複キーが無いことも確認する。
    func testMistypedImgClosedRawOutput() throws {
        let json = "{\"name\":\"t\",\"characters\":[{\"name\":\"c\",\"imgClosed\":5}]}"
        let p = try Project.decode(from: Data(json.utf8))
        XCTAssertNil(p.characters.first?.imgClosed)
        let raw = String(decoding: try p.encoded(), as: UTF8.self)
        print("RAWOUTPUT:", raw)
        XCTAssertEqual(raw.components(separatedBy: "\"imgClosed\"").count - 1, 1, "imgClosed キーが重複または消失: \(raw)")
        XCTAssertTrue(raw.contains("\"imgClosed\" : 5"), "退避した 5 が書き戻っていない: \(raw)")
    }
}
