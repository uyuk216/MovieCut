import XCTest
@testable import MovieCutCore

/// ミキサーのバス／サブミックス(第7波 項目2の仮コード。統括作成・Claude 精査待ち)。
/// 棚卸し: バス／サブミックス／センドは無かった(TrackMixer はレイヤー単位の音量・パンのみ)。
final class MixerBusTests: XCTestCase {
    private func projectWithBus() -> (Project, Track) {
        var p = Project()
        p.mixerBuses = [MixerBus(id: "bus1", name: "BGMまとめ", gain: 0.5, pan: -1)]
        p.tracks[0].outputBusId = "bus1"
        return (p, p.tracks[0])
    }

    func testEffectiveGainsMultiplyBusGainAndPan() {
        let (p, t) = projectWithBus()
        // レイヤーのゲイン 1・中央に、バスの音量 0.5・左いっぱいを掛ける。
        // AudioPan は等パワーで端は +3dB(√2倍)なので、左は 0.5×√2
        let got = MixerRouting.effectiveGains(.identity, for: t, in: p)
        XCTAssertEqual(got.l, 0.70710678, accuracy: 1e-6)
        XCTAssertEqual(got.r, 0, accuracy: 1e-6)
        // バスの設定が標準なら何も変わらない
        var p2 = Project()
        p2.mixerBuses = [MixerBus(id: "b", name: "素通り")]
        p2.tracks[0].outputBusId = "b"
        XCTAssertEqual(MixerRouting.effectiveGains(.identity, for: p2.tracks[0], in: p2), .identity)
    }

    /// BC4-06 回帰: VST3 のみ有効なトラックFXでもルーティング対象になる(AU と同じ扱い)。
    /// 旧実装は needsRouting が AU スロットしか見ておらず、VST3 のみのレイヤーは
    /// ミックス段の VST3 分岐に到達できず、効果が一切かからなかった。
    func testVST3OnlyTrackFxNeedsRouting() {
        var p = Project()
        XCTAssertFalse(MixerRouting.needsRouting(p.tracks[0], in: p), "素のレイヤーは対象外")
        p.tracks[0].trackFx = AudioFx(vst3: [AudioFx.VST3Slot(bundleID: "com.example.fakegain", name: "FakeGain")])
        XCTAssertTrue(MixerRouting.needsRouting(p.tracks[0], in: p), "VST3 のみでも対象になる")
        // 無効化したスロットだけなら対象外(AU と同じ規則)
        p.tracks[0].trackFx = AudioFx(vst3: [AudioFx.VST3Slot(bundleID: "com.example.fakegain", name: "FakeGain", enabled: false)])
        XCTAssertFalse(MixerRouting.needsRouting(p.tracks[0], in: p), "無効な VST3 だけなら対象外")
    }

    /// BC4-06 回帰: 再生キャッシュ鍵に VST3 の材料が入り、パラメータを変えると鍵が変わる。
    /// 旧実装は cacheToken に vst3CacheToken が無く、VST3 の設定を変えても古い音が使い回された。
    func testCacheTokenIncludesVST3Material() {
        var p = Project()
        XCTAssertEqual(MixerRouting.cacheToken(in: p), "", "何も無ければ空(既存の鍵を変えない)")
        p.tracks[0].trackFx = AudioFx(vst3: [AudioFx.VST3Slot(bundleID: "com.example.fakegain", name: "FakeGain", params: ["0": 0.5])])
        let token1 = MixerRouting.cacheToken(in: p)
        XCTAssertTrue(token1.contains("vst3="), "VST3 の材料が入る: \(token1)")
        XCTAssertTrue(token1.contains("com.example.fakegain"), "バンドル ID が入る: \(token1)")
        p.tracks[0].trackFx = AudioFx(vst3: [AudioFx.VST3Slot(bundleID: "com.example.fakegain", name: "FakeGain", params: ["0": 0.75])])
        let token2 = MixerRouting.cacheToken(in: p)
        XCTAssertNotEqual(token1, token2, "パラメータを変えると鍵が変わる")
    }

