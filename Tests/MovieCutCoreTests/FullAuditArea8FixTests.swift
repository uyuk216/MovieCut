import XCTest
@testable import MovieCutCore

/// 全体精査 領域8 B2 の回帰テスト。
/// 「文字起こしで編集」とフィラー検出の音声書き出し(WAV 抽出)は Task.detached で走る。
/// A8-B2 は、その detached な抽出へキャンセルが伝わらず、キャンセルしても抽出が
/// 最後まで走り続ける問題。以前のテストは認識フェーズでキャンセルしていたため、
/// 抽出が終わった後にキャンセルが効いた形になり、修正前でも合格してしまった
/// (2026-12-02 の残件検証で判明)。ここでは長い素材を使い、抽出フェーズの最中
/// (書き出し中の一時ファイルが育っている最中)にキャンセルして、
///   (1) 抽出がその場で止まる(キャンセル後に一時ファイルが育たない)
///   (2) CancellationError で終わる
///   (3) 一時ファイルが残らない
/// を確かめる。認識フェーズでキャンセルした場合の契約も引き続き固定する。
final class FullAuditArea8FixTests: XCTestCase {
    // 定数は 2026-12-02 の実測で決めた(検証用ワークツリー 24f04f2、Mac の実測):
    // 素材 900 秒の全抽出は約 3.3 秒(書き出しは約 26MB/秒で育つ)。修正済みの
    // run は抽出中のキャンセルに即座(計測 0.0 秒)に応答した。修正前はキャンセル
    // 後も約 26MB/秒で育ち続けるため、1 秒間の伸びの上限 512KB(約 5 チャンク分)
    // とは 50 倍以上の開きがある。
    /// 全抽出に時間がかかる素材の長さ(秒)。
    private static let longSeconds = 900.0
    /// 一時ファイルがこのバイト数を超えたら「抽出の最中」とみなす。
    private static let underwayBytes = 1_000_000
    /// キャンセル後 1 秒間で一時ファイルがこれ以上育ったら「止まっていない」とみなす。
    private static let growthLimit = 512_000
    /// キャンセル後に処理が終わるまでの上限(秒)。
    private static let finishDeadline = 10.0

    private var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("fullaudit-a8-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    /// キャンセルされるまで返らない認識器の偽物(認識フェーズ用)。
    final class WaitingTranscriber: Transcriber, @unchecked Sendable {
        func transcribe(audioURL: URL, duration: Double, onProgress: @escaping @Sendable (Double) -> Void) async throws -> [TranscriptSegment] {
            while !Task.isCancelled {
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            throw CancellationError()
        }
    }

    /// 認識が即座に終わる偽物(抽出フェーズ用。抽出さえ終わればすぐ返る)。
    final class InstantTranscriber: Transcriber, @unchecked Sendable {
        func transcribe(audioURL: URL, duration: Double, onProgress: @escaping @Sendable (Double) -> Void) async throws -> [TranscriptSegment] { [] }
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

    /// 抽出に時間がかかる長い素材。
    private func longSineClip() throws -> Clip {
        let sine = tmp.appendingPathComponent("long.wav")
        try AudioFixture.writeSine(sine, sampleRate: 24000, segments: [(Self.longSeconds, 0.3)])
        var c = Clip()
        c.id = "a"
        c.type = .audio
        c.start = 0
        c.duration = Self.longSeconds
        c.src = sine.path
        return c
    }

    private func fileSize(_ url: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int) ?? -1
    }

    /// prefix の一時ファイルが minBytes を超えるまで待って、その URL を返す(抽出の最中の担保)。
    private func waitForTempFile(prefix: String, minBytes: Int, timeout: TimeInterval) async -> URL? {
        let start = Date()
        while Date().timeIntervalSince(start) < timeout {
            if let names = try? FileManager.default.contentsOfDirectory(atPath: tmp.path),
               let name = names.first(where: { $0.hasPrefix(prefix) }) {
                let u = tmp.appendingPathComponent(name)
                if fileSize(u) >= minBytes { return u }
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return nil
    }

    /// Task の完了を箱経由で制限時間つきで待つ。
    private final class OutcomeBox<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var result: Result<T, Error>?
        func set(_ r: Result<T, Error>) { lock.withLock { result = r } }
        func get() -> Result<T, Error>? { lock.withLock { result } }
    }

    private func awaitOutcome<T>(_ box: OutcomeBox<T>, deadline: TimeInterval) async -> Result<T, Error>? {
        let start = Date()
        while Date().timeIntervalSince(start) < deadline {
            if let r = box.get() { return r }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return box.get()
    }

    /// 抽出フェーズの最中にキャンセルして、抽出がその場で止まることを確かめる共通手順。
    private func assertCancelDuringExtractionStops<T>(prefix: String, start: @escaping () -> Task<T, Error>,
                                                      file: StaticString = #filePath, line: UInt = #line) async throws {
        let box = OutcomeBox<T>()
        let job = start()
        Task {
            do { box.set(.success(try await job.value)) }
            catch { box.set(.failure(error)) }
        }
        guard let wav = await waitForTempFile(prefix: prefix, minBytes: Self.underwayBytes, timeout: 60) else {
            job.cancel()
            XCTFail("抽出中の一時ファイルが大きくならなかった(抽出フェーズに入っていない)", file: file, line: line)
            return
        }
        job.cancel()
        // 進行中チャンク(1 秒分)の書き込みが落ち着くのを待ってから、1 秒間の伸びを見る。
        try await Task.sleep(nanoseconds: 300_000_000)
        let s1 = fileSize(wav)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let s2 = fileSize(wav)
        if s1 >= 0 && s2 >= 0 {
            XCTAssertLessThanOrEqual(s2 - s1, Self.growthLimit, "キャンセル後も抽出が続いている", file: file, line: line)
        }
        let outcome = await awaitOutcome(box, deadline: Self.finishDeadline)
        guard let outcome else {
            XCTFail("キャンセルしても制限時間内に終わらなかった", file: file, line: line)
            return
        }
        XCTAssertThrowsError(try outcome.get(), file: file, line: line) { error in
            XCTAssertTrue(error is CancellationError, "\(error)", file: file, line: line)
        }
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: tmp.path)
            .filter { $0.hasPrefix(prefix) }
        XCTAssertEqual(leftovers, [], "一時ファイルは残らない", file: file, line: line)
    }

    // MARK: - 抽出フェーズの最中のキャンセル(A8-B2 の本体)

    func testTranscriptTextEditCancelDuringExtractionStops() async throws {
        let clip = try longSineClip()
        try await assertCancelDuringExtractionStops(prefix: "moviecut-textedit-") {
            Task { try await TranscriptTextEdit.run(clip: clip, transcriber: InstantTranscriber(), tempDirectory: self.tmp) }
        }
    }

    func testFillerCutCancelDuringExtractionStops() async throws {
        let clip = try longSineClip()
        try await assertCancelDuringExtractionStops(prefix: "moviecut-filler-") {
            Task { try await FillerDetector.run(clip: clip, transcriber: InstantTranscriber(), tempDirectory: self.tmp) }
        }
    }

    // MARK: - 認識フェーズのキャンセル(契約の固定)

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
