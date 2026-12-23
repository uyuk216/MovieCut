import XCTest
import AVFoundation
@testable import MovieCutCore

/// A5 パンのオートメーション: キー項目・補間・ミキサー(時間変化の左右ゲイン)・保存と復元。
final class PanAutomationTests: XCTestCase {
    let sr = 48000.0
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("panauto-tests-\(UUID().uuidString)")
    override func setUpWithError() throws { try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    // MARK: 道具

    func tone(_ name: String = "t.wav", seconds: Double = 2) throws -> String {
        let url = tmp.appendingPathComponent(name)
        try AudioFixture.writeSine(url, sampleRate: 48000, channels: 2, frequency: 440, segments: [(seconds, 0.3)])
        return url.path
    }

    func clip(_ src: String, duration: Double = 2, type: ClipType = .audio) -> Clip {
        var c = Clip(); c.type = type; c.src = src; c.start = 0; c.duration = duration; c.srcDuration = duration; c.volume = 1
        return c
    }

    func project(_ clips: [Clip]) -> Project {
        var p = Project(); var t = Track(name: "L"); t.clips = clips; p.tracks = [t]; return p
    }

    func mix(_ p: Project, _ name: String = "mix.caf") throws -> (l: [Float], r: [Float]) {
        let url = tmp.appendingPathComponent(name)
        try AudioMixer.mixdown(project: p, assets: RenderAssets(), to: url)
        let f = try AVAudioFile(forReading: url)
        let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
        try f.read(into: buf)
        let n = Int(buf.frameLength)
        return (Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: n)), Array(UnsafeBufferPointer(start: buf.floatChannelData![1], count: n)))
    }

    func rms(_ x: ArraySlice<Float>) -> Double { (x.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(1, x.count))).squareRoot() }
    func window(_ x: [Float], _ from: Double, _ to: Double) -> ArraySlice<Float> { x[Int(from * sr)..<Int(to * sr)] }

    // MARK: キー項目・補間

    func testPanIsAnimatableOnAudioVoiceVideoButNotImage() {
        for t in [ClipType.audio, .voice, .video] {
            var c = Clip(); c.type = t
            XCTAssertTrue(Animation.keys(for: c).contains("pan"), "\(t)")
        }
        var img = Clip(); img.type = .image
        XCTAssertFalse(Animation.keys(for: img).contains("pan"))
        // 動画のフリーズフレームは音量キーと同じ扱い(項目は残り、ミキサーが無音にする)
        var frozen = Clip(); frozen.type = .video; frozen.freeze = true
        XCTAssertEqual(Animation.keys(for: frozen).contains("pan"), Animation.keys(for: frozen).contains("volume"))
        // 音量の次に並ぶ
        var a = Clip(); a.type = .audio
        XCTAssertEqual(Animation.keys(for: a), ["volume", "pan"])
    }

    func testPanKeyframeInterpolationIsLinearAndHoldsEnds() {
        var c = Clip(); c.type = .audio; c.duration = 4
        c.keyframes["pan"] = [Keyframe(t: 1, v: -1), Keyframe(t: 3, v: 1)]
        XCTAssertEqual(Animation.value(of: "pan", in: c, at: 0), -1, accuracy: 1e-12)   // 区間の前は端の値
        XCTAssertEqual(Animation.value(of: "pan", in: c, at: 1), -1, accuracy: 1e-12)
        XCTAssertEqual(Animation.value(of: "pan", in: c, at: 2), 0, accuracy: 1e-12)
        XCTAssertEqual(Animation.value(of: "pan", in: c, at: 2.5), 0.5, accuracy: 1e-12)
        XCTAssertEqual(Animation.value(of: "pan", in: c, at: 3), 1, accuracy: 1e-12)
        XCTAssertEqual(Animation.value(of: "pan", in: c, at: 4), 1, accuracy: 1e-12)    // 区間の後も端の値
    }

    func testPanKeyFallsBackToStaticPanAndClamps() {
        var c = Clip(); c.type = .audio
        XCTAssertEqual(Animation.value(of: "pan", in: c, at: 1), 0)
        c.pan = -0.4
        XCTAssertEqual(Animation.value(of: "pan", in: c, at: 1), -0.4)
        XCTAssertEqual(Animation.range(of: "pan", type: .audio), -1...1)
        XCTAssertEqual(Animation.clamp("pan", 5, type: .audio), 1)
        XCTAssertEqual(Animation.clamp("pan", -5, type: .audio), -1)
        XCTAssertEqual(Animation.clamp("pan", .nan, type: .audio), -1)   // 既存項目の作法(NaN は下限)
        XCTAssertEqual(Animation.label(of: "pan"), "パン")
        var d = Clip(); d.type = .audio
        d.setStaticValue(0.5, of: "pan"); XCTAssertEqual(d.pan, 0.5)
        d.setStaticValue(0, of: "pan"); XCTAssertNil(d.pan)
    }

    func testKeyframeEditingAddsPanKeyAtStaticValue() {
        var c = Clip(); c.type = .audio; c.duration = 2; c.pan = 0.3
        // キーが無い間は、設定値を書く(範囲外は丸める)
        KeyframeEditing.setValue(&c, key: "pan", 2, at: 1, tolerance: 0.01)
        XCTAssertEqual(c.pan, 1); XCTAssertNil(c.keyframes["pan"])
        // ◇ でキーを足すと、いまの値のキーができる。以降の編集はキーへ入る
        c.pan = 0.3
        XCTAssertTrue(KeyframeEditing.toggle(&c, key: "pan", at: 1, tolerance: 0.01))
        XCTAssertEqual(c.keyframes["pan"]?.map(\.v), [0.3, 0.3])
        KeyframeEditing.setValue(&c, key: "pan", -9, at: 1, tolerance: 0.01)
        XCTAssertEqual(c.keyframes["pan"]?.map(\.v), [0.3, -1])
        // 最後のキーを消すと、その値が設定値に戻る
        XCTAssertTrue(KeyframeEditing.toggle(&c, key: "pan", at: 1, tolerance: 0.01))
        XCTAssertEqual(c.keyframes["pan"]?.map(\.t), [0])
        XCTAssertTrue(KeyframeEditing.toggle(&c, key: "pan", at: 0, tolerance: 0.01))
        XCTAssertNil(c.keyframes["pan"]); XCTAssertEqual(c.pan, 0.3)
    }

    // MARK: ミキサー

    func testLeftToRightSweepSwapsChannelsOverTime() throws {
        let src = try tone()
        var c = clip(src)
        c.keyframes["pan"] = [Keyframe(t: 0, v: -1), Keyframe(t: 2, v: 1)]
        let y = try mix(project([c]))
        let early = (l: rms(window(y.l, 0.05, 0.25)), r: rms(window(y.r, 0.05, 0.25)))
        let mid = (l: rms(window(y.l, 0.95, 1.05)), r: rms(window(y.r, 0.95, 1.05)))
        let late = (l: rms(window(y.l, 1.75, 1.95)), r: rms(window(y.r, 1.75, 1.95)))
        XCTAssertGreaterThan(early.l, early.r * 5)         // 最初は左寄り
        XCTAssertGreaterThan(late.r, late.l * 5)           // 最後は右寄り
        XCTAssertEqual(mid.l, mid.r, accuracy: mid.l * 0.05) // 真ん中で等しい
        // 左は単調に減り、右は単調に増える(50ms ごと)
        var lastL = Double.infinity, lastR = 0.0
        for k in 0..<38 {
            let a = 0.05 + Double(k) * 0.05
            let l = rms(window(y.l, a, a + 0.05)), r = rms(window(y.r, a, a + 0.05))
            XCTAssertLessThan(l, lastL + 1e-4); XCTAssertGreaterThan(r, lastR - 1e-4)
            lastL = l; lastR = r
        }
    }

    func testSampleExactGainsFollowEnvelope() throws {
        // 時刻 t のゲインが AudioPan.gains(補間した pan) と一致する(元の音は 0.3 の正弦波なので、比で見る)
        let src = try tone()
        var plain = clip(src)
        let base = try mix(project([plain]), "base.caf")   // パン無し = 中央(ゲイン 1)
        plain.keyframes["pan"] = [Keyframe(t: 0, v: -1), Keyframe(t: 2, v: 1)]
        let y = try mix(project([plain]), "env.caf")
        for pos in [24000, 48000, 72000, 90000] {
            let t = Double(pos) / sr
            let g = AudioPan.gains(t - 1)    // −1 → 1 を 2 秒で線形
            XCTAssertEqual(y.l[pos], base.l[pos] * g.l, accuracy: 1e-5, "L \(pos)")
            XCTAssertEqual(y.r[pos], base.r[pos] * g.r, accuracy: 1e-5, "R \(pos)")
        }
    }

    func testNoKeysIsBitIdenticalToStaticPan() throws {
        let src = try tone()
        var staticPan = clip(src); AudioFxEditing.setPan(&staticPan, -0.6)
        let a = try mix(project([staticPan]), "a.caf")
        // 同じパンを、値が一定の 2 点のキーにしても聞こえ方は同じ(経路が違うので、わずかな丸めは許す)
        var keyed = clip(src); keyed.keyframes["pan"] = [Keyframe(t: 0, v: -0.6), Keyframe(t: 2, v: -0.6)]
        let b = try mix(project([keyed]), "b.caf")
        for i in stride(from: 0, to: a.l.count, by: 997) {
            XCTAssertEqual(a.l[i], b.l[i], accuracy: 1e-5); XCTAssertEqual(a.r[i], b.r[i], accuracy: 1e-5)
        }
        // キー無しの 2 回は完全一致(従来経路)で、静的パンの左右比も従来の値
        let a2 = try mix(project([staticPan]), "a2.caf")
        XCTAssertEqual(a.l, a2.l); XCTAssertEqual(a.r, a2.r)
        let g = AudioPan.gains(-0.6)
        XCTAssertEqual(rms(a.l[1000...]) / rms(a.r[1000...]), Double(g.l / g.r), accuracy: 0.01)
    }

    func testKeyframeOverridesStaticPan() throws {
        let src = try tone()
        var c = clip(src); c.pan = 1                                   // 静的は右いっぱい
        c.keyframes["pan"] = [Keyframe(t: 0, v: -1), Keyframe(t: 2, v: -1)] // キーは左いっぱい
        let y = try mix(project([c]))
        XCTAssertLessThan(rms(y.r[1000...]), 1e-6)
        XCTAssertGreaterThan(rms(y.l[1000...]), 0.1)
    }

    func testOutOfRangeAndNaNKeysAreClamped() throws {
        let src = try tone()
        var c = clip(src)
        c.keyframes["pan"] = [Keyframe(t: 0, v: 9), Keyframe(t: 2, v: 9)]   // 範囲外 → 右いっぱい
        let y = try mix(project([c]))
        XCTAssertLessThan(rms(y.l[1000...]), 1e-6)
        XCTAssertTrue(y.l.allSatisfy { $0.isFinite } && y.r.allSatisfy { $0.isFinite })
        XCTAssertNotNil(PanEnvelope([Keyframe(t: 0, v: 0)], sr: sr))
        XCTAssertNil(PanEnvelope([Keyframe(t: 0, v: .nan)], sr: sr))        // NaN のキーは捨てられ、包絡線なし
    }

    func testSweepAcrossChunkBoundaryIsContinuous() throws {
        // 10 秒の塊の境目をまたぐ長いクリップでも、パンが途切れない
        let url = tmp.appendingPathComponent("long.wav")
        try AudioFixture.writeSine(url, sampleRate: 48000, channels: 2, frequency: 440, segments: [(22, 0.5)])
        var c = clip(url.path, duration: 22)
        c.keyframes["pan"] = [Keyframe(t: 0, v: -1), Keyframe(t: 22, v: 1)]
        let y = try mix(project([c]))
        for boundary in [10.0, 20.0] {
            let i = Int(boundary * sr)
            let a = y.r[i - 2000..<i].map { abs($0) }.max()!, b = y.r[i..<i + 2000].map { abs($0) }.max()!
            XCTAssertEqual(a, b, accuracy: 0.02, "境目 \(boundary)")
        }
    }

    func testPanKeysChangeAudioCacheKeyInputs() {
        var c = Clip(); c.type = .audio
        XCTAssertFalse(c.hasPanKeys)
        c.keyframes["pan"] = [Keyframe(t: 0, v: 0)]
        XCTAssertTrue(c.hasPanKeys)
    }

    // MARK: 「音声エフェクトをすべて外す」とパンのキー

    func testHasAnyFxSeesPanKeysOnly() {
        var c = clip("/a.wav")
        XCTAssertFalse(AudioFxEditing.hasAnyFx(c))
        c.keyframes["pan"] = [Keyframe(t: 0, v: -1), Keyframe(t: 1, v: 1)]
        XCTAssertTrue(AudioFxEditing.hasAnyFx(c), "パンのキーだけでもメニューが押せる")
    }

    func testClearAllRemovesPanKeysAndStaticPanAndFx() throws {
        var c = clip(try tone(), duration: 2)
        c.audioFx = AudioFx(eq: AudioFx.EQ(low: 6))
        c.pan = 0.5
        c.keyframes["pan"] = [Keyframe(t: 0, v: -1), Keyframe(t: 2, v: -1)]
        c.keyframes["volume"] = [Keyframe(t: 0, v: 0.5), Keyframe(t: 2, v: 1)]
        XCTAssertTrue(AudioFxEditing.clearAll(&c))
        XCTAssertNil(c.audioFx); XCTAssertNil(c.pan)
        XCTAssertNil(c.keyframes["pan"]); XCTAssertFalse(c.hasPanKeys)
        XCTAssertNotNil(c.keyframes["volume"], "音量のキーは外さない")
        XCTAssertFalse(AudioFxEditing.hasAnyFx(c))
        XCTAssertFalse(AudioFxEditing.clearAll(&c))
    }

    func testClearAllOnPanKeysOnlyClipRemovesPanEffectInMix() throws {
        var c = clip(try tone(), duration: 2)
        c.keyframes["pan"] = [Keyframe(t: 0, v: -1), Keyframe(t: 2, v: -1)]   // 左いっぱい
        let before = try mix(project([c]), "before.caf")
        XCTAssertLessThan(rms(window(before.r, 0.5, 1.5)), 0.001)
        XCTAssertTrue(AudioFxEditing.clearAll(&c))
        let after = try mix(project([c]), "after.caf")
        XCTAssertEqual(rms(window(after.l, 0.5, 1.5)), rms(window(after.r, 0.5, 1.5)), accuracy: 0.001, "パンが外れて左右が同じになる")
        XCTAssertGreaterThan(rms(window(after.r, 0.5, 1.5)), 0.05)
    }

    // MARK: 保存と復元

    func testPanKeyframesRoundTrip() throws {
        var c = clip("/a.wav")
        c.keyframes["pan"] = [Keyframe(t: 0, v: -1), Keyframe(t: 1, v: 0.25, ease: .easeIn), Keyframe(t: 2, v: 1)]
        let url = tmp.appendingPathComponent("rt.ymproj")
        try project([c]).encoded().write(to: url)
        let back = try XCTUnwrap(Project.load(from: url).allClips.first)
        XCTAssertEqual(back.keyframes["pan"], c.keyframes["pan"])
        XCTAssertNil(back.pan)   // 静的パンは書かれない
    }

    func testOldProjectWithoutPanKeysLoadsAndStaysStatic() throws {
        var c = clip("/a.wav"); c.pan = -0.35; c.keyframes["volume"] = [Keyframe(t: 0, v: 0.5), Keyframe(t: 1, v: 1)]
        let url = tmp.appendingPathComponent("old.ymproj")
        try project([c]).encoded().write(to: url)
        let s = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        XCTAssertFalse(s.contains("\"pan\":[")); XCTAssertFalse(s.contains("\"pan\" : ["))
        let back = try XCTUnwrap(Project.load(from: url).allClips.first)
        XCTAssertEqual(back.pan, -0.35)
        XCTAssertNil(back.keyframes["pan"])
        XCTAssertFalse(back.hasPanKeys)
        XCTAssertEqual(Animation.value(of: "pan", in: back, at: 0.5), -0.35)
    }
}
