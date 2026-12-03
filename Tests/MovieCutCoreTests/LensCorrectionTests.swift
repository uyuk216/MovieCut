import XCTest
@testable import MovieCutCore

/// ローリングシャッター補正とレンズプロファイル補正(第7波 項目5の仮コード。統括作成・Claude 精査待ち)。
/// 棚卸し: 両方とも無かった(手ぶれ補正のみ)。
final class LensCorrectionTests: XCTestCase {
    // MARK: - レンズの歪み

    func testDistortIdentityWhenNoCoefficients() {
        let none = LensCorrection()
        XCTAssertFalse(none.isActive)
        let p = PlanePoint(x: 0.2, y: 0.7)
        XCTAssertEqual(none.distort(p), p)
        XCTAssertEqual(none.undistort(p), p)
        // 中心の点は係数があっても動かない
        let withK = LensCorrection(k1: -0.3, k2: 0.1)
        XCTAssertTrue(withK.isActive)
        XCTAssertEqual(withK.distort(PlanePoint(x: 0.5, y: 0.5)), PlanePoint(x: 0.5, y: 0.5))
    }

    func testDistortMovesPointTowardCenterForNegativeK1() {
        // k1 < 0(樽型)は、中心から離れた点を中心へ寄せる
        let c = LensCorrection(k1: -0.2)
        let p = PlanePoint(x: 0.9, y: 0.5)
        guard let d = c.distort(p) else { return XCTFail("歪ませられない") }
        XCTAssertLessThan(abs(d.x - 0.5), abs(p.x - 0.5))
        XCTAssertEqual(d.y, 0.5, accuracy: 1e-9)
        // r = 0.4、factor = 1 - 0.2 * 0.16 = 0.968 → x = 0.5 + 0.4 * 0.968
        XCTAssertEqual(d.x, 0.5 + 0.4 * 0.968, accuracy: 1e-9)
    }

    func testUndistortInvertsDistort() {
        let c = LensCorrection(k1: -0.2, k2: 0.05)
        for p in [PlanePoint(x: 0.1, y: 0.2), PlanePoint(x: 0.9, y: 0.8), PlanePoint(x: 0.5, y: 0.9), PlanePoint(x: 0.0, y: 0.0)] {
            guard let d = c.distort(p), let u = c.undistort(d) else { return XCTFail("往復できない: \(p)") }
            XCTAssertEqual(u.x, p.x, accuracy: 1e-6)
            XCTAssertEqual(u.y, p.y, accuracy: 1e-6)
        }
    }

    // MARK: - ローリングシャッター

    func testRollingShutterOffset() {
        let motion = (dx: 10.0, dy: -4.0)
        let rs = RollingShutterCorrection(strength: 1)
        XCTAssertTrue(rs.isActive)
        // 最初の走査線は 0、最後の走査線は動きの全部
        XCTAssertEqual(rs.offset(atLine: 0, height: 100, motion: motion).dx, 0, accuracy: 1e-9)
        XCTAssertEqual(rs.offset(atLine: 100, height: 100, motion: motion).dx, 10, accuracy: 1e-9)
        XCTAssertEqual(rs.offset(atLine: 100, height: 100, motion: motion).dy, -4, accuracy: 1e-9)
        // 中間は半分、強さ 0.5 なら半分の半分
        XCTAssertEqual(rs.offset(atLine: 50, height: 100, motion: motion).dx, 5, accuracy: 1e-9)
        XCTAssertEqual(RollingShutterCorrection(strength: 0.5).offset(atLine: 100, height: 100, motion: motion).dx, 5, accuracy: 1e-9)
        // 強さ 0・未設定はオフ
        XCTAssertFalse(RollingShutterCorrection().isActive)
        XCTAssertEqual(RollingShutterCorrection().offset(atLine: 100, height: 100, motion: motion).dx, 0, accuracy: 1e-9)
        // 下から上の読み出しは逆
        let bottomUp = RollingShutterCorrection(strength: 1, direction: "bottomToTop")
        XCTAssertEqual(bottomUp.offset(atLine: 0, height: 100, motion: motion).dx, 10, accuracy: 1e-9)
        XCTAssertEqual(bottomUp.offset(atLine: 100, height: 100, motion: motion).dx, 0, accuracy: 1e-9)
        // 未知の向きは上から下として扱う
        XCTAssertEqual(RollingShutterCorrection(strength: 1, direction: "sideways").resolvedDirection, .topToBottom)
    }

