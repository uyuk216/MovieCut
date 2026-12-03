import XCTest
@testable import MovieCutCore

/// 第6波: VOICEVOX のアクセント核の反映。/synthesis はモーラの音高をそのまま使うので、
/// 核位置(accent)だけ変えても音は変わらない。/mora_pitch で核どおりの音高を作り直し、その句にだけ写す。
final class Wave6VoicevoxAccentPitchTests: XCTestCase {
    private func phrase(_ pitches: [Double], accent: Int) -> VoicevoxAccentPhrase {
        let json = """
        {"moras":[\(pitches.map { #"{"text":"ア","vowel":"a","vowel_length":0.1,"pitch":\#($0)}"# }.joined(separator: ","))],"accent":\(accent),"is_interrogative":false}
        """
        return try! JSONDecoder().decode(VoicevoxAccentPhrase.self, from: Data(json.utf8))
    }

    func testTakingPitchesOnlyTouchesThatPhrase() {
        let mine = [phrase([5, 6, 5], accent: 2), phrase([7, 7], accent: 1)]       // 2 句目は手で音高を変えた想定
        let engine = [phrase([6, 5, 5], accent: 1), phrase([5, 5], accent: 1)]
        let out = VoicevoxAccent.takingPitches(ofPhrase: 0, from: engine, into: mine)
        XCTAssertEqual(out[0].moras.map(\.pitch), [6, 5, 5], "変えた句は計算し直した音高")
        XCTAssertEqual(out[0].accent, 2, "核位置は自分の値のまま")
        XCTAssertEqual(out[1].moras.map(\.pitch), [7, 7], "ほかの句の手修正は残る")
        XCTAssertEqual(VoicevoxAccent.takingPitches(ofPhrase: 0, from: [engine[0]], into: mine), mine, "句の数が合わなければ写さない")
    }

    /// 実エンジン(127.0.0.1:50021)がいるときだけ: 核を動かして /mora_pitch を通すと、合成の音が変わる。
    func testLiveEngineAccentChangesAudioOnlyAfterMoraPitch() async throws {
        let client = VoicevoxClient(cache: VoiceCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent("w6vv-\(UUID().uuidString)")))
        let phrases: [VoicevoxAccentPhrase]
        do { phrases = try await client.accentPhrases(text: "はしをわたる", speaker: 3) }
        catch { throw XCTSkip("VOICEVOX に接続できない: \(error)") }
        let first = try XCTUnwrap(phrases.first)
        let newAccent = first.accent == 1 ? first.moras.count : 1
        let moved = VoicevoxAccent.settingAccent(newAccent, at: 0, in: phrases)
        let orig = try Data(contentsOf: try await client.synthesize(text: "はしをわたる", speaker: 3, accentPhrases: phrases))
        let onlyField = try Data(contentsOf: try await client.synthesize(text: "はしをわたる", speaker: 3, accentPhrases: moved))
        XCTAssertEqual(orig, onlyField, "核位置だけでは音が変わらない(エンジンの仕様。直す理由の記録)")
        let recomputed = try await client.moraPitch(accentPhrases: moved, speaker: 3)
        let fixed = VoicevoxAccent.takingPitches(ofPhrase: 0, from: recomputed, into: moved)
        XCTAssertNotEqual(fixed[0].moras.map(\.pitch), moved[0].moras.map(\.pitch))
        let after = try Data(contentsOf: try await client.synthesize(text: "はしをわたる", speaker: 3, accentPhrases: fixed))
        XCTAssertNotEqual(orig, after, "音高を作り直すと音が変わる")
    }
}
