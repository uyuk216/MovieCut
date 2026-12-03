import XCTest
import AVFoundation
@testable import MovieCutCore

/// 第6波: ステム書き出し(レイヤーごとの WAV)。
final class Wave6StemExportTests: XCTestCase {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("wave6-stems-\(UUID().uuidString)")
    override func setUpWithError() throws { try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    func testStemsAreSeparatedPerTrack() throws {
        // A: 前半だけ鳴る / B: 後半だけ鳴る / 空レイヤー / ミュート済みレイヤー
        let wavA = tmp.appendingPathComponent("a.wav")
        try AudioFixture.writeSine(wavA, sampleRate: 24000, channels: 1, frequency: 440, segments: [(0.5, 0.5), (0.5, 0)])
        let wavB = tmp.appendingPathComponent("b.wav")
        try AudioFixture.writeSine(wavB, sampleRate: 24000, channels: 1, frequency: 880, segments: [(0.5, 0), (0.5, 0.5)])
        func clip(_ src: String) -> Clip {
            var c = Clip(); c.type = .audio; c.src = src; c.start = 0; c.duration = 1
            return c
        }
        var p = Project()
        p.tracks = [Track(name: "ボイス"), Track(name: "BGM"), Track(name: "空"), Track(name: "ミュート")]
        p.tracks[0].clips = [clip(wavA.path)]
        p.tracks[1].clips = [clip(wavB.path)]
        p.tracks[3].clips = [clip(wavA.path)]
        p.tracks[3].muted = true

        let folder = tmp.appendingPathComponent("stems")
        let stems = try StemExport.exportStems(project: p, to: folder)
        XCTAssertEqual(stems.map { $0.trackIndex }, [0, 1], "音の出る2レイヤー分だけ")
        XCTAssertEqual(stems[0].file.lastPathComponent, "ボイス.wav")
        XCTAssertEqual(stems[1].file.lastPathComponent, "BGM.wav")

        // 分離の確認: A のステムは後半が無音、B のステムは前半が無音。
        XCTAssertGreaterThan(try AudioFixture.peak(stems[0].file, from: 0.05, to: 0.45), 0.4)
        XCTAssertLessThan(try AudioFixture.peak(stems[0].file, from: 0.55, to: 0.95), 0.02)
        XCTAssertLessThan(try AudioFixture.peak(stems[1].file, from: 0.05, to: 0.45), 0.02)
        XCTAssertGreaterThan(try AudioFixture.peak(stems[1].file, from: 0.55, to: 0.95), 0.4)

        // WAV の形式(48kHz・ステレオ)。
        let f = try AVAudioFile(forReading: stems[0].file)
        XCTAssertEqual(f.processingFormat.sampleRate, 48000, accuracy: 1)
        XCTAssertEqual(f.processingFormat.channelCount, 2)
    }

    func testStemFileNameFallsBackAndDedupes() {
        var t = Track(name: "a/b")
        XCTAssertEqual(StemExport.fileBaseName(for: t, index: 0), "a b")
        t = Track(name: "")
        XCTAssertEqual(StemExport.fileBaseName(for: t, index: 2), "レイヤー3")
    }

    /// 精査で追加: 他レイヤーを消音した写しでも、BGM のステムは元のプロジェクトどおり声の区間で下がる。
    func testBgmStemKeepsDuckingFromVoiceLayer() throws {
        let voiceWav = tmp.appendingPathComponent("voice.wav")
        try AudioFixture.writeSine(voiceWav, sampleRate: 24000, channels: 1, frequency: 440, segments: [(0.5, 0.5)])
        let bgmWav = tmp.appendingPathComponent("bgm.wav")
        try AudioFixture.writeSine(bgmWav, sampleRate: 24000, channels: 1, frequency: 880, segments: [(1.5, 0.5)])
        var v = Clip(); v.type = .voice; v.src = voiceWav.path; v.start = 0; v.duration = 0.5
        var b = Clip(); b.type = .audio; b.src = bgmWav.path; b.start = 0; b.duration = 1.5; b.duck = Duck(amount: -20)
        var p = Project()
        p.tracks = [Track(name: "声"), Track(name: "BGM")]
        p.tracks[0].clips = [v]
        p.tracks[1].clips = [b]
        let stems = try StemExport.exportStems(project: p, to: tmp.appendingPathComponent("duck"))
        let bgm = try XCTUnwrap(stems.first { $0.trackIndex == 1 })
        let during = try AudioFixture.peak(bgm.file, from: 0.15, to: 0.4)
        let after = try AudioFixture.peak(bgm.file, from: 1.2, to: 1.45)
        XCTAssertLessThan(during, after * 0.3, "声の区間で BGM が下がる: during \(during) / after \(after)")
    }

    /// BC4-10 回帰: 変換に失敗しても、前回の正常なステム(最終パスの既存ファイル)は消えない。
    /// 旧実装は最終パスへ直接 convertToWav16 を呼び、変換側が書き始めに既存ファイルを
    /// 消していたため、失敗時に前回のステムが失われていた。
    /// これは入力検査(ステレオでない)で落ちる経路の確認で、変換が既存を消す前に失敗する。
    /// 書き始めてから落ちる経路は testMidWriteFailureKeepsExistingStem で見る。
    func testFailedConversionKeepsExistingStem() throws {
        let folder = tmp.appendingPathComponent("keep")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let out = folder.appendingPathComponent("ボイス.wav")
        let sentinel = Data("PREVIOUS-GOOD-STEM".utf8)
        try sentinel.write(to: out)
        // 変換できない入力(モノラル: convertToWav16 はステレオ Float32 のみ受け付ける)。
        let bad = tmp.appendingPathComponent("bad.wav")
        try AudioFixture.writeSine(bad, sampleRate: 24000, channels: 1, frequency: 440, segments: [(0.5, 0.5)])
        XCTAssertThrowsError(try StemExport.convertAndPlace(input: bad, output: out))
        XCTAssertEqual(try Data(contentsOf: out), sentinel, "失敗しても前回のステムがそのまま残る")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.contains(".part") }
        XCTAssertTrue(leftovers.isEmpty, ".part が残らない: \(leftovers)")
    }

