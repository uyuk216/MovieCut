import XCTest
@testable import MovieCutCore

/// 第6波: 多言語字幕レイヤー(言語タグ+言語別の取り出し・書き出し)。
final class Wave6SubtitleTracksTests: XCTestCase {
    private func textClip(_ text: String, start: Double, duration: Double = 2) -> Clip {
        var c = Clip(); c.type = .text; c.text = text; c.start = start; c.duration = duration
        return c
    }

    private func project() -> Project {
        var p = Project()
        var ja = Track(name: "字幕"); ja.language = "ja"
        ja.clips = [textClip("こんにちは", start: 0), textClip("世界", start: 3)]
        var en = Track(name: "字幕 2"); en.language = "en"
        en.clips = [textClip("Hello", start: 0), textClip("World", start: 3)]
        var video = Track(name: "映像")
        video.clips = [textClip("字幕ではない", start: 0)]
        var untagged = Track(name: "字幕 3")
        untagged.clips = [textClip("言語なし", start: 1)]
        p.tracks = [ja, en, video, untagged]
        return p
    }

    func testLayersAndLanguages() {
        let p = project()
        let layers = SubtitleTracks.layers(in: p)
        XCTAssertEqual(layers.map { $0.trackIndex }, [0, 1, 3], "「字幕」系のレイヤーだけ")
        XCTAssertEqual(SubtitleTracks.languages(in: p), ["ja", "en"])
    }

    func testCuesPerLayer() {
        let p = project()
        let en = SubtitleTracks.cues(in: p, trackIndex: 1)
        XCTAssertEqual(en.map { $0.text }, ["Hello", "World"])
        XCTAssertEqual(en.map { $0.start }, [0, 3])
    }

    func testExportByLanguage() throws {
        let p = project()
        let srt = try XCTUnwrap(SubtitleTracks.export(project: p, language: "en", format: .srt))
        XCTAssertTrue(srt.contains("Hello"))
        XCTAssertFalse(srt.contains("こんにちは"))
        XCTAssertNil(SubtitleTracks.export(project: p, language: "fr", format: .srt), "無い言語は nil")
    }

    func testLanguageRoundTrip() throws {
        let p = project()
        let data = try JSONEncoder().encode(p)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"language\":\"en\""))
        let back = try JSONDecoder().decode(Project.self, from: data)
        XCTAssertEqual(back.tracks[0].language, "ja")
        XCTAssertNil(back.tracks[2].language)
        XCTAssertEqual(back, p)
    }

    /// 精査で追加: 同じ言語のレイヤーが複数あれば、まとめて開始順に出す。
    func testSameLanguageLayersAreMerged() {
        var p = project()
        p.tracks[3].language = "ja"
        XCTAssertEqual(SubtitleTracks.cues(in: p, language: "ja").map(\.text), ["こんにちは", "言語なし", "世界"])
    }

    /// 精査で追加: 言語の設定(空白を落とす・空で外す・変わらなければ nil)。
    func testSetLanguage() throws {
        let p = project()
        let set = try XCTUnwrap(SubtitleTracks.setLanguage(in: p, index: 3, language: " ko "))
        XCTAssertEqual(set.tracks[3].language, "ko")
        XCTAssertNil(SubtitleTracks.setLanguage(in: set, index: 3, language: "ko"), "同じなら変えない")
        XCTAssertNil(try XCTUnwrap(SubtitleTracks.setLanguage(in: set, index: 3, language: "")).tracks[3].language, "空は外す")
        XCTAssertNil(SubtitleTracks.setLanguage(in: p, index: 99, language: "en"))
        XCTAssertTrue(SubtitleTracks.menuLanguages(in: set).contains { $0.code == "ko" })
    }
}
