import XCTest
import AVFoundation
@testable import MovieCutCore

/// 全体精査 領域4の確定バグ（A4-B1／A4-B2）の回帰テスト（統括の仮コード）。
final class FullAuditArea4FixTests: XCTestCase {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("fullaudit-area4-\(UUID().uuidString)")
    override func setUpWithError() throws { try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    private func clip(src: String, duration: Double, normalize: Bool = false) -> Clip {
        var c = Clip(); c.type = .audio; c.src = src; c.start = 0; c.duration = duration
        if normalize {
            var fx = AudioFx()
            fx.normalize = AudioFx.Normalize(targetDb: -1, mode: .peak)
            c.audioFx = fx
        }
        return c
    }

    /// B1：ノーマライズの倍率は範囲で切っても変わらない（全体ミックスと範囲ミックスで重なる区間が一致）。
    func testNormalizeGainDoesNotDependOnRange() throws {
        let src = tmp.appendingPathComponent("loud-quiet.wav")
        // 前半が大きく（0.9）、後半が小さい（0.1）素材
        try AudioFixture.writeSine(src, sampleRate: 48000, channels: 1, segments: [(1, 0.9), (1, 0.1)])
        var p = Project()
        var t = Track(name: "L0"); t.clips = [clip(src: src.path, duration: 2, normalize: true)]
        p.tracks = [t]

        let fullURL = tmp.appendingPathComponent("full.caf")
        _ = try AudioMixer.mixdownDetailed(project: p, to: fullURL)
        let rangeURL = tmp.appendingPathComponent("range.caf")
        _ = try AudioMixer.mixdownDetailed(project: p, to: rangeURL, range: ExportRange(start: 1, end: 2))

        // 重なる区間（素材の後半＝小さいほう）のピークが一致する
        let fullPeak = try AudioFixture.peak(fullURL, from: 1.2, to: 1.9)
        let rangePeak = try AudioFixture.peak(rangeURL, from: 0.2, to: 0.9)
        XCTAssertEqual(rangePeak, fullPeak, accuracy: 0.02, "範囲で切っても倍率は同じ（全体 \(fullPeak)／範囲 \(rangePeak)）")
        XCTAssertLessThan(rangePeak, 0.3, "小さい区間が単独で測られて大きく持ち上がっていない")
    }

    /// B1：速度変更（一時ファイル経由＝remapped）のクリップでも、範囲で切っても倍率は同じ。
    func testNormalizeGainDoesNotDependOnRangeForRemappedClip() throws {
        let src = tmp.appendingPathComponent("loud-quiet-speed.wav")
        try AudioFixture.writeSine(src, sampleRate: 48000, channels: 1, segments: [(2, 0.9), (2, 0.1)])
        var p = Project()
        var c = clip(src: src.path, duration: 2, normalize: true)
        c.speed = 2   // 素材 4 秒をタイムライン 2 秒で鳴らす（前半 1 秒が大きく、後半 1 秒が小さい）
        var t = Track(name: "L0"); t.clips = [c]
        p.tracks = [t]

        let fullURL = tmp.appendingPathComponent("full-speed.caf")
        _ = try AudioMixer.mixdownDetailed(project: p, to: fullURL)
        let rangeURL = tmp.appendingPathComponent("range-speed.caf")
        _ = try AudioMixer.mixdownDetailed(project: p, to: rangeURL, range: ExportRange(start: 1, end: 2))

        let fullPeak = try AudioFixture.peak(fullURL, from: 1.2, to: 1.9)
        let rangePeak = try AudioFixture.peak(rangeURL, from: 0.2, to: 0.9)
        XCTAssertEqual(rangePeak, fullPeak, accuracy: 0.02, "速度変更クリップでも範囲で倍率が変わらない（全体 \(fullPeak)／範囲 \(rangePeak)）")
        XCTAssertLessThan(rangePeak, 0.3)
    }

    /// B2：正規化に渡す中間ミックスはクランプしない（ピークが残り、下げた後に波形が潰れない）。
    func testUnclampedMixPreservesPeaksForNormalization() throws {
        let src = tmp.appendingPathComponent("hot.wav")
        try AudioFixture.writeSine(src, sampleRate: 48000, channels: 1, segments: [(1, 0.9)])
        var p = Project()
        var t1 = Track(name: "L0"); t1.clips = [clip(src: src.path, duration: 1)]
        var t2 = Track(name: "L1"); t2.clips = [clip(src: src.path, duration: 1)]
        p.tracks = [t1, t2]   // 同じ音が重なってピークは約1.8になる

        let clampedURL = tmp.appendingPathComponent("clamped.caf")
        _ = try AudioMixer.mixdownDetailed(project: p, to: clampedURL)
        XCTAssertLessThanOrEqual(try AudioFixture.peak(clampedURL, from: 0, to: 1), 1.0, "既定は従来どおりクランプ")

        let rawURL = tmp.appendingPathComponent("raw.caf")
        _ = try AudioMixer.mixdownDetailed(project: p, to: rawURL, keepHeadroom: true)
        XCTAssertGreaterThan(try AudioFixture.peak(rawURL, from: 0, to: 1), 1.5, "正規化用はピークを残す")

        // 正規化（下げる）を通すと、天井付近に張り付くサンプルが正弦波本来の割合（約 2.9%）程度に収まる（潰れていない）。
        // 比較：クランプ済みのミックスを正規化すると、平らに潰れた頭がそのまま残る（旧挙動。約 6 割が張り付く）
        let settings = LoudnessNormalizationSettings(enabled: true, targetLUFS: -14, truePeakCeilingDbTP: -1)
        func nearPeakRatio(_ input: URL, _ name: String) throws -> (peak: Float, ratio: Double) {
            let res = try LoudnessNormalization.normalize(input: input, output: tmp.appendingPathComponent(name), settings: settings)
            let f = try AVAudioFile(forReading: try XCTUnwrap(res.outputURL))
            let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
            try f.read(into: buf)
            let n = Int(buf.frameLength), ch = buf.floatChannelData![0]
            var peak: Float = 0
            for i in 0..<n { peak = max(peak, abs(ch[i])) }
            var near = 0
            for i in 0..<n where abs(ch[i]) >= peak * 0.999 { near += 1 }
            return (peak, Double(near) / Double(n))
        }
        let raw = try nearPeakRatio(rawURL, "norm-raw.caf")
        let old = try nearPeakRatio(clampedURL, "norm-clamped.caf")
        XCTAssertLessThanOrEqual(raw.peak, 1.0)
        XCTAssertLessThan(raw.ratio, 0.1, "ピークに張り付く割合が正弦波本来の程度（波形が潰れていない）: \(raw.ratio)")
        XCTAssertGreaterThan(old.ratio, 0.3, "比較：クランプ済みを正規化すると潰れる（旧挙動の再現）: \(old.ratio)")
    }
}
