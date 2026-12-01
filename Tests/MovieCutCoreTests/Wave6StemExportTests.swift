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
}
