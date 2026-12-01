import XCTest
import AVFoundation
@testable import MovieCutCore

/// 第6波 A-5: 速度ランプでも音程を保つ(ランプ専用トグル `rampKeepPitch`)。
/// 既定(トグルなし)では従来どおり、音程は速度に従って変わる。
final class Wave6RampPitchTests: XCTestCase {
    /// 一定の周波数の正弦波を出す合成音源。
    final class SineSource: PCMSource {
        var pos = 0
        let total: Int
        let hz: Double
        init(total: Int, hz: Double) { self.total = total; self.hz = hz }
        func read(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) -> Int {
            let n = max(0, min(frames, total - pos))
            for i in 0..<n {
                let v = Float(0.5 * sin(2 * Double.pi * hz * Double(pos + i) / 48000))
                left[i] = v; right[i] = v
            }
            pos += n
            return n
        }
    }

    /// [from, to) 秒のゼロ交差から周波数を概算する。
    private func measureHz(_ url: URL, from: Double, to: Double) throws -> Double {
        let file = try AVAudioFile(forReading: url)
        let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buf)
        let ch = buf.floatChannelData![0]
        let a = Int(from * 48000), b = min(Int(to * 48000), Int(buf.frameLength))
        var crossings = 0
        for i in (a + 1)..<b where (ch[i - 1] < 0) != (ch[i] < 0) { crossings += 1 }
        return Double(crossings) / 2 / (to - from)
    }

    private func renderRamp(keepPitch: Bool?) throws -> URL {
        var c = Clip(); c.id = "a"; c.type = .audio; c.src = "/tmp/none.wav"; c.start = 0; c.duration = 1; c.offset = 0
        c.srcDuration = 10
        c.speedRamp = [SpeedKey(t: 0, v: 1), SpeedKey(t: 1, v: 2)]
        c.rampKeepPitch = keepPitch
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wave6-ramp-\(UUID().uuidString)")
        return try AudioRemap.render(clip: c, open: { _, _, span in
            SineSource(total: Int((span + 0.2) * 48000), hz: 440)
        }, in: dir)
    }

    func testRampWithoutToggleRaisesPitchWithSpeed() throws {
        let url = try renderRamp(keepPitch: nil)
        let hz = try measureHz(url, from: 0.75, to: 1.0)
        XCTAssertGreaterThan(hz, 700, "従来どおり、終わりの方は速度(約2倍)なりに高い: \(hz)")
    }

    func testRampWithToggleKeepsPitch() throws {
        let url = try renderRamp(keepPitch: true)
        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.length, 48000, "出力の長さはタイムラインの長さ")
        let hz = try measureHz(url, from: 0.75, to: 1.0)
        XCTAssertEqual(hz, 440, accuracy: 70, "音程が保たれる: \(hz)")
    }

    func testRampKeepPitchRoundTrip() throws {
        var c = Clip(); c.type = .audio; c.src = "/x.wav"; c.duration = 1
        let plain = try JSONEncoder().encode(c)
        XCTAssertFalse(String(decoding: plain, as: UTF8.self).contains("rampKeepPitch"), "未設定では書かない")
        c.rampKeepPitch = true
        let data = try JSONEncoder().encode(c)
        let back = try JSONDecoder().decode(Clip.self, from: data)
        XCTAssertEqual(back.rampKeepPitch, true)
        XCTAssertTrue(back.rampKeepPitchOrDefault)
        XCTAssertEqual(back, c)
    }
}
