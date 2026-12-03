import XCTest
import AVFoundation
@testable import MovieCutCore

/// 第6波 A-8: 書き出し時のラウドネス正規化は、±1 に潰れていない波形を測る。
/// (従来はミックスを書く時点で ±1 に丸めていたため、ピークを超えた波形は
/// 潰れた形のまま測られ、ゲインを下げても潰れたままになっていた)
final class Wave6LoudnessHeadroomTests: XCTestCase {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("wave6-loud-\(UUID().uuidString)")
    override func setUpWithError() throws { try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    private func sine(hz: Double, amplitude: Double, seconds: Double) -> [Float] {
        let n = Int(seconds * 48_000)
        return (0..<n).map { i in Float(amplitude * sin(2 * Double.pi * hz * Double(i) / 48_000)) }
    }

    private func writeCAF(left: [Float], right: [Float], to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000.0, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let fmt = file.processingFormat
        var i = 0
        while i < left.count {
            let n = min(10_000, left.count - i)
            let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(n))!
            buf.frameLength = AVAudioFrameCount(n)
            for k in 0..<n { buf.floatChannelData![0][k] = left[i + k]; buf.floatChannelData![1][k] = right[i + k] }
            try file.write(from: buf)
            i += n
        }
    }

    /// 全サンプルを読んで (ピーク, クレストファクタ dB) を返す。
    private func peakAndCrest(_ url: URL) throws -> (peak: Double, crestDb: Double) {
        let f = try AVAudioFile(forReading: url)
        let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
        try f.read(into: buf)
        var peak = 0.0, sumSq = 0.0, count = 0
        for ch in 0..<2 {
            let p = buf.floatChannelData![ch]
            for i in 0..<Int(buf.frameLength) {
                let v = Double(p[i])
                peak = max(peak, abs(v)); sumSq += v * v; count += 1
            }
        }
        let rms = (sumSq / Double(max(count, 1))).squareRoot()
        return (peak, 20 * log10(peak / rms))
    }

    // MARK: ミックス段

    func testMixdownKeepHeadroomPreservesOverUnityPeak() throws {
        let wav = tmp.appendingPathComponent("src.wav")
        try AudioFixture.writeSine(wav, sampleRate: 24000, channels: 1, frequency: 440, segments: [(1, 0.8)])
        func clip() -> Clip {
            var c = Clip(); c.type = .audio; c.src = wav.path; c.start = 0; c.duration = 1
            return c
        }
        var p = Project()
        p.tracks = [Track(name: "A"), Track(name: "B")]
        p.tracks[0].clips = [clip()]
        p.tracks[1].clips = [clip()]

        let clamped = tmp.appendingPathComponent("clamped.caf")
        _ = try AudioMixer.mixdownDetailed(project: p, to: clamped)
        XCTAssertEqual(try AudioFixture.peak(clamped, from: 0.1, to: 0.9), 1.0, accuracy: 0.02, "従来どおり ±1 に丸める")

        let headroom = tmp.appendingPathComponent("headroom.caf")
        _ = try AudioMixer.mixdownDetailed(project: p, to: headroom, keepHeadroom: true)
        XCTAssertEqual(try AudioFixture.peak(headroom, from: 0.1, to: 0.9), 1.6, accuracy: 0.05, "重なった 0.8+0.8 は 1.6 のまま残る")
    }

    // MARK: 正規化段