    /// BC4-09 回帰: 型違いの id／busId(数値など)が退避されずに消え、保存で別物にならないこと。
    /// 旧実装は MixerBus.id が数値だと初期値の newId() に化け、往復でバス参照が壊れた。
    func testTypeMismatchedBusIdIsPreservedVerbatim() throws {
        let bus = try JSONDecoder().decode(MixerBus.self, from: Data(#"{"id": 123, "name": "Drums", "gain": 1.5}"#.utf8))
        let out = try JSONEncoder().encode(bus)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: out) as? [String: Any])
        XCTAssertEqual((obj["id"] as? NSNumber)?.intValue, 123, "数値の id がそのまま書き戻される: \(obj)")
        XCTAssertEqual(obj["name"] as? String, "Drums")
        XCTAssertEqual((obj["gain"] as? NSNumber)?.doubleValue, 1.5)
        // 文字列の id は従来どおり往復する
        let normal = try JSONDecoder().decode(MixerBus.self, from: Data(#"{"id": "bus1", "name": "x"}"#.utf8))
        XCTAssertEqual(normal.id, "bus1")
        let out2 = try JSONEncoder().encode(normal)
        let obj2 = try XCTUnwrap(JSONSerialization.jsonObject(with: out2) as? [String: Any])
        XCTAssertEqual(obj2["id"] as? String, "bus1")
        // BusSend.busId も同じ作法
        let send = try JSONDecoder().decode(BusSend.self, from: Data(#"{"busId": 42, "level": 0.5}"#.utf8))
        let out3 = try JSONEncoder().encode(send)
        let obj3 = try XCTUnwrap(JSONSerialization.jsonObject(with: out3) as? [String: Any])
        XCTAssertEqual((obj3["busId"] as? NSNumber)?.intValue, 42, "数値の busId がそのまま書き戻される: \(obj3)")
    }

    func testUnknownOutputBusFallsBackToMaster() {
        var p = Project()
        p.tracks[0].outputBusId = "no-such-bus"
        XCTAssertNil(MixerRouting.outputBus(for: p.tracks[0], in: p))
        XCTAssertEqual(MixerRouting.effectiveGains(.identity, for: p.tracks[0], in: p), .identity)
        // 未設定もマスター直行
        var p2 = Project()
        XCTAssertNil(MixerRouting.outputBus(for: p2.tracks[0], in: p2))
        XCTAssertEqual(MixerRouting.effectiveGains(TrackMixGains(l: 0.25, r: 0.75), for: p2.tracks[0], in: p2), TrackMixGains(l: 0.25, r: 0.75))
    }

    func testDuplicateBusIdFirstWins() {
        var p = Project()
        p.mixerBuses = [
            MixerBus(id: "dup", name: "先", gain: 0.5),
            MixerBus(id: "dup", name: "後", gain: 0.25),
        ]
        XCTAssertEqual(MixerRouting.bus(id: "dup", in: p)?.name, "先")
        XCTAssertTrue(MixerRouting.problems(in: p).contains { $0.contains("重複") })
    }

    func testResolvedSendsDropUnknownAndClamp() {
        var p = Project()
        p.mixerBuses = [MixerBus(id: "verb", name: "リバーブ送り")]
        p.tracks[0].busSends = [
            BusSend(busId: "verb", level: 3, preFader: true), // 3 は 2 に丸める
            BusSend(busId: "ghost"), // 未知のバスは落とす
            BusSend(busId: ""), // 空も落とす
        ]
        let sends = MixerRouting.resolvedSends(for: p.tracks[0], in: p)
        XCTAssertEqual(sends.count, 1)
        XCTAssertEqual(sends[0].bus.id, "verb")
        XCTAssertEqual(sends[0].level, 2, accuracy: 1e-9)
        XCTAssertTrue(sends[0].preFader)
        // 未設定の量は 1、未設定はポストフェーダー
        var p2 = Project()
        p2.mixerBuses = [MixerBus(id: "v", name: "送り")]
        p2.tracks[0].busSends = [BusSend(busId: "v")]
        XCTAssertEqual(MixerRouting.resolvedSends(for: p2.tracks[0], in: p2)[0].level, 1, accuracy: 1e-9)
        XCTAssertFalse(MixerRouting.resolvedSends(for: p2.tracks[0], in: p2)[0].preFader)
    }

    func testProjectRoundTripKeepsBusesAndAssignment() throws {
        var p = Project()
        p.mixerBuses = [
            MixerBus(id: "bus1", name: "BGMまとめ", gain: 0.5, pan: -1),
            MixerBus(id: "bus2", name: "声まとめ"),
        ]
        p.tracks[0].outputBusId = "bus1"
        p.tracks[0].busSends = [BusSend(busId: "bus2", level: 0.75)]
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let once = try enc.encode(p)
        let back = try JSONDecoder().decode(Project.self, from: once)
        XCTAssertEqual(back.mixerBuses, p.mixerBuses)
        XCTAssertEqual(back.tracks[0].outputBusId, "bus1")
        XCTAssertEqual(back.tracks[0].busSends, [BusSend(busId: "bus2", level: 0.75)])
        // 書き直してもバイト一致(往復で値が変わらない)
        XCTAssertEqual(once, try enc.encode(back))
        // 問題は無い
        XCTAssertTrue(MixerRouting.problems(in: back).isEmpty)
    }

    func testOldJsonWithoutBusKeysDecodesWithDefaults() throws {
        let json = #"{"formatVersion":2,"tracks":[{"id":"t1","name":"L1","clips":[]}]}"#
        let p = try JSONDecoder().decode(Project.self, from: Data(json.utf8))
        XCTAssertTrue(p.mixerBuses.isEmpty)
        XCTAssertNil(p.tracks[0].outputBusId)
        XCTAssertTrue(p.tracks[0].busSends.isEmpty)
        // バス無しのプロジェクトは mixerBuses を書かない
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        XCTAssertFalse(String(decoding: try enc.encode(p), as: UTF8.self).contains("mixerBuses"))
        XCTAssertFalse(String(decoding: try enc.encode(p), as: UTF8.self).contains("outputBus"))
    }

    func testTypeMismatchedOutputBusIsSalvaged() throws {
        // outputBus の型違い(数値)は捨てずに退避し、書き戻す
        let json = #"{"formatVersion":2,"tracks":[{"id":"t1","name":"L1","outputBus":123,"clips":[]}]}"#
        let p = try JSONDecoder().decode(Project.self, from: Data(json.utf8))
        XCTAssertNil(p.tracks[0].outputBusId)
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let text = String(decoding: try enc.encode(p), as: UTF8.self)
        XCTAssertTrue(text.contains("\"outputBus\":123"), text)
    }

    func testProblemsReportUnknownRefs() {
        var p = Project()
        p.tracks[0].outputBusId = "ghost-out"
        p.tracks[0].busSends = [BusSend(busId: "ghost-send")]
        let problems = MixerRouting.problems(in: p)
        XCTAssertEqual(problems.count, 2)
        XCTAssertTrue(problems.contains { $0.contains("ghost-out") })
        XCTAssertTrue(problems.contains { $0.contains("ghost-send") })
    }
}
