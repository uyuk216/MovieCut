import XCTest
import MovieCutCore
@testable import MovieCut

/// 全体精査 領域8 B1 の回帰テスト。
/// 既存字幕への話者ラベル付けで、付けられる字幕が 0 件のときに
/// 案内文が状態欄に出ることを固定する(以前は edit が無変更で false を返し、
/// 案内の分岐に到達しなかった)。
@MainActor
final class FullAuditArea8FixAppTests: XCTestCase {
    final class StubTranscriber: Transcriber, @unchecked Sendable {
        var segments: [TranscriptSegment]
        init(_ segments: [TranscriptSegment]) { self.segments = segments }
        func transcribe(audioURL: URL, duration: Double, onProgress: @escaping @Sendable (Double) -> Void) async throws -> [TranscriptSegment] { segments }
    }

    private var fixturePath: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("MovieCutCoreTests/Fixtures/aq_reimu.wav").path
    }

    private func makeModel() -> ProjectModel {
        let m = ProjectModel(project: Project.new())
        m.notices = OneTimeNotices()
        var c = Clip()
        c.id = "snd"
        c.type = .audio
        c.start = 1
        c.duration = 1.5
        c.src = fixturePath
        var t = Track(name: "音")
        t.clips = [c]
        m.project.tracks = [t]
        m.selectedClipId = "snd"
        return m
    }

    private let twoSegments = [
        TranscriptSegment(text: "こんにちは", start: 0, end: 0.6),
        TranscriptSegment(text: "さようなら", start: 0.8, end: 1.4),
    ]

    /// 字幕はあるが、話者区間の時刻がどれとも合わない → 0 件の案内が出る。
    func testNoMatchingSubtitlesShowsGuidance() async throws {
        let m = makeModel()
        let ok = await m.transcribeSelectedToSubtitles(transcriber: StubTranscriber(twoSegments))
        XCTAssertTrue(ok)
        m.openDiarizationSheet()
        let before = m.project
        let diarized = [
            DiarizedSegment(segment: TranscriptSegment(text: "別の文", start: 100, end: 100.6), speaker: 0),
        ]
        let n = m.applyDiarizationLabelsToExistingSubtitles(diarized)
        XCTAssertEqual(n, 0)
        XCTAssertEqual(m.project, before, "プロジェクトは変わらない")
        XCTAssertEqual(m.statusText, "ラベルを付けられる字幕がありませんでした(時刻と文が合う文字クリップが対象です)")
    }

    /// 字幕自体が無い場合も 0 件の案内が出る。
    func testNoSubtitlesAtAllShowsGuidance() {
        let m = makeModel()
        m.openDiarizationSheet()
        let diarized = [
            DiarizedSegment(segment: twoSegments[0], speaker: 0),
        ]
        let n = m.applyDiarizationLabelsToExistingSubtitles(diarized)
        XCTAssertEqual(n, 0)
        XCTAssertEqual(m.statusText, "ラベルを付けられる字幕がありませんでした(時刻と文が合う文字クリップが対象です)")
    }
}
