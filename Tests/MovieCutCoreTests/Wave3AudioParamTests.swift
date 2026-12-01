import XCTest
import AVFoundation
@testable import MovieCutCore

/// 第3波「音パラメータ」: EQ の周波数と Q(項目1)ほか。
final class Wave3AudioParamTests: XCTestCase {
    let sr = 48000.0
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("wave3-tests-\(UUID().uuidString)")
    override func setUpWithError() throws { try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }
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

    /// 第3波修正 項目1: シェルフの Q は 1/√2 まで。最大にしてもゲインの範囲を大きく超えず、カットで持ち上がらない。
    func testShelfQIsCappedSoResponseStaysWithinGain() throws {
        var c = clip()
        XCTAssertTrue(AudioFxEditing.setEQ(&c, band: .low, db: -12))
        XCTAssertFalse(AudioFxEditing.setEQQ(&c, band: .low, q: 20), "上限は既定と同じなので書かない")
        XCTAssertNil(c.audioFx?.eq?.lowQ, "上限(0.71)は従来式のまま nil")
        // 範囲外の保存値(Q=20)を直接読んでも暴れない
        var eq = AudioFx.EQ(low: -12, high: 12); eq.lowQ = 20; eq.highQ = 20
        XCTAssertLessThanOrEqual(try XCTUnwrap(eq.lowQCustom), 0.7072)
        for f in stride(from: 20.0, through: 20000.0, by: 7.0) {
            XCTAssertLessThanOrEqual(dB(EQProcessor.magnitude(eq, at: f, sr: sr)), 12.3, "f=\(f)")
        }
        var cut = AudioFx.EQ(low: -12); cut.lowQ = 20
        for f in stride(from: 20.0, through: 20000.0, by: 7.0) {
            XCTAssertLessThanOrEqual(dB(EQProcessor.magnitude(cut, at: f, sr: sr)), 0.05, "f=\(f)")
        }
        // 絞った Q(0.5)は書かれ、既定 0.71 に戻すと消える
        XCTAssertTrue(AudioFxEditing.setEQQ(&c, band: .high, q: 0.5))
        XCTAssertEqual(c.audioFx?.eq?.highQ, 0.5)
        _ = AudioFxEditing.setEQQ(&c, band: .high, q: 0.71)
        XCTAssertNil(c.audioFx?.eq?.highQ)
        // 5 バンド側は全部ピーキングなので上限は従来どおり 0.3〜20
        XCTAssertEqual(AudioFx.ParametricEQ.qRange, 0.3...20)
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

    /// 第3波修正 項目2: ディレイ/エコーの自動入力は「検出 BPM × 速度の絶対値」。×2 のクリップで秒が半分になる。
    func testPlaybackBpmReflectsClipSpeed() throws {
        let r = BpmSync.Note(.quarter), range = AudioFx.Delay.timeRange
        let x1 = try XCTUnwrap(BpmSync.playbackBpm(sourceBpm: 120, speed: 1))
        let x2 = try XCTUnwrap(BpmSync.playbackBpm(sourceBpm: 120, speed: 2))
        XCTAssertEqual(try XCTUnwrap(BpmSync.delaySeconds(bpm: x1, note: r, range: range)).seconds, 0.5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(BpmSync.delaySeconds(bpm: x2, note: r, range: range)).seconds, 0.25, accuracy: 1e-9)
        XCTAssertEqual(BpmSync.playbackBpm(sourceBpm: 120, speed: -0.5), 60)   // 逆再生はテンポに影響しない(絶対値)
        XCTAssertNil(BpmSync.playbackBpm(sourceBpm: 120, speed: 0))
        XCTAssertNil(BpmSync.playbackBpm(sourceBpm: .nan, speed: 1))
    }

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

    // MARK: 項目5: ディエッサー

    func sine(_ f: Double, amp: Float, seconds: Double = 1) -> [Float] {
        (0..<Int(seconds * sr)).map { amp * Float(sin(2 * .pi * f * Double($0) / sr)) }
    }
    func add(_ a: [Float], _ b: [Float]) -> [Float] { zip(a, b).map { $0 + $1 } }
    /// 周波数 f の成分の振幅(DFT 1 ビン、後半だけ = 立ち上がりを除く)。
    func amplitude(_ x: [Float], at f: Double) -> Double {
        let part = x[(x.count / 2)...]
        var re = 0.0, im = 0.0
        for (k, v) in part.enumerated() {
            let ph = 2 * Double.pi * f * Double(k) / sr
            re += Double(v) * cos(ph); im -= Double(v) * sin(ph)
        }
        return 2 * (re * re + im * im).squareRoot() / Double(part.count)
    }
    func deEss(_ x: [Float], _ d: AudioFx.DeEsser) -> [Float] {
        let p = DeEsserProcessor(d, sr: sr)
        var l = x, r = x
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in p.process(lp.baseAddress!, rp.baseAddress!, lp.count) } }
        return l
    }

    /// 歯擦音の帯域(7 kHz)が強い信号は、その帯域だけが下がる。声の帯域(300 Hz)は変わらない。
    func testDeEsserReducesOnlySibilanceBand() {
        let x = add(sine(300, amp: 0.2), sine(7000, amp: 0.3))
        let y = deEss(x, AudioFx.DeEsser(threshold: -30, reduction: 12))
        let drop = dB(amplitude(y, at: 7000) / amplitude(x, at: 7000))
        XCTAssertLessThan(drop, -9, "7 kHz は 12 dB 近く下がる")
        XCTAssertGreaterThan(drop, -13, "低減量の上限(12 dB)を超えて下げない")
        XCTAssertEqual(dB(amplitude(y, at: 300) / amplitude(x, at: 300)), 0, accuracy: 0.3, "300 Hz は変わらない")
        XCTAssertTrue(y.allSatisfy { $0.isFinite })
    }

    /// 歯擦音の帯域をほとんど含まない信号は、ほぼ変わらない。しきい値より小さい歯擦音も触らない。
    func testDeEsserLeavesNonSibilantAndQuietSignalsAlone() {
        let voice = add(sine(300, amp: 0.2), sine(1200, amp: 0.2))
        let y = deEss(voice, AudioFx.DeEsser(threshold: -30, reduction: 12))
        let diff = zip(voice, y).map { Double($0 - $1) }
        XCTAssertLessThan((diff.reduce(0) { $0 + $1 * $1 } / Double(diff.count)).squareRoot(), 1e-3)
        for f in [300.0, 1200] { XCTAssertEqual(dB(amplitude(y, at: f) / amplitude(voice, at: f)), 0, accuracy: 0.05) }
        // しきい値(−30 dB)より小さい 7 kHz(−46 dB 相当)はそのまま
        let quiet = sine(7000, amp: 0.005)
        XCTAssertEqual(deEss(quiet, AudioFx.DeEsser(threshold: -30, reduction: 12)), quiet)
        // 低減量 0 は効かない扱い(プロセッサを作らない)
        XCTAssertFalse(AudioFx.DeEsser(reduction: 0).isActive)
        XCTAssertFalse(AudioFx.DeEsser(enabled: false).isActive)
    }

    func testDeEsserThresholdAndReductionControlTheAmount() {
        let x = sine(7000, amp: 0.3)
        func drop(_ d: AudioFx.DeEsser) -> Double { dB(amplitude(deEss(x, d), at: 7000) / amplitude(x, at: 7000)) }
        XCTAssertLessThan(drop(.init(threshold: -30, reduction: 18)), drop(.init(threshold: -30, reduction: 6)) - 5)    // 低減量が大きいほど下がる
        XCTAssertLessThan(drop(.init(threshold: -20, reduction: 18)), -5)
        XCTAssertGreaterThan(drop(.init(threshold: -10, reduction: 18)), -1)    // 帯域のレベル(約 −10.5 dB)がしきい値以下ならほぼ触らない
    }

    func testDeEsserIsDeterministicAndStereoLinked() {
        let x = add(sine(300, amp: 0.2), sine(7000, amp: 0.3))
        XCTAssertEqual(deEss(x, .init()), deEss(x, .init()))
    }

    /// 第3波修正 項目3: 片側だけ歯擦音があっても、反対側も同じ低減を受ける(包絡は左右の大きい方で共有)。
    func testDeEsserLinksChannelsWhenOnlyOneSideIsSibilant() {
        let d = AudioFx.DeEsser()
        let loud = sine(7000, amp: 0.5), quiet = sine(7000, amp: 0.005)
        // 反対側(R)だけで処理したときの低減(しきい値未満なので変わらないはず)
        let alone = deEss(quiet, d)
        XCTAssertEqual(amplitude(alone, at: 7000), amplitude(quiet, at: 7000), accuracy: amplitude(quiet, at: 7000) * 0.02)
        let p = DeEsserProcessor(d, sr: sr)
        var l = loud, r = quiet
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in p.process(lp.baseAddress!, rp.baseAddress!, lp.count) } }
        let ratioL = amplitude(l, at: 7000) / amplitude(loud, at: 7000)
        let ratioR = amplitude(r, at: 7000) / amplitude(quiet, at: 7000)
        XCTAssertLessThan(ratioL, 0.8)
        XCTAssertLessThan(ratioR, 0.8, "L の歯擦音で R も同じだけ下がる")
        XCTAssertEqual(ratioR, ratioL, accuracy: 0.05)
    }

    /// 新しいキーが無い拡張エフェクト JSON は従来どおり(deEsser は無し・書かない)。入れると往復し、再生用の鍵が変わる。
    func testDeEsserStorageIsBackwardCompatible() throws {
        let old: AudioFx.Extended = try decode(#"{"equalizer":{"g250":3},"echo":{"time":0.4}}"#)
        XCTAssertNil(old.deEsser)
        XCTAssertEqual(try encoded(old), #"{"echo":{"time":0.4},"equalizer":{"g250":3}}"#)
        let fx: AudioFx.Extended = try decode(#"{"deEsser":{"threshold":-35,"reduction":10}}"#)
        XCTAssertEqual(fx.deEsser?.thresholdDb, -35); XCTAssertEqual(fx.deEsser?.reductionDb, 10)
        XCTAssertTrue(fx.isActive)
        XCTAssertEqual(try decode(try encoded(fx)) as AudioFx.Extended, fx)
        // 読めない値は捨てずに書き戻す
        let odd: AudioFx.Extended = try decode(#"{"deEsser":"future"}"#)
        XCTAssertNil(odd.deEsser); XCTAssertEqual(odd.extra["deEsser"], .string("future"))
        XCTAssertNotEqual(AudioFx(extended: fx).cacheToken, AudioFx(extended: AudioFx.Extended(deEsser: .init(threshold: -20, reduction: 10))).cacheToken)
        XCTAssertEqual(AudioFx(extended: AudioFx.Extended(deEsser: .init(enabled: false))).cacheToken, "")
    }

    func testDeEsserEditing() {
        var c = clip()
        XCTAssertTrue(AudioFxEditing.setDeEsserEnabled(&c, true))
        XCTAssertTrue(AudioFxEditing.setDeEsser(&c, .threshold, -40))
        XCTAssertTrue(AudioFxEditing.setDeEsser(&c, .reduction, 99))   // 24 に収める
        XCTAssertEqual(c.audioFx?.extended?.deEsser?.thresholdDb, -40)
        XCTAssertEqual(c.audioFx?.extended?.deEsser?.reductionDb, 24)
        XCTAssertTrue(AudioFxEditing.setDeEsserEnabled(&c, false))
        XCTAssertEqual(c.audioFx?.extended?.deEsser?.enabled, false)
        XCTAssertFalse(c.audioFx!.isActive)
    }

    /// 書き出し(ミキサー)の経路でも効く。7 kHz の強い音は下がり、無効なら従来と同じ。
    func testDeEsserWorksThroughMixdown() throws {
        let url = tmp.appendingPathComponent("s7k.wav")
        try AudioFixture.writeSine(url, sampleRate: 48000, channels: 2, frequency: 7000, segments: [(2, 0.3)])
        func mix(_ fx: AudioFx?, _ name: String) throws -> [Float] {
            var c = Clip(); c.type = .audio; c.src = url.path; c.duration = 2; c.srcDuration = 2; c.volume = 1; c.audioFx = fx
            var p = Project(); var t = Track(name: "L"); t.clips = [c]; p.tracks = [t]
            let out = tmp.appendingPathComponent(name)
            try AudioMixer.mixdown(project: p, assets: RenderAssets(), to: out)
            let f = try AVAudioFile(forReading: out)
            let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
            try f.read(into: buf)
            return Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength)))
        }
        let base = try mix(nil, "base.caf")
        let on = try mix(AudioFx(extended: AudioFx.Extended(deEsser: .init(threshold: -30, reduction: 12))), "on.caf")
        let off = try mix(AudioFx(extended: AudioFx.Extended(deEsser: .init(enabled: false))), "off.caf")
        XCTAssertLessThan(dB(amplitude(on, at: 7000) / amplitude(base, at: 7000)), -9)
        XCTAssertEqual(off, base)
    }
}
