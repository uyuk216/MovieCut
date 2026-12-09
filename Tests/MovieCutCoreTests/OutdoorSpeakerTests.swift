import XCTest
@testable import MovieCutCore

/// 屋外スピーカー(仕様 10): 保存形式・パラメータ対応・DSP の数値確認。
final class OutdoorSpeakerTests: XCTestCase {
    let sr = 48000.0

    func sine(_ f: Double, amp: Float = 0.1, seconds: Double = 1) -> [Float] {
        (0..<Int(seconds * sr)).map { amp * Float(sin(2 * .pi * f * Double($0) / sr)) }
    }
    func rms(_ x: ArraySlice<Float>) -> Double { (x.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(1, x.count))).squareRoot() }
    func dB(_ v: Double) -> Double { 20 * log10(max(v, 1e-12)) }

    /// 左右別々の信号をチェーンに通す。
    func runChain(_ fx: AudioFx, l lx: [Float], r rx: [Float]) -> (l: [Float], r: [Float]) {
        var l = lx, r = rx
        let c = AudioFxChain(fx, sr: sr)
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in c.process(lp.baseAddress!, rp.baseAddress!, lp.count) } }
        return (l, r)
    }

    // MARK: 保存形式

    func testOutdoorSpeakerRoundTripsThroughJSON() throws {
        let fx = AudioFx(outdoorSpeaker: AudioFx.OutdoorSpeaker(distance: 0.5, size: 0.5))
        let data = try JSONEncoder().encode(fx)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"outdoorSpeaker\""), json)
        XCTAssertTrue(json.contains("\"distance\":0.5"), json)
        XCTAssertTrue(json.contains("\"size\":0.5"), json)
        XCTAssertFalse(json.contains("\"enabled\""), "enabled は true のとき書かない: \(json)")
        XCTAssertEqual(try JSONDecoder().decode(AudioFx.self, from: data), fx)
        XCTAssertTrue(fx.isActive); XCTAssertTrue(fx.hasChain); XCTAssertFalse(fx.isEmpty)
        XCTAssertEqual(fx.cacheToken, "os=0.5,0.5")
    }

    func testOutdoorSpeakerDisabledWritesEnabledFalseAndIsInactive() throws {
        let fx = AudioFx(outdoorSpeaker: AudioFx.OutdoorSpeaker(distance: 0.25, size: 0.75, enabled: false))
        let json = String(decoding: try JSONEncoder().encode(fx), as: UTF8.self)
        XCTAssertTrue(json.contains("\"enabled\":false"), json)
        let back = try JSONDecoder().decode(AudioFx.self, from: Data(json.utf8))
        XCTAssertEqual(back, fx)
        XCTAssertFalse(back.outdoorSpeaker!.isActive)
        XCTAssertFalse(back.isActive); XCTAssertFalse(back.hasChain)
        XCTAssertEqual(back.cacheToken, "", "効いていないものは再生鍵に入れない")
        XCTAssertFalse(back.isEmpty, "設定値は残るので空ではない")
    }

    func testOutdoorSpeakerUnknownKeysAreKept() throws {
        let src = #"{"outdoorSpeaker":{"distance":0.3,"futureKey":7}}"#
        let fx = try JSONDecoder().decode(AudioFx.self, from: Data(src.utf8))
        XCTAssertEqual(fx.outdoorSpeaker?.distanceValue, 0.3)
        XCTAssertEqual(fx.outdoorSpeaker?.sizeValue, 0.5, "省略した size は既定 0.5")
        let out = String(decoding: try JSONEncoder().encode(fx), as: UTF8.self)
        XCTAssertTrue(out.contains("futureKey"), "知らないキーは書き戻す: \(out)")
    }

    func testNoOutdoorSpeakerWritesNothing() throws {
        let plain = String(decoding: try JSONEncoder().encode(AudioFx()), as: UTF8.self)
        XCTAssertFalse(plain.contains("outdoorSpeaker"))
    }

    // MARK: パラメータ対応

    func testParameterMappingAtRecipePoint() {
        let o = AudioFx.OutdoorSpeaker(distance: 0.5, size: 0.5)
        XCTAssertEqual(o.delaySeconds, 0.347, accuracy: 1e-9, "distance 0.5 で遅延 347ms")
        XCTAssertEqual(o.gainDb, -12, accuracy: 1e-9, "distance 0.5 で音量 −12dB")
        XCTAssertEqual(o.lowScale, 1, accuracy: 1e-9, "size 0.5 で低音はレシピどおり 1 倍")
    }

    func testParameterMappingEndpointsAndClamps() {
        XCTAssertEqual(AudioFx.OutdoorSpeaker(distance: 0).delaySeconds, 0.347 * 0.4, accuracy: 1e-9)
        XCTAssertEqual(AudioFx.OutdoorSpeaker(distance: 0).gainDb, -6, accuracy: 1e-9)
        XCTAssertEqual(AudioFx.OutdoorSpeaker(distance: 1).delaySeconds, 0.347 * 1.6, accuracy: 1e-9)
        XCTAssertEqual(AudioFx.OutdoorSpeaker(distance: 1).gainDb, -18, accuracy: 1e-9)
        XCTAssertEqual(AudioFx.OutdoorSpeaker(size: 0).lowScale, 0, accuracy: 1e-9)
        XCTAssertEqual(AudioFx.OutdoorSpeaker(size: 1).lowScale, 2, accuracy: 1e-9)
        // 範囲外・非有限は収める
        XCTAssertEqual(AudioFx.OutdoorSpeaker(distance: 9).distanceValue, 1)
        XCTAssertEqual(AudioFx.OutdoorSpeaker(distance: -9).distanceValue, 0)
        XCTAssertEqual(AudioFx.OutdoorSpeaker(distance: .nan).distanceValue, 0.5)
        XCTAssertEqual(AudioFx.OutdoorSpeaker(size: .infinity).sizeValue, 0.5)
    }

    // MARK: 編集

    func testOutdoorSpeakerEditing() {
        var c = Clip(); c.type = .audio; c.src = "/tmp/a.wav"; c.duration = 2
        XCTAssertTrue(AudioFxEditing.setOutdoorSpeakerEnabled(&c, true))
        XCTAssertFalse(AudioFxEditing.setOutdoorSpeakerEnabled(&c, true))
        XCTAssertEqual(c.audioFx?.outdoorSpeaker?.distanceValue, 0.5)
        XCTAssertTrue(AudioFxEditing.setOutdoorSpeaker(&c, .distance, 0.756))
        XCTAssertEqual(c.audioFx?.outdoorSpeaker?.distance, 0.76, "小数 2 桁に丸める")
        XCTAssertTrue(AudioFxEditing.setOutdoorSpeaker(&c, .size, 2))
        XCTAssertEqual(c.audioFx?.outdoorSpeaker?.size, 1, "0〜1 に収める")
        XCTAssertFalse(AudioFxEditing.setOutdoorSpeaker(&c, .size, 1))
        XCTAssertTrue(AudioFxEditing.setOutdoorSpeakerEnabled(&c, false))
        XCTAssertFalse(c.hasAudioFx, "切ってあるものは音に効かない")
        XCTAssertEqual(c.audioFx?.outdoorSpeaker?.distance, 0.76, "切っても設定値は残る")
        // 対応しないクリップでは何もしない
        var img = Clip(); img.type = .image
        XCTAssertFalse(AudioFxEditing.setOutdoorSpeakerEnabled(&img, true))
        XCTAssertFalse(AudioFxEditing.setOutdoorSpeaker(&img, .distance, 0.5))
    }

    // MARK: DSP

    func testMonoMakesChannelsIdenticalAndKeepsSignal() {
        let fx = AudioFx(outdoorSpeaker: AudioFx.OutdoorSpeaker(distance: 0.5, size: 0.5))
        let l = sine(440, amp: 0.4, seconds: 1)
        let r = sine(220, amp: 0.2, seconds: 1)   // 左右で違う信号
        let y = runChain(fx, l: l, r: r)
        XCTAssertEqual(y.l, y.r, "モノラル化で左右が一致する")
        XCTAssertGreaterThan(rms(y.l[Int(sr / 2)...]), 0.01, "無音でないこと(信号が残る)")
        XCTAssertTrue(y.l.allSatisfy { $0.isFinite })
    }

    func testSilenceStaysSilence() {
        let fx = AudioFx(outdoorSpeaker: AudioFx.OutdoorSpeaker())
        let z = [Float](repeating: 0, count: Int(sr))
        let y = runChain(fx, l: z, r: z)
        XCTAssertEqual(y.l, z); XCTAssertEqual(y.r, z)
    }

    func testFrequencyResponseShape() {
        let o = AudioFx.OutdoorSpeaker(distance: 0.5, size: 0.5)
        // ゲイン+EQ の合成応答(ディレイなし)。EQ だけの目安は仕様どおり 5kHz 約 −18dB / 10kHz 約 −15dB で、ここにゲイン −12dB が乗る
        XCTAssertEqual(dB(OutdoorSpeakerProcessor.magnitude(o, at: 5000, sr: sr)), -30, accuracy: 2)
        XCTAssertEqual(dB(OutdoorSpeakerProcessor.magnitude(o, at: 10000, sr: sr)), -27, accuracy: 3)
        // 80Hz は持ち上がり、10kHz は 80Hz より 20dB 以上小さい
        let g80 = dB(OutdoorSpeakerProcessor.magnitude(o, at: 80, sr: sr))
        let g10k = dB(OutdoorSpeakerProcessor.magnitude(o, at: 10000, sr: sr))
        XCTAssertGreaterThan(g80, dB(OutdoorSpeakerProcessor.magnitude(o, at: 1000, sr: sr)) + 5, "80Hz 付近が持ち上がる")
        XCTAssertGreaterThan(g80 - g10k, 20, "10kHz が 80Hz より 20dB 以上小さい")
        // size を上げると 80Hz がさらに持ち上がり、下げると持ち上がらない
        XCTAssertGreaterThan(dB(OutdoorSpeakerProcessor.magnitude(AudioFx.OutdoorSpeaker(size: 1), at: 80, sr: sr)), g80)
        XCTAssertLessThan(dB(OutdoorSpeakerProcessor.magnitude(AudioFx.OutdoorSpeaker(size: 0), at: 80, sr: sr)), g80)
    }

    func testChainFrequencyResponseMeasured() {
        // チェーン全体(ディレイ込み)でも、定常状態で 80Hz が残り 10kHz が大きく下がる
        let fx = AudioFx(outdoorSpeaker: AudioFx.OutdoorSpeaker(distance: 0.5, size: 0.5))
        func steadyGain(_ f: Double) -> Double {
            let x = sine(f, amp: 0.1, seconds: 2)
            let y = runChain(fx, l: x, r: x)
            return dB(rms(y.l[Int(1.5 * sr)...])) - dB(rms(x[Int(1.5 * sr)...]))
        }
        let g80 = steadyGain(80), g10k = steadyGain(10000)
        XCTAssertGreaterThan(g80, -10, "80Hz はゲイン −12dB を低音の持ち上げとディレイでほぼ取り戻す")
        XCTAssertGreaterThan(g80 - g10k, 15, "10kHz が大きく下がる(ディレイの位相で ±数dB 振れるため 15dB で見る)")
    }

    func testChainWithoutOutdoorSpeakerIsUnchanged() {
        // outdoorSpeaker が無いクリップは従来と完全同一(空のチェーンは素通し)
        let x = sine(440, amp: 0.3, seconds: 1)
        let y = runChain(AudioFx(), l: x, r: x)
        XCTAssertEqual(y.l, x); XCTAssertEqual(y.r, x)
        // 無効(enabled=false)でも素通し
        let off = AudioFx(outdoorSpeaker: AudioFx.OutdoorSpeaker(enabled: false))
        let z = runChain(off, l: x, r: x)
        XCTAssertEqual(z.l, x); XCTAssertEqual(z.r, x)
    }
}
