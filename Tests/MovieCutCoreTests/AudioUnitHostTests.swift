import XCTest
import AVFoundation
@testable import MovieCutCore

/// AU ホスト(第7波 項目7)の到達範囲: 4 文字コード・保存形式(スロットが無ければ
/// 従来とバイト一致)・編集・スキャン(検出)・開く・パラメータ・状態の確認。
/// 実プラグインでの描画は未配線のため、ミックスはバイパス = 従来とバイト一致が仕様。
final class AudioUnitHostTests: XCTestCase {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("au-host-tests-\(UUID().uuidString)")
    override func setUpWithError() throws { try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    let delay = AUComponentIdentity(type: "aufx", subtype: "dely", manufacturer: "appl")
    let reverb = AUComponentIdentity(type: "aufx", subtype: "mrev", manufacturer: "appl")

    // MARK: 4 文字コード

    func testFourCharCodeRoundTrips() {
        XCTAssertEqual(AUFourCharCode.from("aufx"), 0x61756678)
        XCTAssertEqual(AUFourCharCode.from("dely"), 0x64656C79)
        XCTAssertEqual(AUFourCharCode.string(0x61756678), "aufx")
        XCTAssertEqual(AUFourCharCode.string(0x64656C79), "dely")
        XCTAssertTrue(AUFourCharCode.isValid("appl"))
    }

    func testFourCharCodeRejectsInvalid() {
        XCTAssertNil(AUFourCharCode.from("auf"), "3 文字は不正")
        XCTAssertNil(AUFourCharCode.from("aufxx"), "5 文字は不正")
        XCTAssertNil(AUFourCharCode.from(""), "空は不正")
        XCTAssertNil(AUFourCharCode.from("あうfx"), "非 ASCII は不正")
        XCTAssertNil(AUFourCharCode.from("au\tfx"), "制御文字は不正")
        // 印字できないバイトは "?" にして表示を壊さない
        XCTAssertEqual(AUFourCharCode.string(0x61006678), "a?fx")
    }

    // MARK: 識別子

    func testIdentityAudioEffectIDAndDescription() {
        XCTAssertEqual(delay.audioEffectID, "au.aufx.dely.appl")
        XCTAssertTrue(delay.isValid)
        let desc = delay.componentDescription
        XCTAssertNotNil(desc)
        XCTAssertEqual(desc?.componentType, 0x61756678)
        XCTAssertEqual(desc?.componentSubType, 0x64656C79)
        XCTAssertEqual(desc?.componentManufacturer, 0x6170706C)
        XCTAssertEqual(AUComponentIdentity.from(desc!), delay)
    }

    func testIdentityWithInvalidCodeCannotOpen() {
        let bad = AUComponentIdentity(type: "aufx", subtype: "toolong", manufacturer: "appl")
        XCTAssertFalse(bad.isValid)
        XCTAssertNil(bad.componentDescription)
        XCTAssertThrowsError(try AUUnitInstance.open(bad)) { error in
            XCTAssertEqual(error as? AUHostError, .componentNotFound(bad))
        }
    }

    // MARK: パラメータ記述(純粋ロジック)

    func testParameterDescriptorNormalizedRoundTrips() {
        let p = AUParameterDescriptor(id: 7, title: "Delay Time", units: "ms",
                                      minValue: 0, maxValue: 2000, defaultValue: 500)
        XCTAssertEqual(p.normalizedValue(for: 500), 0.25, accuracy: 1e-9)
        XCTAssertEqual(p.plainValue(forNormalized: 0.25), 500, accuracy: 1e-9)
        XCTAssertEqual(p.normalizedValue(for: -100), 0, "範囲外は 0 に丸める")
        XCTAssertEqual(p.normalizedValue(for: 9999), 1, "範囲外は 1 に丸める")
        XCTAssertEqual(p.plainValue(forNormalized: 2), 2000, "範囲外は最大値に丸める")
        XCTAssertEqual(p.clampedDefault, 0.25, accuracy: 1e-9)
        XCTAssertEqual(p.storageKey, "7")
    }

    func testParameterDescriptorDegenerateRange() {
        let p = AUParameterDescriptor(id: 1, title: "Broken", minValue: 5, maxValue: 5, defaultValue: 5)
        XCTAssertEqual(p.normalizedValue(for: 5), 0.5, "潰れた範囲は中央を返す")
        XCTAssertEqual(p.plainValue(forNormalized: 0.9), 5, "潰れた範囲は既定値を返す")
        XCTAssertEqual([p].auValidationIssues().count, 1, "潰れた範囲は問題として出る")
    }

    func testParameterDescriptorSpecSkipsReadOnlyAndBypass() {
        let normal = AUParameterDescriptor(id: 1, title: "Gain", minValue: 0, maxValue: 1, defaultValue: 0.5)
        XCTAssertNotNil(normal.effectParamSpec())
        XCTAssertEqual(normal.effectParamSpec()?.key, "1")
        let readOnly = AUParameterDescriptor(id: 2, title: "Meter", minValue: 0, maxValue: 1, defaultValue: 0, isReadOnly: true)
        XCTAssertNil(readOnly.effectParamSpec())
        let bypass = AUParameterDescriptor(id: 3, title: "Bypass", minValue: 0, maxValue: 1, defaultValue: 0, isBypass: true)
        XCTAssertNil(bypass.effectParamSpec())
    }

    /// BC4-07 回帰: minValue > maxValue の記述子で検証自体が落ちない(旧実装は
    /// ClosedRange の生成でトラップし、「範囲が潰れている」の報告に到達できなかった)。
    func testParameterDescriptorValidationHandlesInvertedRange() {
        let p = AUParameterDescriptor(id: 9, title: "Inverted", minValue: 10, maxValue: 0, defaultValue: 5)
        let issues = [p].auValidationIssues()
        XCTAssertEqual(issues.count, 1, "報告は「範囲が潰れている」の1件だけ: \(issues)")
        XCTAssertTrue(issues[0].contains("範囲が潰れている"))
    }

    /// BC4-07 回帰: 範囲端が有限でない記述子でも落ちず、潰れた範囲として報告される。
    func testParameterDescriptorValidationHandlesNonFiniteRange() {
        let p = AUParameterDescriptor(id: 10, title: "NaNRange", minValue: .nan, maxValue: 1, defaultValue: 0.5)
        let issues = [p].auValidationIssues()
        XCTAssertEqual(issues.count, 1, "報告は「範囲が潰れている」の1件だけ: \(issues)")
        XCTAssertTrue(issues[0].contains("範囲が潰れている"))
    }

    /// BC4-07: 正常な範囲で既定値が外れている場合は、従来どおり「既定値が範囲外」が出る。
    func testParameterDescriptorValidationStillFindsOutOfRangeDefault() {
        let p = AUParameterDescriptor(id: 11, title: "Out", minValue: 0, maxValue: 1, defaultValue: 2)
        let issues = [p].auValidationIssues()
        XCTAssertEqual(issues.count, 1)
        XCTAssertTrue(issues[0].contains("既定値が範囲外"))
    }

    func testParameterDescriptorValidationFindsDuplicates() {
        let a = AUParameterDescriptor(id: 1, title: "A", minValue: 0, maxValue: 1, defaultValue: 0.5)
        let b = AUParameterDescriptor(id: 1, title: "B", minValue: 0, maxValue: 1, defaultValue: 0.5)
        XCTAssertEqual([a, b].auValidationIssues().count, 1)
        XCTAssertTrue([a].auValidationIssues().isEmpty)
    }

    // MARK: スロットの保存形式

    func testAUSlotRoundTrips() throws {
        let slot = AudioFx.AUSlot(identity: delay, name: "Delay", params: ["0": 0.25, "1": 0.75])
        let fx = AudioFx(au: [slot])
        let back = try JSONDecoder().decode(AudioFx.self, from: JSONEncoder().encode(fx))
        XCTAssertEqual(back, fx)
        XCTAssertEqual(back.auSlots.first?.audioEffectID, "au.aufx.dely.appl")
        XCTAssertEqual(back.auSlots.first?.params?["0"], 0.25)
    }

    func testClipWithAUSlotRoundTrips() throws {
        var c = Clip(); c.type = .audio; c.src = "/tmp/a.wav"; c.duration = 2
        c.audioFx = AudioFx(au: [AudioFx.AUSlot(identity: delay, name: "Delay")])
        let back = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back.audioFx, c.audioFx)
    }

