import XCTest
@testable import MovieCutCore

/// 第3波「音パラメータ」: EQ の周波数と Q(項目1)ほか。
final class Wave3AudioParamTests: XCTestCase {
    let sr = 48000.0
    func dB(_ v: Double) -> Double { 20 * log10(max(v, 1e-12)) }
    func decode<T: Decodable>(_ json: String, as: T.Type = T.self) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }
    func encoded<T: Encodable>(_ v: T) throws -> String {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        return String(decoding: try e.encode(v), as: UTF8.self)
    }
    func clip() -> Clip { var c = Clip(); c.type = .audio; c.src = "a.wav"; c.duration = 2; c.srcDuration = 2; return c }

    // MARK: 項目1: EQ の周波数・Q

    /// 新しいキーが無い JSON は、従来の固定値(100 Hz / 1 kHz Q=1 / 8 kHz)と完全に同じ係数になる。
    func testOldEQJSONKeepsFixedFrequencies() throws {
        let eq: AudioFx.EQ = try decode(#"{"low":4,"mid":-3,"high":5}"#)
        XCTAssertFalse(eq.hasCustomShape)
        XCTAssertEqual(eq.lowFreqHz, 100); XCTAssertEqual(eq.midFreqHz, 1000); XCTAssertEqual(eq.highFreqHz, 8000); XCTAssertEqual(eq.midQValue, 1)
        for f in [50.0, 100, 300, 1000, 3000, 8000, 15000] {
            let old = Biquad.lowShelf(f0: 100, gainDb: 4, sr: sr).magnitude(at: f, sr: sr)
                * Biquad.peaking(f0: 1000, gainDb: -3, q: 1, sr: sr).magnitude(at: f, sr: sr)
                * Biquad.highShelf(f0: 8000, gainDb: 5, sr: sr).magnitude(at: f, sr: sr)
            XCTAssertEqual(EQProcessor.magnitude(eq, at: f, sr: sr), old, "f=\(f)")
        }
        XCTAssertEqual(try encoded(eq), #"{"high":5,"low":4,"mid":-3}"#)   // 新しいキーは書かない
    }

    func testCustomEQFrequencyAndQ() throws {
        var eq = AudioFx.EQ(mid: 9)
        eq.midFreq = 3000; eq.midQ = 4
        XCTAssertEqual(dB(EQProcessor.magnitude(eq, at: 3000, sr: sr)), 9, accuracy: 0.1)
        XCTAssertLessThan(dB(EQProcessor.magnitude(eq, at: 1000, sr: sr)), 1)          // 既定の 1 kHz にはもう効かない
        var narrow = eq, wide = eq; narrow.midQ = 10; wide.midQ = 0.5
        XCTAssertLessThan(dB(EQProcessor.magnitude(narrow, at: 4000, sr: sr)), dB(EQProcessor.magnitude(wide, at: 4000, sr: sr)))
        // シェルフの肩の移動
        var sh = AudioFx.EQ(low: 8); sh.lowFreq = 400
        XCTAssertGreaterThan(dB(EQProcessor.magnitude(sh, at: 200, sr: sr)), dB(EQProcessor.magnitude(AudioFx.EQ(low: 8), at: 200, sr: sr)) + 2)
        // 往復
        let back: AudioFx.EQ = try decode(try encoded(eq))
        XCTAssertEqual(back, eq)
        // 範囲外は丸める
        var bad = AudioFx.EQ(mid: 3); bad.midFreq = 99999; bad.midQ = 0
        XCTAssertEqual(bad.midFreqHz, 20000); XCTAssertEqual(bad.midQValue, 0.3)
    }

    func testEQCacheTokenChangesOnlyWithShape() {
        var a = AudioFx(eq: AudioFx.EQ(mid: 3)), b = a
        XCTAssertEqual(a.cacheToken, b.cacheToken)
        b.eq?.midFreq = 2000
        XCTAssertNotEqual(a.cacheToken, b.cacheToken)
        a.eq?.midFreq = 2000
        XCTAssertEqual(a.cacheToken, b.cacheToken)
    }

    func testEQEditingStoresShapeAndDropsDefaults() {
        var c = clip()
        XCTAssertTrue(AudioFxEditing.setEQ(&c, band: .mid, db: 5))
        XCTAssertTrue(AudioFxEditing.setEQFreq(&c, band: .mid, hz: 2500))
        XCTAssertTrue(AudioFxEditing.setEQQ(&c, band: .mid, q: 3))
        XCTAssertEqual(c.audioFx?.eq?.midFreqHz, 2500); XCTAssertEqual(c.audioFx?.eq?.midQValue, 3)
        // ゲインを 0 に戻しても周波数・Q は残る / 既定へ戻すと書かれない
        XCTAssertTrue(AudioFxEditing.setEQ(&c, band: .mid, db: 0))
        XCTAssertNotNil(c.audioFx?.eq)
        XCTAssertTrue(AudioFxEditing.setEQFreq(&c, band: .mid, hz: 1000))
        XCTAssertTrue(AudioFxEditing.setEQQ(&c, band: .mid, q: 1))
        XCTAssertNil(c.audioFx)
        // 周波数・Q だけのリセット(ゲインは残す)
        _ = AudioFxEditing.setEQ(&c, band: .high, db: 4); _ = AudioFxEditing.setEQFreq(&c, band: .high, hz: 5000); _ = AudioFxEditing.setEQQ(&c, band: .high, q: 2)
        XCTAssertTrue(AudioFxEditing.resetEQShape(&c))
        XCTAssertEqual(c.audioFx?.eq?.highDb, 4); XCTAssertFalse(c.audioFx!.eq!.hasCustomShape)
    }

    func testParametricEQOldJSONAndCustomBands() throws {
        let old: AudioFx.ParametricEQ = try decode(#"{"g250":4,"g4000":-5}"#)
        XCTAssertFalse(old.hasCustomShape)
        for f in [100.0, 250, 1000, 4000, 9000] {
            let ref = Biquad.peaking(f0: 250, gainDb: 4, q: 1, sr: sr).magnitude(at: f, sr: sr)
                * Biquad.peaking(f0: 4000, gainDb: -5, q: 1, sr: sr).magnitude(at: f, sr: sr)
            XCTAssertEqual(ParametricEQProcessor.magnitude(old, at: f, sr: sr), ref, "f=\(f)")
        }
        XCTAssertEqual(try encoded(old), #"{"g250":4,"g4000":-5}"#)

        var c = clip()
        XCTAssertTrue(AudioFxEditing.setParametricEQ(&c, band: .b250, db: 6))
        XCTAssertTrue(AudioFxEditing.setParametricEQFreq(&c, band: .b250, hz: 500))
        XCTAssertTrue(AudioFxEditing.setParametricEQQ(&c, band: .b250, q: 5))
        let eq = c.audioFx!.extended!.equalizer!
        XCTAssertEqual(eq.freq(1), 500); XCTAssertEqual(eq.q(1), 5); XCTAssertEqual(eq.freq(0), 60)
        XCTAssertEqual(dB(ParametricEQProcessor.magnitude(eq, at: 500, sr: sr)), 6, accuracy: 0.1)
        XCTAssertLessThan(dB(ParametricEQProcessor.magnitude(eq, at: 250, sr: sr)), 2)
        let back: AudioFx.ParametricEQ = try decode(try encoded(eq))
        XCTAssertEqual(back, eq)
        XCTAssertNotEqual(AudioFx(extended: AudioFx.Extended(equalizer: eq)).cacheToken, AudioFx(extended: AudioFx.Extended(equalizer: AudioFx.ParametricEQ(g250: 6))).cacheToken)
        // 既定へ戻すと消える
        XCTAssertTrue(AudioFxEditing.resetParametricEQShape(&c))
        XCTAssertFalse(c.audioFx!.extended!.equalizer!.hasCustomShape)
        XCTAssertTrue(AudioFxEditing.setParametricEQ(&c, band: .b250, db: 0))
        XCTAssertNil(c.audioFx)
    }

    // MARK: 項目2: リバーブの個別パラメータ

    func impulse(_ seconds: Double) -> [Float] { var x = [Float](repeating: 0, count: Int(seconds * sr)); x[0] = 1; return x }
    func runReverb(_ r: AudioFx.Reverb, _ x: [Float]) -> [Float] {
        let p = ReverbProcessor(r, sr: sr)
        var l = x, rr = x
        l.withUnsafeMutableBufferPointer { lp in rr.withUnsafeMutableBufferPointer { rp in p.process(lp.baseAddress!, rp.baseAddress!, lp.count) } }
        return l
    }
    func energy(_ y: [Float], from t: Double, to u: Double? = nil) -> Double {
        let e = u.map { Int($0 * sr) } ?? y.count
        return y[Int(t * sr)..<e].reduce(0.0) { $0 + Double($1) * Double($1) }
    }

    func testReverbOldJSONHasNoDetailAndPresetValuesMatchExplicit() throws {
        let old: AudioFx.Reverb = try decode(#"{"mix":0.4,"size":"large"}"#)
        XCTAssertFalse(old.hasCustomDetail)
        XCTAssertEqual(try encoded(old), #"{"mix":0.4,"size":"large"}"#)
        // プリセット由来の値をそのまま個別指定しても、同じ音になる(個別指定の経路が既定を変えない)
        let p = ReverbProcessor.params(for: .large)
        var explicit = old; explicit.decay = Double(p.feedback); explicit.damp = Double(p.damp)
        let x = impulse(1)
        XCTAssertEqual(runReverb(old, x), runReverb(explicit, x))
        XCTAssertEqual(AudioFx(reverb: old).cacheToken, "rev=0.4,large")
    }

    func testReverbDecayDampPreDelayChangeTheSound() {
        let base = AudioFx.Reverb(mix: 1, size: .medium)
        let x = impulse(3)
        var long = base; long.decay = 0.96
        var short = base; short.decay = 0.6
        XCTAssertGreaterThan(energy(runReverb(long, x), from: 1.5), energy(runReverb(short, x), from: 1.5) * 10)
        // ダンピングを強くすると高域が減衰して全体のエネルギーが減る
        var dull = base; dull.damp = 0.9
        var bright = base; bright.damp = 0
        XCTAssertLessThan(energy(runReverb(dull, x), from: 0.1), energy(runReverb(bright, x), from: 0.1))
        // プリディレイ: 立ち上がりが遅れる(100 ms 以内は無音、そのあと鳴る)
        var pre = base; pre.preDelay = 100
        let y = runReverb(pre, x), y0 = runReverb(base, x)
        XCTAssertGreaterThan(energy(y0, from: 0.0, to: 0.1), 1e-9)
        XCTAssertEqual(energy(y, from: 0.0, to: 0.09), 0, accuracy: 1e-12)
        XCTAssertGreaterThan(energy(y, from: 0.1, to: 0.3), 1e-9)
        XCTAssertTrue(y.allSatisfy { $0.isFinite })
        // 範囲外は丸める
        var bad = base; bad.decay = 5; bad.damp = -1; bad.preDelay = 9999
        XCTAssertEqual(bad.decayValue, 0.97); XCTAssertEqual(bad.dampValue, 0); XCTAssertEqual(bad.preDelayMs, 200)
        XCTAssertTrue(runReverb(bad, x).allSatisfy { $0.isFinite })
    }

    func testReverbDetailEditingAndJSONRoundTrip() throws {
        var c = clip()
        XCTAssertTrue(AudioFxEditing.setReverbSize(&c, .hall))
        XCTAssertTrue(AudioFxEditing.setReverbDetail(&c, .decay, 0.9))
        XCTAssertTrue(AudioFxEditing.setReverbDetail(&c, .preDelay, 40))
        XCTAssertEqual(AudioFxEditing.ReverbDetail.decay.value(of: c.audioFx!.reverb!), 0.9)
        let back: AudioFx.Reverb = try decode(try encoded(c.audioFx!.reverb!))
        XCTAssertEqual(back, c.audioFx!.reverb!)
        // プリセットを選び直すと残響の長さの個別指定は外れ、プリディレイは残る
        XCTAssertTrue(AudioFxEditing.setReverbSize(&c, .small))
        XCTAssertNil(c.audioFx!.reverb!.decay); XCTAssertEqual(c.audioFx!.reverb!.preDelay, 40)
        XCTAssertEqual(AudioFxEditing.ReverbDetail.decay.value(of: c.audioFx!.reverb!), Double(ReverbProcessor.params(for: .small).feedback))
        XCTAssertTrue(AudioFxEditing.resetReverbDetail(&c))
        XCTAssertFalse(c.audioFx!.reverb!.hasCustomDetail)
        // 個別指定は再生用の鍵に反映される
        var a = AudioFx(reverb: AudioFx.Reverb(mix: 0.5, size: .medium)), b = a
        b.reverb?.preDelay = 30
        XCTAssertNotEqual(a.cacheToken, b.cacheToken)
        a.reverb?.preDelay = 30
        XCTAssertEqual(a.cacheToken, b.cacheToken)
    }

    // MARK: 項目3: ディレイの BPM 同期(UI 換算のみ)

    func testNoteToSecondsConversion() {
        let r = AudioFx.Delay.timeRange
        // 120 BPM: 4分 = 0.5 秒、8分 = 0.25 秒、付点8分 = 0.375 秒、8分3連 = 1/6 秒
        XCTAssertEqual(BpmSync.delaySeconds(bpm: 120, note: .init(.quarter), range: r)?.seconds, 0.5)
        XCTAssertEqual(BpmSync.delaySeconds(bpm: 120, note: .init(.eighth), range: r)?.seconds, 0.25)
        XCTAssertEqual(BpmSync.delaySeconds(bpm: 120, note: .init(.eighth, .dotted), range: r)?.seconds, 0.375)
        XCTAssertEqual(BpmSync.delaySeconds(bpm: 120, note: .init(.eighth, .triplet), range: r)?.seconds ?? 0, 0.167, accuracy: 1e-9)
        XCTAssertEqual(BpmSync.delaySeconds(bpm: 90, note: .init(.quarter), range: r)?.seconds ?? 0, 0.667, accuracy: 1e-9)
        XCTAssertEqual(BpmSync.delaySeconds(bpm: 120, note: .init(.quarter), range: r)?.clamped, false)
    }

    func testNoteConversionClampsAndRejectsBadBpm() {
        let r = AudioFx.Delay.timeRange   // 0.01〜2 秒
        let slow = BpmSync.delaySeconds(bpm: 40, note: .init(.whole), range: r)!   // 6 秒 → 2 秒に収める
        XCTAssertEqual(slow.seconds, 2); XCTAssertTrue(slow.clamped)
        let fast = BpmSync.delaySeconds(bpm: 400, note: .init(.sixteenth, .triplet), range: r)!   // 約 0.025 秒(範囲内)
        XCTAssertFalse(fast.clamped)
        XCTAssertNil(BpmSync.delaySeconds(bpm: nil, note: .init(.quarter), range: r))
        XCTAssertNil(BpmSync.delaySeconds(bpm: 0, note: .init(.quarter), range: r))
        XCTAssertNil(BpmSync.delaySeconds(bpm: .nan, note: .init(.quarter), range: r))
        XCTAssertNil(BpmSync.delaySeconds(bpm: 5000, note: .init(.quarter), range: r))
        XCTAssertEqual(BpmSync.Note.all.count, 15)
    }

    /// 換算結果は従来どおりの秒だけで保存され、保存形式に BPM や音符は現れない。
    func testBpmSyncKeepsStorageFormatSecondsOnly() throws {
        var c = clip()
        let s = BpmSync.delaySeconds(bpm: 128, note: .init(.eighth, .dotted), range: AudioFx.Delay.timeRange)!.seconds
        XCTAssertTrue(AudioFxEditing.setDelayTime(&c, seconds: s))
        XCTAssertEqual(c.audioFx?.delay?.timeSeconds ?? 0, 0.352, accuracy: 1e-9)      // 60/128 × 0.75 = 0.3516
        let json = try encoded(c.audioFx!.delay!)
        XCTAssertEqual(json, #"{"time":0.352}"#)
        let old: AudioFx.Delay = try decode(#"{"time":0.3,"feedback":0.4,"mix":0.3}"#)
        XCTAssertEqual(old.timeSeconds, 0.3)
        // エコーも同様
        XCTAssertTrue(AudioFxEditing.setEchoTime(&c, seconds: 5))                      // 範囲(〜2 秒)に収まる
        XCTAssertEqual(c.audioFx?.extended?.echo?.timeSeconds, 2)
        XCTAssertEqual(try encoded(c.audioFx!.extended!.echo!), #"{"time":2}"#)
    }

    // MARK: 項目4: BPM 指定でテンポを合わせる(速度倍率の計算)

    func testSpeedRatioFromBpm() {
        // 倍率 = 目標 ÷ 素材
        let m = BpmSync.speedRatio(sourceBpm: 120, targetBpm: 150)!
        XCTAssertEqual(m.ratio, 1.25, accuracy: 1e-12); XCTAssertFalse(m.clamped)
        XCTAssertEqual(BpmSync.speedRatio(sourceBpm: 140, targetBpm: 70)!.ratio, 0.5, accuracy: 1e-12)
        XCTAssertEqual(BpmSync.speedRatio(sourceBpm: 100, targetBpm: 100)!.ratio, 1)
        // 0.25〜4 の外は丸めて、丸めたことと元の倍率が分かる
        let hi = BpmSync.speedRatio(sourceBpm: 60, targetBpm: 300)!       // 5 倍 → 4
        XCTAssertEqual(hi.ratio, 4); XCTAssertTrue(hi.clamped); XCTAssertEqual(hi.requested, 5, accuracy: 1e-12)
        let lo = BpmSync.speedRatio(sourceBpm: 300, targetBpm: 60)!       // 0.2 倍 → 0.25
        XCTAssertEqual(lo.ratio, 0.25); XCTAssertTrue(lo.clamped)
        // 境界ちょうどは丸めない
        XCTAssertFalse(BpmSync.speedRatio(sourceBpm: 100, targetBpm: 400)!.clamped)
        // 無効な BPM は計算しない
        XCTAssertNil(BpmSync.speedRatio(sourceBpm: nil, targetBpm: 120))
        XCTAssertNil(BpmSync.speedRatio(sourceBpm: 0, targetBpm: 120))
        XCTAssertNil(BpmSync.speedRatio(sourceBpm: 120, targetBpm: .infinity))
        XCTAssertNil(BpmSync.speedRatio(sourceBpm: 120, targetBpm: 10))
    }
}
