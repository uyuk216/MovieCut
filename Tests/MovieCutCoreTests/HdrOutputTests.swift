import XCTest
@testable import MovieCutCore

/// HDR 出力(第7波 項目8、書き出しのみの部分実装)の確認。転送関数の既知の値・
/// 往復・設定の保存形式を固定する。描画・合成の HDR 化と実書き出し経路は未配線。
final class HdrOutputTests: XCTestCase {

    // MARK: PQ (ST 2084)

    func testPQKnownValues() {
        XCTAssertEqual(HdrTransfer.pqEOTF(0), 0, accuracy: 1e-9)
        XCTAssertEqual(HdrTransfer.pqEOTF(1), 10000, accuracy: 1e-6)
        // 既知の値: 信号 0.5 → 約 92.6 nits、信号 0.75 → 約 984.5 nits
        XCTAssertEqual(HdrTransfer.pqEOTF(0.5), 92.6, accuracy: 1)
        XCTAssertEqual(HdrTransfer.pqEOTF(0.75), 984.5, accuracy: 5)
        // 既知の値: 100 nits(SDR の白) → 信号 約 0.508
        XCTAssertEqual(HdrTransfer.pqOETF(100), 0.508, accuracy: 0.002)
        // PQ の OETF(0) は 0 ではなく約 7.3e-07(ST 2084 の式どおり。EOTF はこれ以下を 0 にする)
        XCTAssertEqual(HdrTransfer.pqOETF(0), 7.3096e-07, accuracy: 1e-9)
        XCTAssertEqual(HdrTransfer.pqOETF(10000), 1, accuracy: 1e-9)
    }

    func testPQRroundTrips() {
        for y in [1.0, 10, 100, 1000, 4000, 10000] {
            let back = HdrTransfer.pqEOTF(HdrTransfer.pqOETF(y))
            XCTAssertEqual(back, y, accuracy: y * 0.001 + 0.01, "PQ の往復: \(y) nits")
        }
        for e in [0.0, 0.1, 0.25, 0.5, 0.75, 1.0] {
            let back = HdrTransfer.pqOETF(HdrTransfer.pqEOTF(e))
            if e == 0 {
                XCTAssertTrue(back < 1e-6, "PQ の往復: 信号 0 は黒点(約 7.3e-07)に戻る")
            } else {
                XCTAssertEqual(back, e, accuracy: 1e-9, "PQ の往復: 信号 \(e)")
            }
        }
        XCTAssertEqual(HdrTransfer.pqEOTF(-1), 0, "範囲外は 0 に丸める")
        XCTAssertEqual(HdrTransfer.pqEOTF(2), 10000, "範囲外は最大に丸める")
        XCTAssertEqual(HdrTransfer.pqEOTF(.nan), 0, "有限でない値は 0")
    }

    // MARK: HLG (ARIB STD-B67)

    func testHLGKnownValues() {
        // 既知の値: 1000 nits(公称ピーク) → 信号 1.0、100 nits → 約 0.544
        XCTAssertEqual(HdrTransfer.hlgOETF(1000), 1.0, accuracy: 0.001)
        XCTAssertEqual(HdrTransfer.hlgOETF(100), 0.544, accuracy: 0.002)
        // 折れ点: シーン光 1/12(83.33 nits)で信号 0.5。両方の式が 0.5 でつながる
        XCTAssertEqual(HdrTransfer.hlgOETF(1000.0 / 12.0), 0.5, accuracy: 1e-9)
        XCTAssertEqual(HdrTransfer.hlgInverseOETF(0.5), 1000.0 / 12.0, accuracy: 0.01)
        XCTAssertEqual(HdrTransfer.hlgOETF(0), 0, accuracy: 1e-9)
        XCTAssertEqual(HdrTransfer.hlgInverseOETF(1.0), 1000, accuracy: 1)
    }

    func testHLGRoundTrips() {
        for y in [1.0, 10, 83.333, 100, 265, 1000] {
            let back = HdrTransfer.hlgInverseOETF(HdrTransfer.hlgOETF(y))
            XCTAssertEqual(back, y, accuracy: y * 0.001 + 0.01, "HLG の往復: \(y) nits")
        }
        for e in [0.0, 0.1, 0.5, 0.75, 1.0] {
            let back = HdrTransfer.hlgOETF(HdrTransfer.hlgInverseOETF(e))
            XCTAssertEqual(back, e, accuracy: 1e-6, "HLG の往復: 信号 \(e)")
        }
        // 公称ピークが違うときも往復する
        for y in [100.0, 4000] {
            let back = HdrTransfer.hlgInverseOETF(HdrTransfer.hlgOETF(y, peakNits: 4000), peakNits: 4000)
            XCTAssertEqual(back, y, accuracy: y * 0.001 + 0.01)
        }
    }

