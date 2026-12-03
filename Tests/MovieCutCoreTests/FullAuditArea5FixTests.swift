import XCTest
import AVFoundation
@testable import MovieCutCore

/// 全体精査 領域5の確定バグ（A5-B1／A5-B2）の回帰テスト（統括の仮コード）。
final class FullAuditArea5FixTests: XCTestCase {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("fullaudit-area5-\(UUID().uuidString)")
    override func setUpWithError() throws { try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    private func silentProject(duration: Double = 0.2, fps: Double = 10) -> Project {
        var p = Project.new()
        p.width = 160; p.height = 90; p.fps = fps; p.bg = "#FF0000"
        var t = Clip(); t.type = .text; t.text = "PNG"; t.start = 0; t.duration = duration; t.fontSize = 40; t.x = 0.5; t.y = 0.5
        p.tracks[4].clips.append(t)
        return p
    }

    /// B1：書き出しがキャンセルされても、前回の連番 PNG（この回に触れなかった分）は残る。
    func testFailedExportKeepsPreviousFrames() async throws {
        let dir = tmp.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // 前回の書き出し（5コマ）を置く
        for i in 1...5 {
            try Data("old".utf8).write(to: dir.appendingPathComponent(PngWavExporter.fileName(base: "frame", index: i, digits: 6)))
        }
        let p = silentProject()   // 2コマのプロジェクト
        // 書き出しを始めてすぐキャンセルする(途中キャンセルで前回分が消えないことの確認)
        let task = Task { try await PngWavExporter.export(project: p, to: dir) }
        task.cancel()
        do { _ = try await task.value; XCTFail("キャンセルされるはず") } catch { /* 期待どおり */ }

        // この回に上書きされなかった前回のコマ（3〜5）が残っている
        for i in 3...5 {
            let f = dir.appendingPathComponent(PngWavExporter.fileName(base: "frame", index: i, digits: 6))
            XCTAssertTrue(FileManager.default.fileExists(atPath: f.path), "前回のコマ \(i) が残る")
        }
    }

    /// B1（成功時）：短く書き直したら、前回の余分なコマだけが消える（従来の振る舞いの維持）。
    func testSuccessfulReExportRemovesOnlyStaleFrames() async throws {
        let dir = tmp.appendingPathComponent("out2")
        _ = try await PngWavExporter.export(project: silentProject(duration: 0.5), to: dir)   // 5コマ
        let res = try await PngWavExporter.export(project: silentProject(duration: 0.2), to: dir)  // 2コマに短く
        XCTAssertEqual(res.frameCount, 2)
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".png") }.sorted()
        XCTAssertEqual(names, res.files.sorted(), "この回のコマだけが残る")
    }

    /// B2：WAV に書ける長さの上限チェック（UInt32 に収まらない長さはエラー）。
    func testWavFrameCountLimit() {
        XCTAssertNoThrow(try WavFileWriter.checkWavFrameCount(48000 * 60))
        XCTAssertThrowsError(try WavFileWriter.checkWavFrameCount(Int.max / 2))
    }
}
