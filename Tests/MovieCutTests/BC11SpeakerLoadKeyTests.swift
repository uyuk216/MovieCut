import XCTest
@testable import MovieCut

/// BC11-15: エンジンを VOICEVOX に切り替えたとき、話者一覧の読み込み(task の id)が変わって再実行される。
final class BC11SpeakerLoadKeyTests: XCTestCase {
    func testSwitchingEngineToVoicevoxChangesKey() {
        let url = "http://127.0.0.1:50021"
        XCTAssertNotEqual(SpeakerLoadKey(url: url, isVoicevox: false), SpeakerLoadKey(url: url, isVoicevox: true))
    }

    func testUrlChangeStillChangesKey() {
        XCTAssertNotEqual(SpeakerLoadKey(url: "a", isVoicevox: true), SpeakerLoadKey(url: "b", isVoicevox: true))
    }

    func testSameStateKeepsKey() {
        XCTAssertEqual(SpeakerLoadKey(url: "a", isVoicevox: true), SpeakerLoadKey(url: "a", isVoicevox: true))
    }
}