    func testEmptyAUIsNotWritten() throws {
        let data = try JSONEncoder().encode(AudioFx())
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\"au\""), "スロットが無ければ au キーは書かない")
        let decoded = try JSONDecoder().decode(AudioFx.self, from: data)
        XCTAssertNil(decoded.au)
        XCTAssertTrue(decoded.isEmpty)
    }

    func testBrokenAUTypeIsRetainedInExtra() throws {
        // 無効な既存プロジェクト(au が壊れた型)でも落ちず、値は extra に残る
        let broken = try JSONDecoder().decode(AudioFx.self, from: Data(#"{"au":42}"#.utf8))
        XCTAssertNil(broken.au)
        XCTAssertEqual(broken.extra["au"], .number(42))
    }

    func testAUSlotFiltersNonFiniteParams() {
        let slot = AudioFx.AUSlot(identity: delay, params: ["0": 0.5, "1": .nan, "2": .infinity])
        XCTAssertEqual(slot.params, ["0": 0.5], "有限でない値は保存時に落とす")
    }

    func testAUSlotStateData() {
        let data = Data([1, 2, 3, 4])
        let slot = AudioFx.AUSlot(identity: delay, state: data.base64EncodedString())
        XCTAssertEqual(slot.stateData, data)
        let broken = AudioFx.AUSlot(identity: delay, state: "not-base64!!")
        XCTAssertNil(broken.stateData, "壊れた Base64 は nil になるだけで保持はする")
        XCTAssertEqual(broken.state, "not-base64!!")
    }

    func testAUCacheToken() {
        let a = AudioFx(au: [AudioFx.AUSlot(identity: delay, params: ["0": 0.25])])
        let b = AudioFx(au: [AudioFx.AUSlot(identity: delay, params: ["0": 0.25])])
        XCTAssertEqual(a.auCacheToken, b.auCacheToken, "同じ指定は同じ鍵")
        let c = AudioFx(au: [AudioFx.AUSlot(identity: delay, params: ["0": 0.5])])
        XCTAssertNotEqual(a.auCacheToken, c.auCacheToken, "パラメータが違えば鍵も違う")
        let disabled = AudioFx(au: [AudioFx.AUSlot(identity: delay, enabled: false, params: ["0": 0.25])])
        XCTAssertEqual(disabled.auCacheToken, "", "無効なスロットだけなら鍵は空")
        XCTAssertEqual(AudioFx().auCacheToken, "")
    }

    // MARK: 編集

    func audioClip() -> Clip { var c = Clip(); c.type = .audio; c.src = "/tmp/a.wav"; c.duration = 2; return c }

    func testAUEditingAddRemoveToggle() {
        var c = audioClip()
        XCTAssertTrue(AudioFxEditing.addAUSlot(&c, identity: delay, name: "Delay"))
        XCTAssertFalse(AudioFxEditing.addAUSlot(&c, identity: delay), "同じプラグインは重ねない")
        XCTAssertFalse(AudioFxEditing.addAUSlot(&c, identity: AUComponentIdentity(type: "aufx", subtype: "toolong", manufacturer: "appl")), "無効な識別子は入れない")
        XCTAssertEqual(c.audioFx?.auSlots.count, 1)
        XCTAssertTrue(AudioFxEditing.setAUSlotEnabled(&c, at: 0, enabled: false))
        XCTAssertFalse(AudioFxEditing.setAUSlotEnabled(&c, at: 0, enabled: false), "同じ状態は変化なし")
        XCTAssertFalse(AudioFxEditing.setAUSlotEnabled(&c, at: 5, enabled: true), "範囲外は変化なし")
        XCTAssertTrue(AudioFxEditing.removeAUSlot(&c, at: 0))
        XCTAssertNil(c.audioFx, "全部外れたら audioFx ごと無くなる")
        XCTAssertFalse(AudioFxEditing.removeAUSlot(&c, at: 0))
        // 音声を受けられないクリップ(文字)には付けない
        var t = Clip(); t.type = .text; t.duration = 1
        XCTAssertFalse(AudioFxEditing.addAUSlot(&t, identity: delay))
        XCTAssertNil(t.audioFx)
    }

    func testAUEditingParamsAndState() {
        var c = audioClip()
        XCTAssertTrue(AudioFxEditing.addAUSlot(&c, identity: delay, name: "Delay"))
        XCTAssertTrue(AudioFxEditing.setAUSlotParam(&c, at: 0, key: "0", value: 0.25))
        XCTAssertFalse(AudioFxEditing.setAUSlotParam(&c, at: 0, key: "0", value: 0.25), "同じ値は変化なし")
        XCTAssertTrue(AudioFxEditing.setAUSlotParam(&c, at: 0, key: "0", value: 2), "2 は 1 に丸めて入る")
        XCTAssertEqual(c.audioFx?.auSlots.first?.params?["0"], 1)
        XCTAssertFalse(AudioFxEditing.setAUSlotParam(&c, at: 0, key: "0", value: .nan), "有限でない値は受けない")
        XCTAssertFalse(AudioFxEditing.setAUSlotParam(&c, at: 0, key: "  ", value: 0.5), "空のキーは受けない")
        XCTAssertTrue(AudioFxEditing.removeAUSlotParam(&c, at: 0, key: "0"))
        XCTAssertNil(c.audioFx?.auSlots.first?.params, "控えが空になったら params ごと無くなる")
        XCTAssertFalse(AudioFxEditing.removeAUSlotParam(&c, at: 0, key: "0"))
        let data = Data([9, 8, 7])
        XCTAssertTrue(AudioFxEditing.setAUSlotState(&c, at: 0, stateData: data))
        XCTAssertEqual(c.audioFx?.auSlots.first?.stateData, data)
        XCTAssertFalse(AudioFxEditing.setAUSlotState(&c, at: 0, stateData: data), "同じ内容は変化なし")
        XCTAssertTrue(AudioFxEditing.setAUSlotState(&c, at: 0, stateData: nil))
        XCTAssertNil(c.audioFx?.auSlots.first?.state)
    }

    // MARK: スキャンとプロバイダ

    func testScannerReturnsValidIdentities() {
        let plugins = AUHostScanner.scanEffects()
        for p in plugins {
            XCTAssertTrue(p.identity.isValid, "スキャン結果の識別子はすべて有効な 4 文字コード")
            XCTAssertEqual(p.identity.type, "aufx", "エフェクト種別だけが返る")
            XCTAssertFalse(p.name.isEmpty)
        }
        // 同じ識別子が重複して返らない
        let ids = plugins.map { $0.identity.audioEffectID }
        XCTAssertEqual(ids.count, Set(ids).count)
    }

    func testProviderReturnsBypassForKnownPlugin() {
        let plugin = AUScannedPlugin(identity: delay, name: "Delay")
        // 描画配線の無い環境(availability: .renderNotWired)は従来どおりバイパス。配線のある環境の実処理は AUHostRenderTests
        let provider = AUEffectProvider(plugins: [plugin], availability: .renderNotWired)
        XCTAssertEqual(provider.audioEffectDescriptors.count, 1)
        XCTAssertEqual(provider.audioEffectDescriptors.first?.id, "au.aufx.dely.appl")
        XCTAssertTrue(provider.handlesAudioEffect("au.aufx.dely.appl"))
        // 担当するプラグインでも描画配線が無い間はバイパス(音は変わらない)
        let processor = provider.makeProcessor(effectID: "au.aufx.dely.appl", sampleRate: 48000, values: [:])
        XCTAssertNotNil(processor)
        XCTAssertTrue(processor is BypassAudioEffectProcessor)
        // 担当外は nil(呼び出し側はバイパスに落とす)
        XCTAssertNil(provider.makeProcessor(effectID: "au.aufx.xxxx.appl", sampleRate: 48000, values: [:]))
        XCTAssertNil(AUEffectProvider(plugins: []).makeProcessor(effectID: "au.aufx.dely.appl", sampleRate: 48000, values: [:]))
    }

    func testBypassProcessorDoesNotTouchBuffers() {
        let processor = BypassAudioEffectProcessor(effectID: "au.aufx.dely.appl", reason: AUHostAvailability.current.bypassReason)
        var left: [Float] = [0.1, -0.2, 0.3]
        var right: [Float] = [-0.1, 0.2, -0.3]
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                processor.process(left: l.baseAddress!, right: r.baseAddress!, frames: 3)
            }
        }
        XCTAssertEqual(left, [0.1, -0.2, 0.3])
        XCTAssertEqual(right, [-0.1, 0.2, -0.3])
        XCTAssertEqual(processor.processedFrames, 3)
    }

    // MARK: 実 AU を開く(この Mac にエフェクト AU がある場合のみ)

    func testOpenFirstScannedEffectAU() throws {
        let plugins = AUHostScanner.scanEffects()
        guard let first = plugins.first else {
            throw XCTSkip("この Mac にエフェクト AU が無いため開く確認をしない")
        }
        let instance = try AUUnitInstance.open(first.identity)
        // パラメータ一覧が読め、状態の保存→復元が通る
        let params = try instance.parameterList
        XCTAssertTrue(params.auValidationIssues().isEmpty, "取得した一覧に問題が無いこと")
        for p in params {
            let value = try instance.parameterValue(id: p.id)
            XCTAssertTrue(value.isFinite, "パラメータ \(p.id) の値が有限")
        }
        let state = try instance.saveState()
        XCTAssertFalse(state.isEmpty)
        try instance.restoreState(state)
    }

    func testOpenMissingComponentThrowsNotFound() {
        let missing = AUComponentIdentity(type: "aufx", subtype: "zzzz", manufacturer: "zzzz")
        XCTAssertThrowsError(try AUUnitInstance.open(missing)) { error in
            XCTAssertEqual(error as? AUHostError, .componentNotFound(missing))
        }
    }

    // MARK: ミックス経由のバイト一致(音が変わらないことの保証)

    /// 第7波 配線の前は「AU を指定しても音は従来とバイト一致(バイパス)」だった。配線後は、開ける AU は実処理して音が変わり、
    /// 開けない AU(未導入)と無効のスロットは従来どおりバイト一致(バイパス)。
    func testMixdownWithAUSlotIsByteIdentical() throws {
        let srcURL = tmp.appendingPathComponent("tone.wav")
        try AudioFixture.writeSine(srcURL, sampleRate: 48000, channels: 2, frequency: 440, segments: [(2, 0.3)])
        func clip(_ fx: AudioFx?) -> Clip {
            var c = Clip(); c.type = .audio; c.src = srcURL.path; c.start = 0; c.duration = 2; c.srcDuration = 2; c.volume = 1
            c.audioFx = fx
            return c
        }
        func mix(_ c: Clip, _ name: String) throws -> (l: [Float], r: [Float]) {
            var p = Project(); var t = Track(name: "L"); t.clips = [c]; p.tracks = [t]
            let url = tmp.appendingPathComponent(name)
            try AudioMixer.mixdown(project: p, assets: RenderAssets(), to: url)
            let f = try AVAudioFile(forReading: url)
            let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
            try f.read(into: buf)
            let n = Int(buf.frameLength)
            return (Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: n)),
                    Array(UnsafeBufferPointer(start: buf.floatChannelData![1], count: n)))
        }
        let dry = try mix(clip(nil), "dry.caf")
        let withSlot = try mix(clip(AudioFx(au: [AudioFx.AUSlot(identity: delay, name: "Delay")])), "slot.caf")
        if (try? AUUnitInstance.open(delay)) != nil {
            XCTAssertNotEqual(withSlot.l, dry.l, "実在の AU(有効)は音を処理する(配線後)")
        }
        let missing = AUComponentIdentity(type: "aufx", subtype: "zzzz", manufacturer: "zzzz")
        let missingSlot = try mix(clip(AudioFx(au: [AudioFx.AUSlot(identity: missing, name: "None")])), "missing.caf")
        XCTAssertEqual(missingSlot.l, dry.l, "開けない AU(未導入)は従来とバイト一致(バイパス)")
        XCTAssertEqual(missingSlot.r, dry.r)
        let disabled = try mix(clip(AudioFx(au: [AudioFx.AUSlot(identity: delay, enabled: false)])), "off.caf")
        XCTAssertEqual(disabled.l, dry.l, "AU スロット(無効)でも従来とバイト一致")
    }
}
