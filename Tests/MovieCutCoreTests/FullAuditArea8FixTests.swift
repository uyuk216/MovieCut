import XCTest
@testable import MovieCutCore

/// 全体精査 領域8 B2 の回帰テスト(契約の固定)。
/// 「文字起こしで編集」とフィラー検出の音声書き出しにもキャンセルが伝わり、
/// CancellationError で終わって一時ファイルが残らないことを確かめる。
/// (書き出しの早期停止そのものは、Transcription / SpeakerDiarization の
/// 参照実装と同形であることをコード精査で確認する。writeWAV が
/// isCancelled を守ることは TranscriptionTests で検証済み。)
final class FullAuditArea8FixTests: XCTestCase {
    private var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("fullaudit-a8-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    /// キャンセルされるまで返らない認識器の偽物。
    final class WaitingTranscriber: Transcriber, @unchecked Sendable {
        func transcribe(audioURL: URL, duration: Double, onProgress: @escaping @Sendable (Double) -> Void) async throws -> [TranscriptSegment] {
            while !Task.isCancelled {
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            throw CancellationError()
        }
    }

    private func sineClip() throws -> Clip {
        let sine = tmp.appendingPathComponent("s.wav")
        try AudioFixture.writeSine(sine, sampleRate: 24000, segments: [(3, 0.3)])
        var c = Clip()
        c.id = "a"
        c.type = .audio
        c.start = 0
        c.duration = 3
        c.src = sine.path
        return c
    }

    func testTranscriptTextEditRunCancelCleansUp() async throws {
        let clip = try sineClip()
        let job = Task { try await TranscriptTextEdit.run(clip: clip, transcriber: WaitingTranscriber(), tempDirectory: tmp) }
        try await Task.sleep(nanoseconds: 300_000_000)
        job.cancel()
        do {
            _ = try await job.value
            XCTFail("キャンセルされたら結果を返さない")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: tmp.path)
            .filter { $0.hasPrefix("moviecut-textedit-") }
        XCTAssertEqual(leftovers, [], "一時ファイルは残らない")
    }

    func testFillerCutRunCancelCleansUp() async throws {
        let clip = try sineClip()
        let job = Task { try await FillerDetector.run(clip: clip, transcriber: WaitingTranscriber(), tempDirectory: tmp) }
        try await Task.sleep(nanoseconds: 300_000_000)
        job.cancel()
        do {
            _ = try await job.value
            XCTFail("キャンセルされたら結果を返さない")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: tmp.path)
            .filter { $0.hasPrefix("moviecut-filler-") }
        XCTAssertEqual(leftovers, [], "一時ファイルは残らない")
    }
}
