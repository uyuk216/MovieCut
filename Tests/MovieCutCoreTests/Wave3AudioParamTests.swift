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
}
