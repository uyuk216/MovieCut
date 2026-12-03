import XCTest
import AVFoundation
@testable import MovieCutCore

/// 第6波: VST3 の遅延補償。遅れを申告する処理器を通しても、ミックスの中で音がずれない。
final class Wave6VST3LatencyTests: XCTestCase {
    /// L フレーム遅らせるだけの処理器(遅れを申告する)。
    final class DelayProcessor: AudioEffectProcessing, AudioEffectLatencyReporting {
        let effectID: String
        let latencyFrames: Int
        private var lineL: [Float], lineR: [Float]
        init(effectID: String, latency: Int) {
            self.effectID = effectID; latencyFrames = latency
            lineL = [Float](repeating: 0, count: latency); lineR = lineL
        }
        func process(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
            guard latencyFrames > 0 else { return }
            for i in 0..<frames {
                lineL.append(left[i]); lineR.append(right[i])
                left[i] = lineL.removeFirst(); right[i] = lineR.removeFirst()
            }
        }
        func reset() {}
    }

    struct DelayProvider: AudioEffectProviding {
        let latency: Int
        var audioEffectDescriptors: [PluginAudioEffectDescriptor] { [] }
        func makeProcessor(effectID: String, sampleRate: Double, values: [String: Double]) -> (any AudioEffectProcessing)? {
            DelayProcessor(effectID: effectID, latency: latency)
        }
    }

    private func mix(latency: Int?, in dir: URL) throws -> [Float] {
        // 0.5 秒の無音 → 0.5 秒の音(立ち上がりの位置で比べる)
        let src = dir.appendingPathComponent("step.wav")
        try AudioFixture.writeSine(src, sampleRate: 48000, channels: 1, frequency: 440, segments: [(0.5, 0), (0.5, 0.5)])
        var c = Clip(); c.type = .audio; c.src = src.path; c.start = 0; c.duration = 1; c.srcDuration = 1
        c.audioFx = AudioFx(vst3: [AudioFx.VST3Slot(bundleID: "com.example.delay")])
        var p = Project(); var t = Track(name: "L"); t.clips = [c]; p.tracks = [t]
        let url = dir.appendingPathComponent("mix-\(latency ?? -1).caf")
        _ = try AudioMixer.mixdownDetailed(project: p, to: url, vst3Provider: latency.map { DelayProvider(latency: $0) })
        let f = try AVAudioFile(forReading: url)
        let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
        try f.read(into: buf)
        return Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength)))
    }

    private func onset(_ s: [Float]) -> Int? { s.firstIndex { abs($0) > 0.01 } }

    func testLatencyIsCompensatedInMix() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("w6lat-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let dry = try mix(latency: nil, in: dir)
        let wet = try mix(latency: 2400, in: dir)   // 50 ms の遅れを申告
        XCTAssertEqual(wet.count, dry.count, "長さは変わらない")
        let d = try XCTUnwrap(onset(dry)), w = try XCTUnwrap(onset(wet))
        XCTAssertEqual(w, d, "遅れを打ち消して、元と同じ位置で鳴る(補償なしなら 2400 フレーム遅れる)")
        // 終わりまで取り切れている(最後の 50 ms も鳴っている)
        XCTAssertGreaterThan(wet[(wet.count - 1200)..<wet.count].map { abs($0) }.max() ?? 0, 0.3, "末尾の遅れた分も吐き出される")
        // 遅れ 0 の処理器は従来どおり(ビット同一)
        XCTAssertEqual(try mix(latency: 0, in: dir), dry)
    }
}