    // MARK: SDR

    func testSDRKnownValues() {
        XCTAssertEqual(HdrTransfer.sdrEOTF(1), 100, accuracy: 1e-9, "SDR の白は 100 nits")
        XCTAssertEqual(HdrTransfer.sdrEOTF(0), 0, accuracy: 1e-9)
        XCTAssertEqual(HdrTransfer.sdrOETF(100), 1, accuracy: 1e-9)
        XCTAssertEqual(HdrTransfer.sdrOETF(0), 0, accuracy: 1e-9)
        for v in [0.0, 0.25, 0.5, 0.75, 1.0] {
            XCTAssertEqual(HdrTransfer.sdrOETF(HdrTransfer.sdrEOTF(v)), v, accuracy: 1e-9)
        }
    }

    // MARK: SDR → HDR の信号変換

    func testSdrSignalToHdrSignal() {
        // SDR の白(100 nits)は PQ で約 0.508、HLG で約 0.544
        XCTAssertEqual(HdrTransfer.sdrSignalToHdrSignal(1.0, transfer: .pq), 0.508, accuracy: 0.002)
        XCTAssertEqual(HdrTransfer.sdrSignalToHdrSignal(1.0, transfer: .hlg), 0.544, accuracy: 0.002)
        XCTAssertTrue(HdrTransfer.sdrSignalToHdrSignal(0.0, transfer: .pq) < 1e-6, "SDR の黒は PQ でもほぼ黒(PQ の黒点は約 7.3e-07)")
        XCTAssertEqual(HdrTransfer.sdrSignalToHdrSignal(0.0, transfer: .hlg), 0, accuracy: 1e-9)
        XCTAssertEqual(HdrTransfer.sdrSignalToHdrSignal(0.5, transfer: .sdr), 0.5, accuracy: 1e-9, "SDR へはそのまま")
        // 中間値も単調に増える
        let mid = HdrTransfer.sdrSignalToHdrSignal(0.5, transfer: .pq)
        XCTAssertTrue(mid > 0 && mid < 0.508, "SDR の中間は PQ の白より暗い")
    }

    func testEncodeDecodeLuminanceRoundTrips() {
        // SDR のピークは 100 nits なので、1000 nits は SDR の往復に入れない(クリップが仕様)
        let luminances: [(HdrTransferFunction, [Double])] = [
            (.sdr, [1.0, 10, 100]),
            (.hlg, [1.0, 10, 100, 1000]),
            (.pq, [1.0, 10, 100, 1000]),
        ]
        for (transfer, values) in luminances {
            for y in values {
                let back = HdrTransfer.decodeSignal(HdrTransfer.encodeLuminance(y, transfer: transfer), transfer: transfer)
                XCTAssertEqual(back, y, accuracy: y * 0.001 + 0.01, "\(transfer) の往復: \(y) nits")
            }
        }
        // SDR は 100 nits を超えると白にクリップする(仕様)
        XCTAssertEqual(HdrTransfer.encodeLuminance(1000, transfer: .sdr), 1.0, accuracy: 1e-9)
        XCTAssertEqual(HdrTransfer.decodeSignal(1.0, transfer: .sdr), 100, accuracy: 1e-9)
    }

    // MARK: 設定の保存形式

    func testHdrOutputSettingsRoundTrips() throws {
        let settings = HdrOutputSettings(transfer: .pq, peakNits: 1000, maxCLL: 800, maxFALL: 200,
                                         masteringDisplay: .bt2020)
        let back = try JSONDecoder().decode(HdrOutputSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(back, settings)
        XCTAssertTrue(back.isHdr)
        XCTAssertEqual(back.masteringDisplayOrDefault, .bt2020)
    }

    func testHdrOutputSettingsDefaultIsNotWritten() throws {
        let data = try JSONEncoder().encode(Project())
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("hdrOutput"), "既定(SDR)は hdrOutput を書かない")
        var p = Project()
        p.hdrOutput = HdrOutputSettings(transfer: .pq, peakNits: 1000)
        let back = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(back.hdrOutput, p.hdrOutput)
        XCTAssertTrue(back.hdrOutput.isHdr)
    }