    /// BC4-10 回帰(精査 R1 対応): 変換が「書き始めてから」失敗するケース。
    /// convertToWav16 は output を消してから書き込むため、この失敗が最終パスで起きると
    /// 前回のステムが消える(ディスク満杯・読み取りエラー等)。差し替えた変換器で再現し、
    /// .part 経由なら既存が無傷で途中ファイルも残らないことを確かめる。
    func testMidWriteFailureKeepsExistingStem() throws {
        let folder = tmp.appendingPathComponent("keep2")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let out = folder.appendingPathComponent("ボイス.wav")
        let sentinel = Data("PREVIOUS-GOOD-STEM".utf8)
        try sentinel.write(to: out)
        let input = tmp.appendingPathComponent("any.wav")   // 差し替え変換器は中身を使わない
        try Data().write(to: input)
        let failing: (URL, URL) throws -> Void = { _, part in
            FileManager.default.createFile(atPath: part.path, contents: Data([0x52, 0x49, 0x46, 0x46]))
            throw ExportError.audioReadFailed(nil)
        }
        XCTAssertThrowsError(try StemExport.convertAndPlace(input: input, output: out, convert: failing))
        XCTAssertEqual(try Data(contentsOf: out), sentinel, "書き始めてから失敗しても前回のステムが残る")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.contains(".part") }
        XCTAssertTrue(leftovers.isEmpty, ".part が残らない: \(leftovers)")
    }

    /// BC4-10: 正常な再書き出しでは新しい内容に置き換わり、.part が残らない。
    func testReExportReplacesStemWithoutPartLeftovers() throws {
        var c = Clip(); c.type = .audio; c.start = 0; c.duration = 1
        let wavA = tmp.appendingPathComponent("ra.wav")
        try AudioFixture.writeSine(wavA, sampleRate: 24000, channels: 1, frequency: 440, segments: [(1.0, 0.5)])
        var p = Project(); p.tracks = [Track(name: "ボイス")]
        c.src = wavA.path; p.tracks[0].clips = [c]
        let folder = tmp.appendingPathComponent("re")
        let first = try StemExport.exportStems(project: p, to: folder)
        XCTAssertEqual(first.count, 1)
        let wavB = tmp.appendingPathComponent("rb.wav")
        try AudioFixture.writeSine(wavB, sampleRate: 24000, channels: 1, frequency: 440, segments: [(1.0, 0.05)])
        c.src = wavB.path; p.tracks[0].clips = [c]
        let second = try StemExport.exportStems(project: p, to: folder)
        XCTAssertEqual(second.count, 1)
        XCTAssertLessThan(try AudioFixture.peak(second[0].file, from: 0.1, to: 0.9), 0.2, "新しい(静かな)内容に置き換わる")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.contains(".part") }
        XCTAssertTrue(leftovers.isEmpty, ".part が残らない: \(leftovers)")
    }
}