    // MARK: - クリップへの保存

    func testClipCorrectionsRoundTrip() throws {
        let json = """
        {"id":"c1","type":"video","start":0,"duration":5,"src":"a.mp4",
         "rollingShutter":{"strength":0.8,"direction":"topToBottom"},
         "lensCorrection":{"profileName":"Sony FE 24-70mm","k1":-0.2,"k2":0.05}}
        """
        let clip = try JSONDecoder().decode(Clip.self, from: Data(json.utf8))
        XCTAssertEqual(clip.rollingShutter?.strengthOrDefault ?? -1, 0.8, accuracy: 1e-9)
        XCTAssertEqual(clip.lensCorrection?.profileName, "Sony FE 24-70mm")
        XCTAssertEqual(clip.lensCorrection?.k1OrDefault ?? -1, -0.2, accuracy: 1e-9)
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let once = try enc.encode(clip)
        let back = try JSONDecoder().decode(Clip.self, from: once)
        XCTAssertEqual(back.rollingShutter, clip.rollingShutter)
        XCTAssertEqual(back.lensCorrection, clip.lensCorrection)
        XCTAssertEqual(once, try enc.encode(back))
        // キーが無いクリップは補正を持たない
        let plain = try JSONDecoder().decode(Clip.self, from: Data(#"{"id":"c2","type":"video","start":0,"duration":5}"#.utf8))
        XCTAssertNil(plain.rollingShutter)
        XCTAssertNil(plain.lensCorrection)
        let text = String(decoding: try enc.encode(plain), as: UTF8.self)
        XCTAssertFalse(text.contains("rollingShutter"))
        XCTAssertFalse(text.contains("lensCorrection"))
    }

    func testInactiveCorrectionsAreNotKept() throws {
        // 強さ 0 のローリングシャッターと係数 0 のレンズ補正は、読んだ時点で未設定と同じ
        let json = """
        {"id":"c1","type":"video","start":0,"duration":5,"src":"a.mp4",
         "rollingShutter":{"strength":0},"lensCorrection":{"k1":0,"k2":0}}
        """
        let clip = try JSONDecoder().decode(Clip.self, from: Data(json.utf8))
        XCTAssertNil(clip.rollingShutter)
        XCTAssertNil(clip.lensCorrection)
    }
}

final class LensCorrectionExtremeTests: XCTestCase {
    func testUndistortReturnsNilWhenItCannotConverge() {
        // 極端な係数: 戻せない点は嘘の値を返さず nil、NaN・無限大も出さない
        let lc = LensCorrection(k1: 50, k2: -80)
        for p in [PlanePoint(x: 0.9, y: 0.9), PlanePoint(x: 0.1, y: 0.7)] {
            if let q = lc.undistort(p) {
                XCTAssertTrue(q.isFinite)
                let back = lc.distort(q)!
                XCTAssertEqual(back.x, p.x, accuracy: 1e-6)
                XCTAssertEqual(back.y, p.y, accuracy: 1e-6)
            }
        }
        XCTAssertNil(LensCorrection(k1: .infinity).distort(PlanePoint(x: 0.9, y: 0.9)).flatMap { $0.isFinite ? nil : $0 })
    }

    func testMildBarrelRoundTripIsTight() {
        let lc = LensCorrection(k1: -0.12, k2: 0.03)
        let p = PlanePoint(x: 0.95, y: 0.9)
        let d = lc.distort(p)!
        let u = lc.undistort(d)!
        XCTAssertEqual(u.x, p.x, accuracy: 1e-6)
        XCTAssertEqual(u.y, p.y, accuracy: 1e-6)
    }
}