    func testHdrOutputSettingsProblems() {
        XCTAssertTrue(HdrOutputSettings().problems().isEmpty, "SDR の既定は問題なし")
        let ok = HdrOutputSettings(transfer: .pq, peakNits: 1000, maxCLL: 800, maxFALL: 200)
        XCTAssertTrue(ok.problems().isEmpty)
        XCTAssertFalse(HdrOutputSettings(transfer: .pq, peakNits: 50).problems().isEmpty, "ピーク 50 nits は範囲外")
        XCTAssertFalse(HdrOutputSettings(transfer: .pq, peakNits: 1000, maxCLL: 2000).problems().isEmpty, "MaxCLL がピーク超え")
        XCTAssertFalse(HdrOutputSettings(transfer: .pq, peakNits: 1000, maxCLL: 200, maxFALL: 300).problems().isEmpty, "MaxFALL が MaxCLL 超え")
        let badDisplay = HdrMasteringDisplay(red: HdrMasteringDisplay.bt2020.red, green: HdrMasteringDisplay.bt2020.green, blue: HdrMasteringDisplay.bt2020.blue,
                                             white: HdrMasteringDisplay.bt2020.white, maxLuminance: 100, minLuminance: 1000)
        XCTAssertFalse(HdrOutputSettings(transfer: .hlg, masteringDisplay: badDisplay).problems().isEmpty, "最小輝度が最大輝度以上")
    }

    func testHdrOutputSettingsPeakClamping() {
        XCTAssertEqual(HdrOutputSettings(transfer: .pq, peakNits: 50).peakNitsOrDefault, 100)
        XCTAssertEqual(HdrOutputSettings(transfer: .pq, peakNits: 20000).peakNitsOrDefault, 10000)
        XCTAssertEqual(HdrOutputSettings(transfer: .pq, peakNits: .nan).peakNitsOrDefault, 1000)
        XCTAssertTrue(HdrOutputSettings(transfer: .pq, peakNits: 4000).isDefault == false)
        XCTAssertTrue(HdrOutputSettings().isDefault)
    }

    func testBrokenHdrOutputIsRetainedInExtra() throws {
        // 無効な既存プロジェクト(hdrOutput が壊れた型)でも落ちず、値は extra に残る
        let broken = try JSONDecoder().decode(Project.self, from: Data(#"{"formatVersion":2,"hdrOutput":42}"#.utf8))
        XCTAssertTrue(broken.hdrOutput.isDefault)
        XCTAssertEqual(broken.extra["hdrOutput"], .number(42))
    }

    func testMasteringDisplayDefaults() {
        let d = HdrMasteringDisplay.bt2020
        XCTAssertTrue(d.problems().isEmpty)
        XCTAssertEqual(d.red, HdrChromaticity(x: 0.708, y: 0.292))
        XCTAssertEqual(d.white, HdrChromaticity(x: 0.3127, y: 0.3290))
        XCTAssertFalse(HdrChromaticity(x: 1.5, y: 0.5).isValid, "色度は 0...1")
        XCTAssertFalse(HdrChromaticity(x: 0.5, y: 0).isValid, "y が 0 は不正")
    }
}

final class HdrOutputWave7ReviewTests: XCTestCase {
    func testUnknownKeysSurviveWhenTransferIsSdr() throws {
        let json = #"{"transfer":"sdr","futureKey":{"a":1}}"#
        let s = try JSONDecoder().decode(HdrOutputSettings.self, from: Data(json.utf8))
        XCTAssertFalse(s.isDefault)
        XCTAssertTrue(String(data: try JSONEncoder().encode(s), encoding: .utf8)!.contains("futureKey"))
    }

    func testUnknownTransferNameIsKeptAndSdrIsUsed() throws {
        let json = #"{"transfer":"dolbyVision"}"#
        let s = try JSONDecoder().decode(HdrOutputSettings.self, from: Data(json.utf8))
        XCTAssertEqual(s.transfer, .sdr)
        let out = String(data: try JSONEncoder().encode(s), encoding: .utf8)!
        XCTAssertTrue(out.contains("dolbyVision"))
        XCTAssertEqual(out.components(separatedBy: "\"transfer\"").count - 1, 1)
        // 値を HDR に変えたら新しい値を書く(古い生値は重ねない)
        var h = s; h.transfer = .pq
        let out2 = String(data: try JSONEncoder().encode(h), encoding: .utf8)!
        XCTAssertFalse(out2.contains("dolbyVision"))
        XCTAssertEqual(out2.components(separatedBy: "\"transfer\"").count - 1, 1)
    }
}