    func testNormalizeHotSineReachesTargetAndKeepsCrestFactor() throws {
        let hot = sine(hz: 1000, amplitude: 2.0, seconds: 2)
        let hotURL = tmp.appendingPathComponent("hot.caf")
        try writeCAF(left: hot, right: hot, to: hotURL)
        let report = try LoudnessAnalysis.measureFile(hotURL)
        XCTAssertGreaterThan(report.samplePeakDb, 5.5, "振幅 2 のピークは約 +6 dBFS: \(report.samplePeakDb)")

        let settings = LoudnessNormalizationSettings(enabled: true, targetLUFS: -14, truePeakCeilingDbTP: -1)
        let outURL = tmp.appendingPathComponent("hot-norm.caf")
        let res = try LoudnessNormalization.normalize(input: hotURL, output: outURL, settings: settings, inputHasHeadroom: true)
        let applied = try XCTUnwrap(res.outputURL)
        let after = try LoudnessAnalysis.measureFile(applied)
        XCTAssertEqual(after.integrated, -14, accuracy: 0.4, "目標ラウドネスに届く")
        XCTAssertLessThanOrEqual(after.truePeakDb, -0.8, "ピーク上限を守る")
        let (_, crestHot) = try peakAndCrest(applied)
        XCTAssertEqual(crestHot, 3.01, accuracy: 0.6, "正弦波の形(クレスト約 3 dB)が保たれる")

        // 潰れた入力(従来の経路)では、同じ目標でも形が潰れてクレストが下がる。
        let clipped = hot.map { min(max($0, -1), 1) }
        let clippedURL = tmp.appendingPathComponent("clipped.caf")
        try writeCAF(left: clipped, right: clipped, to: clippedURL)
        let out2URL = tmp.appendingPathComponent("clipped-norm.caf")
        let res2 = try LoudnessNormalization.normalize(input: clippedURL, output: out2URL, settings: settings)
        let applied2 = try XCTUnwrap(res2.outputURL)
        let (_, crestClipped) = try peakAndCrest(applied2)
        XCTAssertLessThan(crestClipped, crestHot - 1.0, "潰れた入力はクレストが下がる(回帰の対照): hot \(crestHot) / clipped \(crestClipped)")
    }

    /// ピーク上限は 0 dBTP 以下(`ceilingRange`)なので、0 dBFS を超える入力では計画が必ず下げる方向になり、
    /// 「計画は無変更だがピークが超えている」受け口(`inputHasHeadroom`)は保険としてだけ働く(精査で確認)。
    /// ここでは、1 フレームだけの大きな音でも、フラグありの出力が ±1 に収まることを確かめる。
    func testHotBurstOutputStaysWithinUnity() throws {
        let url = tmp.appendingPathComponent("burst.caf")
        try writeCAF(left: [2.0], right: [2.0], to: url)
        let report = try LoudnessAnalysis.measureFile(url)
        let settings = LoudnessNormalizationSettings.youtube
        XCTAssertGreaterThan(report.samplePeakDb, 0)
        XCTAssertFalse(LoudnessNormalization.plan(report: report, settings: settings).isNoOp, "0 dBFS 超は必ず下げる計画になる")
        let onURL = tmp.appendingPathComponent("burst-on.caf")
        let on = try LoudnessNormalization.normalize(input: url, output: onURL, settings: settings, inputHasHeadroom: true)
        let (peak, _) = try peakAndCrest(try XCTUnwrap(on.outputURL))
        XCTAssertLessThanOrEqual(peak, 1.0, "納品ファイルは ±1 に収まる")
    }

    // MARK: 連番 PNG + WAV の経路(精査で追加: 動画・音声書き出しと同じく潰れていない波形を測る)

    func testPngWavExportNormalizesUnclippedMix() async throws {
        let wav = tmp.appendingPathComponent("loud.wav")
        try AudioFixture.writeSine(wav, sampleRate: 48000, channels: 1, frequency: 1000, segments: [(1, 0.8)])
        var p = Project.new()
        p.width = 32; p.height = 18; p.fps = 10
        func clip() -> Clip { var c = Clip(); c.type = .audio; c.src = wav.path; c.start = 0; c.duration = 1; return c }
        p.tracks[3].clips.append(clip())
        var extraTrack = Track(name: "B"); extraTrack.clips = [clip()]
        p.tracks.append(extraTrack)
        let dir = tmp.appendingPathComponent("pngwav")
        let r = try await PngWavExporter.export(project: p, options: PngWavOptions(base: "f", loudness: .enabled(targetLUFS: -14)), to: dir)
        let (peak, crest) = try peakAndCrest(r.wavURL)
        XCTAssertLessThanOrEqual(peak, 1.0)
        XCTAssertEqual(crest, 3.01, accuracy: 0.6, "0.8+0.8=1.6 の正弦波が潰れずに下げられる(潰れていればクレストが下がる): \(crest)")
    }
}
