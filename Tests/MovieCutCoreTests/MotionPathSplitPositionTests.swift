import Foundation
import XCTest
@testable import MovieCutCore

/// 分割前後の経路位置比較(モーションパス第2段・ゲート条件 C6 の実施テスト)。
///
/// ★ ラウンド7で分割が経路対応になった(境目キーを経路評価値から作る)。
/// 境目ズレ(cutPx)は全45ケースで 0.0000px になり、到達目標(0.5px 以下)を
/// 達成したため、testGoalMidSegmentBoundary は XCTExpectFailure を外して
/// 通常の合格テストになった。回帰境界表もラウンド7の実測で全面更新した
/// (cutBound は全ケース最小値 0.05)。
/// 残差: 区間内の形の変化(maxPx)は接線が隣の制御点に依存する Catmull-Rom の
/// 数学的性質として残る(最大は F6b S5 の 381.6px)。境目では飛ばない。
///
/// 測り方の要点: フィクスチャは長さ10秒・経路モード("spline")の
/// クリップ(F1: 2点直線 / F2: 3点 / F3: 4点・非等間隔 /
/// F4: 片軸のみキー / F5: 軸ごとに異なるキー時刻 / F6a: easeInOut /
/// F6b: ベジエ Ease 混在 / F6c: hold / F7: 片軸一定 / F8: キー1点)。
/// 分割位置は S1=制御点上 / S2=最初と最後の区間の中点 /
/// S3=最初の区間の25%・75% / S4=端の制御点の直後・直前(区間長の5%) /
/// S5=Ease 区間の途中。比較は 1920x1080 換算の画素距離で、サンプルは
/// 全キー時刻と各区間の17分割点、境目前後は区間長の 0.1%・1%・5% を
/// 追加する。合否は回帰境界(実測 x 1.5)と構造的アサーションで見る。
/// maxSpeedDeltaPx は参考値で、合否には使わない。
final class MotionPathSplitPositionTests: XCTestCase {

    struct Report {
        var maxPx = 0.0
        var cutPx = 0.0
        var discontinuityPx = 0.0
        var rmsPx = 0.0
        var maxSpeedDeltaPx = 0.0
        var argmaxT = 0.0
    }

    private func fixture(xKeys: [(Double, Double, Ease)], yKeys: [(Double, Double, Ease)]?) -> Clip {
        var c = Clip()
        c.id = "fx"
        c.type = .image
        c.start = 0
        c.duration = 10
        c.x = 0.5
        c.y = 0.5
        c.positionPath = "spline"
        var kf: [String: [Keyframe]] = [
            "x": xKeys.map { Keyframe(t: $0.0, v: $0.1, ease: $0.2) },
        ]
        if let yKeys { kf["y"] = yKeys.map { Keyframe(t: $0.0, v: $0.1, ease: $0.2) } }
        c.keyframes = kf
        return c
    }

    private func distPx(_ a: (x: Double, y: Double), _ b: (x: Double, y: Double)) -> Double {
        let dx = (a.x - b.x) * 1920
        let dy = (a.y - b.y) * 1080
        return (dx * dx + dy * dy).squareRoot()
    }

    /// 設計書 2 節のサンプリング規則で時刻列を作る。
    private func sampleTimes(_ clip: Clip, cut: Double) -> [Double] {
        let d = clip.duration
        var bounds = Set(Animation.allKeyTimes(clip.keyframes))
        bounds.insert(0)
        bounds.insert(d)
        let sorted = bounds.sorted()
        var times = Set<Double>()
        for t in sorted { times.insert(t) }
        for i in 0..<(sorted.count - 1) {
            let a = sorted[i], b = sorted[i + 1]
            guard b > a else { continue }
            for k in 0...16 { times.insert(a + (b - a) * Double(k) / 16) }
            // 境目前後は密に取る(その区間の長さ基準)
            if cut > a && cut < b {
                for f in [0.001, 0.01, 0.05] {
                    times.insert(cut - (b - a) * f)
                    times.insert(cut + (b - a) * f)
                }
            }
        }
        times.insert(cut)
        return times.filter { $0 >= 0 && $0 <= d }.sorted()
    }

    private func measure(_ clip: Clip, cut: Double) -> Report? {
        guard let parts = ClipEditing.split(clip, at: cut) else { return nil }
        let (left, right) = parts
        var rep = Report()
        // 境目の不連続量は左右が境目で同じ位置を指すか(構造上は境目キーを共有するので 0 のはず)
        rep.discontinuityPx = distPx(Animation.position(in: left, at: cut), Animation.position(in: right, at: 0))
        var sumSq = 0.0
        var count = 0
        var prevT: Double? = nil
        var prevBefore: (x: Double, y: Double)? = nil
        var prevAfter: (x: Double, y: Double)? = nil
        for t in sampleTimes(clip, cut: cut) {
            let before = Animation.position(in: clip, at: t)
            let after = t <= cut ? Animation.position(in: left, at: t) : Animation.position(in: right, at: t - cut)
            let dd = distPx(before, after)
            if dd > rep.maxPx { rep.maxPx = dd; rep.argmaxT = t }
            sumSq += dd * dd
            count += 1
            if let pt = prevT, let pb = prevBefore, let pa = prevAfter {
                let dt = t - pt
                if dt > 0 {
                    let vBefore = distPx(pb, before) / dt
                    let vAfter = distPx(pa, after) / dt
                    rep.maxSpeedDeltaPx = max(rep.maxSpeedDeltaPx, abs(vBefore - vAfter))
                }
            }
            prevT = t; prevBefore = before; prevAfter = after
        }
        rep.rmsPx = count > 0 ? (sumSq / Double(count)).squareRoot() : 0
        // 境目値 d(cut): 分割前の位置と分割後(左)の位置の差
        rep.cutPx = distPx(Animation.position(in: clip, at: cut), Animation.position(in: left, at: cut))
        return rep
    }

    // MARK: フィクスチャ(設計書 4 節)

    private func f1() -> Clip { fixture(xKeys: [(0, 0.2, .linear), (10, 0.8, .linear)], yKeys: [(0, 0.2, .linear), (10, 0.8, .linear)]) }
    private func f2() -> Clip { fixture(xKeys: [(0, 0.2, .linear), (5, 0.5, .linear), (10, 0.8, .linear)], yKeys: [(0, 0.8, .linear), (5, 0.2, .linear), (10, 0.8, .linear)]) }
    private func f3() -> Clip { fixture(xKeys: [(0, 0.1, .linear), (3, 0.7, .linear), (7, 0.3, .linear), (10, 0.9, .linear)], yKeys: [(0, 0.9, .linear), (3, 0.4, .linear), (7, 0.8, .linear), (10, 0.2, .linear)]) }
    private func f4() -> Clip { fixture(xKeys: [(0, 0.2, .linear), (5, 0.6, .linear), (10, 0.3, .linear)], yKeys: nil) }
    private func f5() -> Clip { fixture(xKeys: [(0, 0.2, .linear), (4, 0.7, .linear), (10, 0.4, .linear)], yKeys: [(0, 0.6, .linear), (6, 0.3, .linear), (10, 0.8, .linear)]) }
    private func f6a() -> Clip { fixture(xKeys: [(0, 0.2, .easeInOut), (5, 0.5, .easeInOut), (10, 0.8, .easeInOut)], yKeys: [(0, 0.8, .easeInOut), (5, 0.2, .easeInOut), (10, 0.8, .easeInOut)]) }
    private func f6b() -> Clip {
        fixture(
            xKeys: [(0, 0.1, .bezier(0.42, 0, 0.58, 1)), (3, 0.7, .bezier(0.7, 0, 0.2, 1)), (7, 0.3, .bezier(0.1, 0.9, 0.3, 1)), (10, 0.9, .linear)],
            yKeys: [(0, 0.9, .bezier(0.2, 0.6, 0.4, 1)), (3, 0.4, .bezier(0.9, 0.1, 0.1, 0.9)), (7, 0.8, .bezier(0.3, 0.3, 0.7, 0.7)), (10, 0.2, .linear)])
    }
    private func f6c() -> Clip { fixture(xKeys: [(0, 0.2, .hold), (5, 0.7, .hold), (10, 0.3, .hold)], yKeys: [(0, 0.7, .hold), (5, 0.2, .hold), (10, 0.6, .hold)]) }
    private func f7() -> Clip { fixture(xKeys: [(0, 0.5, .linear), (2, 0.5, .linear), (4, 0.5, .linear), (10, 0.5, .linear)], yKeys: [(0, 0.5, .linear), (2, 0.05, .linear), (4, 0.95, .linear), (10, 0.5, .linear)]) }
    private func f8() -> Clip { fixture(xKeys: [(2, 0.4, .linear)], yKeys: [(0, 0.3, .linear), (10, 0.7, .linear)]) }

    /// 分割位置の生成(設計書 5 節)。(ラベル, cut) の列。
    private func cuts(for clip: Clip, s3: Bool, s4: Bool, s5: Double?) -> [(String, Double)] {
        let unions = Animation.allKeyTimes(clip.keyframes)
        var out: [(String, Double)] = []
        // S1: 制御点上(端でないもの)
        for t in unions where t > 0 && t < clip.duration { out.append(("S1", t)) }
        // S2: 最初と最後の区間の中点
        if unions.count >= 2 {
            out.append(("S2", (unions[0] + unions[1]) / 2))
            if unions.count > 2 { out.append(("S2", (unions[unions.count - 2] + unions[unions.count - 1]) / 2)) }
        }
        // S3: 最初の区間の 25% / 75%(F2/F3/F6b)
        if s3, unions.count >= 2 {
            let a = unions[0], b = unions[1]
            out.append(("S3", a + (b - a) * 0.25))
            out.append(("S3", a + (b - a) * 0.75))
        }
        // S4: 最初の制御点の直後(区間長の5%)と最後の制御点の直前(F3/F7)
        if s4, unions.count >= 2 {
            out.append(("S4", unions[0] + (unions[1] - unions[0]) * 0.05))
            let n = unions.count
            out.append(("S4", unions[n - 1] - (unions[n - 1] - unions[n - 2]) * 0.05))
        }
        // S5: Ease 区間の途中(F6 系)
        if let s5 { out.append(("S5", s5)) }
        return out
    }

    /// 回帰境界(2026-12-20 ラウンド7 の実測 × 1.5、最小 0.01 / 0.05)。
    /// cutBound は全ケース 0.05(実測は全ケース 0.0000)。maxBound は区間内の
    /// 形の変化の残差(接線依存)を含む値で、「許容」の宣言ではない。
    /// 構造的に 0 になるべきもの(S1 の境目値・左右の不連続・F1)は別途 0.002px で厳しく見る。
    private static let bounds: [String: (maxBound: Double, cutBound: Double)] = [
        "F1|S2|5.0000": (maxBound: 0.01, cutBound: 0.05),
        "F2|S1|5.0000": (maxBound: 100.88, cutBound: 0.05),
        "F2|S2|2.5000": (maxBound: 46.55, cutBound: 0.05),
        "F2|S2|7.5000": (maxBound: 46.55, cutBound: 0.05),
        "F2|S3|1.2500": (maxBound: 23.13, cutBound: 0.05),
        "F2|S3|3.7500": (maxBound: 71.56, cutBound: 0.05),
        "F3|S1|3.0000": (maxBound: 16.91, cutBound: 0.05),
        "F3|S1|7.0000": (maxBound: 10.15, cutBound: 0.05),
        "F3|S2|1.5000": (maxBound: 11.23, cutBound: 0.05),
        "F3|S2|8.5000": (maxBound: 10.34, cutBound: 0.05),
        "F3|S3|0.7500": (maxBound: 8.58, cutBound: 0.05),
        "F3|S3|2.2500": (maxBound: 37.62, cutBound: 0.05),
        "F3|S4|0.1500": (maxBound: 2.44, cutBound: 0.05),
        "F3|S4|9.8500": (maxBound: 2.74, cutBound: 0.05),
        "F4|S1|5.0000": (maxBound: 4.04, cutBound: 0.05),
        "F4|S2|2.5000": (maxBound: 5.35, cutBound: 0.05),
        "F4|S2|7.5000": (maxBound: 30.04, cutBound: 0.05),
        "F5|S1|4.0000": (maxBound: 112.78, cutBound: 0.05),
        "F5|S1|6.0000": (maxBound: 70.77, cutBound: 0.05),
        "F5|S2|2.0000": (maxBound: 59.11, cutBound: 0.05),
        "F5|S2|8.0000": (maxBound: 37.98, cutBound: 0.05),
        "F6a|S1|5.0000": (maxBound: 100.83, cutBound: 0.05),
        "F6a|S2|2.5000": (maxBound: 192.38, cutBound: 0.05),
        "F6a|S2|7.5000": (maxBound: 192.38, cutBound: 0.05),
        "F6a|S5|2.5000": (maxBound: 192.38, cutBound: 0.05),
        "F6b|S1|3.0000": (maxBound: 16.91, cutBound: 0.05),
        "F6b|S1|7.0000": (maxBound: 11.09, cutBound: 0.05),
        "F6b|S2|1.5000": (maxBound: 285.29, cutBound: 0.05),
        "F6b|S2|8.5000": (maxBound: 361.19, cutBound: 0.05),
        "F6b|S3|0.7500": (maxBound: 321.13, cutBound: 0.05),
        "F6b|S3|2.2500": (maxBound: 322.94, cutBound: 0.05),
        "F6b|S5|5.0000": (maxBound: 572.40, cutBound: 0.05),
        "F6c|S1|5.0000": (maxBound: 0.01, cutBound: 0.05),
        "F6c|S2|2.5000": (maxBound: 0.01, cutBound: 0.05),
        "F6c|S2|7.5000": (maxBound: 0.01, cutBound: 0.05),
        "F6c|S5|2.5000": (maxBound: 0.01, cutBound: 0.05),
        "F7|S1|2.0000": (maxBound: 25.50, cutBound: 0.05),
        "F7|S1|4.0000": (maxBound: 25.50, cutBound: 0.05),
        "F7|S2|1.0000": (maxBound: 50.01, cutBound: 0.05),
        "F7|S2|7.0000": (maxBound: 50.01, cutBound: 0.05),
        "F7|S4|0.1000": (maxBound: 3.42, cutBound: 0.05),
        "F7|S4|9.7000": (maxBound: 3.42, cutBound: 0.05),
        "F8|S1|2.0000": (maxBound: 0.01, cutBound: 0.05),
        "F8|S2|1.0000": (maxBound: 4.45, cutBound: 0.05),
        "F8|S2|6.0000": (maxBound: 0.01, cutBound: 0.05),
    ]

    private func allCases() -> [(String, Clip, Bool, Bool, Double?)] {
        [
            ("F1", f1(), false, false, nil),
            ("F2", f2(), true, false, nil),
            ("F3", f3(), true, true, nil),
            ("F4", f4(), false, false, nil),
            ("F5", f5(), false, false, nil),
            ("F6a", f6a(), false, false, 2.5),
            ("F6b", f6b(), true, false, 5.0),
            ("F6c", f6c(), false, false, 2.5),
            ("F7", f7(), false, true, nil),
            ("F8", f8(), false, false, nil),
        ]
    }

    /// 到達目標(C6 の合格条件): 区間途中の分割でも境目で飛ばない。
    /// ラウンド7で経路対応の分割が入り、実測は全ケース 0.0000px で目標を
    /// 達成したため、XCTExpectFailure は外して通常の合格テストにした。
    func testGoalMidSegmentBoundary() {
        for (name, clip, s3, s4, s5) in allCases() {
            for (label, cut) in cuts(for: clip, s3: s3, s4: s4, s5: s5) where label != "S1" {
                guard let rep = measure(clip, cut: cut) else { continue }
                XCTAssertLessThanOrEqual(rep.cutPx, 0.5, "\(name) \(label) cut=\(cut) の境目ズレが目標 0.5px 超")
            }
        }
    }

    // MARK: 結合の逆検証(分割→結合で元の経路に戻るか)

    /// ClipMerge は素材(src)があるクリップだけが対象なので、src を付けた複製で測る。
    private func mergeable(_ clip: Clip) -> Clip {
        var c = clip
        c.src = "fixture.png"
        return c
    }

    /// 分割した2片を位置で引く(左はそのまま、右は cut を引く)。
    private func piecePosition(_ left: Clip, _ right: Clip, cut: Double, at t: Double) -> (x: Double, y: Double) {
        t <= cut ? Animation.position(in: left, at: t) : Animation.position(in: right, at: t - cut)
    }

    /// 制御点上の分割(S1)では、分割→結合で元のクリップに完全に戻る
    /// (実測で exact だったケース)。F4 はキー無し軸(y)に空リストが残るため、
    /// 空リストを取り除いたキー列で比較する。
    func testSplitThenMergeRestoresOriginalOnControlPoints() {
        let exactCases: [(String, Clip, Double)] = [
            ("F3", f3(), 3), ("F5", f5(), 4), ("F6a", f6a(), 5),
            ("F6b", f6b(), 3), ("F6c", f6c(), 5), ("F7", f7(), 1), ("F8", f8(), 2),
        ]
        for (name, raw, cut) in exactCases {
            let clip = mergeable(raw)
            guard let (l, r) = ClipEditing.split(clip, at: cut), let m = ClipMerge.merged(l, r) else {
                XCTFail("\(name) cut=\(cut): 分割または結合できなかった")
                continue
            }
            XCTAssertEqual(m, clip, "\(name) cut=\(cut): 制御点上の分割→結合は元に完全に戻るはず")
        }
        // F4(片軸のみキー)・制御点上: 元に完全に戻る。
        let clip4 = mergeable(f4())
        guard let (l4, r4) = ClipEditing.split(clip4, at: 5), let m4 = ClipMerge.merged(l4, r4) else {
            XCTFail("F4 cut=5: 分割または結合できなかった")
            return
        }
        XCTAssertEqual(m4, clip4, "F4: 制御点上の分割→結合は元に完全に戻るはず")
        // 仕様の固定(ゲート条件Aの実測で決定): 丸ごとキー無しの軸(y)には境目キーを
        // 足さない。サンプラーはキー無し軸の制御点を常に設定値で作るため経路評価に
        // 影響せず(45ケース再測定で全値不変)、足すと「キーで固定」への変化と
        // 結合時の空リスト残りだけが生じる。キー列を持つ軸には両軸とも境目が立つ。
        XCTAssertNil(l4.keyframes["y"], "F4: 左の y(キー無し軸)にキーは生えないはず")
        XCTAssertNil(r4.keyframes["y"], "F4: 右の y(キー無し軸)にキーは生えないはず")
    }

    /// ゲート条件C: 経路モードでないクリップの分割は従来どおり(無変更)であること。
    /// positionPath が nil でも未知値("bezier")でも、結果は Animation.split そのもの。
    func testNonSplineSplitUnchanged() {
        for mode in [nil, "bezier"] as [String?] {
            var clip = f2()
            clip.positionPath = mode
            guard let (l, r) = ClipEditing.split(clip, at: 2.5) else {
                XCTFail("mode=\(mode ?? "nil"): 分割できなかった")
                continue
            }
            let parts = Animation.split(clip.keyframes, at: 2.5)
            XCTAssertEqual(l.keyframes, parts.left, "mode=\(mode ?? "nil"): 左のキー列は Animation.split と同一のはず")
            XCTAssertEqual(r.keyframes, parts.right, "mode=\(mode ?? "nil"): 右のキー列は Animation.split と同一のはず")
        }
    }

    /// ゲート条件C: 境目の端ケース2種でも境目キーが経路評価値で立つこと。
    func testPathBoundaryEdgeCases() {
        // (a) 片軸(x)の全キーが cut より前で、もう片軸(y)は cut をまたぐ。
        let a = fixture(
            xKeys: [(0, 0.2, .linear), (2, 0.4, .linear)],
            yKeys: [(0, 0.3, .linear), (8, 0.7, .linear)])
        guard let (la, ra) = ClipEditing.split(a, at: 5) else { return XCTFail("ケース(a): 分割できなかった") }
        let pa = Animation.position(in: a, at: 5)
        XCTAssertEqual(la.keyframes["x"]?.last?.t, 5, "ケース(a): 左 x に境目キーが立つはず")
        XCTAssertEqual(la.keyframes["x"]?.last?.v, pa.x, "ケース(a): 左 x 境目値は経路評価値のはず")
        XCTAssertEqual(ra.keyframes["x"]?.first?.t, 0, "ケース(a): 右 x に境目キーが立つはず")
        XCTAssertEqual(ra.keyframes["x"]?.first?.v, pa.x, "ケース(a): 右 x 境目値は経路評価値のはず")
        XCTAssertLessThanOrEqual(distPx(pa, Animation.position(in: la, at: 5)), 0.002, "ケース(a): 境目で飛ばないはず")
        // (b) cut が片軸(x)の最初のキーより前にある。
        let b = fixture(
            xKeys: [(6, 0.6, .linear), (10, 0.9, .linear)],
            yKeys: [(0, 0.3, .linear), (10, 0.7, .linear)])
        guard let (lb, rb) = ClipEditing.split(b, at: 3) else { return XCTFail("ケース(b): 分割できなかった") }
        let pb = Animation.position(in: b, at: 3)
        XCTAssertEqual(lb.keyframes["x"]?.last?.t, 3, "ケース(b): 左 x に境目キーが立つはず")
        XCTAssertEqual(lb.keyframes["x"]?.last?.v, pb.x, "ケース(b): 左 x 境目値は経路評価値のはず")
        XCTAssertEqual(rb.keyframes["x"]?.first?.t, 0, "ケース(b): 右 x に境目キーが立つはず")
        XCTAssertEqual(rb.keyframes["x"]?.first?.v, pb.x, "ケース(b): 右 x 境目値は経路評価値のはず")
        XCTAssertLessThanOrEqual(distPx(pb, Animation.position(in: lb, at: 3)), 0.002, "ケース(b): 境目で飛ばないはず")
    }

    /// ゲート条件C: 二重分割(3片化)してから段階的に結合すると、長さが戻り、
    /// 両方の境目で元の経路と一致し、再分割で元の左片に戻ること。
    func testDoubleSplitThenMerge() {
        let clip = mergeable(f2())
        guard let (a, bc) = ClipEditing.split(clip, at: 5),
              let (b, c) = ClipEditing.split(bc, at: 7.5),
              let bc2 = ClipMerge.merged(b, c),
              let m = ClipMerge.merged(a, bc2) else {
            XCTFail("二重分割→段階結合のどこかで失敗した")
            return
        }
        XCTAssertEqual(m.duration, clip.duration, "結合で長さが戻るはず")
        // 最初の境目(5)では元の経路と一致する。2番目の境目(7.5)は「分割時点の
        // 中間片 bc の経路」と一致するのが正しい帰結: 2回目の分割は bc の経路
        // (1回目の分割で形が変わった後の経路)を境目値として固定するため、
        // 元の経路とは S1 分割の区間内残差だけずれる(実測 54.6px)。
        XCTAssertLessThanOrEqual(
            distPx(Animation.position(in: clip, at: 5), Animation.position(in: m, at: 5)),
            0.002, "cut=5: 結合後の境目が元の経路と一致しない")
        XCTAssertLessThanOrEqual(
            distPx(Animation.position(in: bc, at: 2.5), Animation.position(in: m, at: 7.5)),
            0.002, "cut=7.5: 結合後の境目が中間片 bc の経路と一致しない")
        guard let (l2, _) = ClipEditing.split(m, at: 5) else {
            XCTFail("結合結果を再分割できなかった")
            return
        }
        XCTAssertEqual(l2, a, "再分割の左が元の左片と一致しない")
    }

    /// 区間途中の分割(線形)では結合はできるが、境目キーが制御点として残るため、
    /// 結合後の経路は元の経路には完全には戻らない。元との差は最大で分割の
    /// 区間内残差の水準(実測: F5 cut=2 で 39.4px、F2 cut=2.5 で 31.0px)。
    /// 2片の経路とも完全には一致しない(境目制御点の接線が両隣に依存するため。
    /// 実測最大 8.5px)。ただし境目そのものでは元の経路と 0px で一致し、
    /// 再分割すると元の2片にキー列レベルで完全に戻る。
    /// 境目キー落としが検証で通らないのは、キーを落としたクリップの経路評価値が
    /// 元の経路評価値と異なるためで、ClipMerge の「再分割で完全に戻るものだけ
    /// 結合する」設計どおりの帰結である。
    /// 下表はラウンド7の実測 × 1.5(2片との差 / 元との差)。
    func testSplitThenMergeKeepsBoundaryForMidSegment() {
        let cases: [(String, Clip, Double, Double, Double)] = [
            // (名前, 元, cut, 2片との差の境界, 元との差の境界)
            ("F1", f1(), 5, 0.05, 0.05),
            ("F2", f2(), 2.5, 12.73, 46.55),
            ("F3", f3(), 1.5, 1.64, 11.29),
            // F4 はゲート条件A(キー無し軸に境目を足さない)以降、結合で元に完全復元する
            // (devOrig 実測 0)。2片との差は分割残差そのもの(実測 3.99)。
            ("F4", f4(), 2.5, 6.00, 0.05),
            ("F5", f5(), 2, 1.70, 59.06),
            ("F8", f8(), 1, 3.11, 3.09),
        ]
        for (name, raw, cut, pieceBound, origBound) in cases {
            let clip = mergeable(raw)
            guard let (l, r) = ClipEditing.split(clip, at: cut), let m = ClipMerge.merged(l, r) else {
                XCTFail("\(name) cut=\(cut): 分割または結合できなかった")
                continue
            }
            var devPieces = 0.0
            var devOrig = 0.0
            for k in 0...200 {
                let t = Double(k) / 20
                devPieces = max(devPieces, distPx(piecePosition(l, r, cut: cut, at: t), Animation.position(in: m, at: t)))
                devOrig = max(devOrig, distPx(Animation.position(in: clip, at: t), Animation.position(in: m, at: t)))
            }
            XCTAssertLessThanOrEqual(devPieces, pieceBound, "\(name) cut=\(cut): 結合後の経路と2片の経路の差が実測境界超過")
            XCTAssertLessThanOrEqual(devOrig, origBound, "\(name) cut=\(cut): 結合後の経路と元の経路の差が実測境界超過")
            // 境目では元の経路と一致する(経路対応の効果は結合後も保たれる)。
            XCTAssertLessThanOrEqual(distPx(Animation.position(in: clip, at: cut), Animation.position(in: m, at: cut)), 0.002, "\(name) cut=\(cut): 結合後の境目が元の経路と一致しない")
            // 再分割すると元の2片に完全に戻る(ClipMerge の検証条件そのもの)。
            guard let (l2, r2) = ClipEditing.split(m, at: cut) else {
                XCTFail("\(name) cut=\(cut): 結合結果を再分割できなかった")
                continue
            }
            XCTAssertEqual(l2, l, "\(name) cut=\(cut): 再分割の左が元の左と一致しない")
            var r2Fixed = r2
            r2Fixed.id = r.id
            XCTAssertEqual(r2Fixed, r, "\(name) cut=\(cut): 再分割の右が元の右と一致しない(id は新規発行のため除く)")
        }
    }

    /// 既存挙動の記録: 非線形 Ease(easeInOut / bezier / hold)区間の途中分割では、
    /// 分割→結合は nil になる(左境目キーの Ease=既定 と 右境目キーの Ease=元区間 が
    /// 食い違い、ClipMerge の再分割検証を通らないため)。
    /// これは経路対応より前(252e279)でも同一だったことを実測で確認済みで、
    /// 本変更による退行ではない。将来これを直したら、このテストは落ちて更新を強制する。
    func testSplitThenMergeKnownNilForNonLinearMidSegment() {
        let cases: [(String, Clip, Double)] = [("F6a", f6a(), 2.5), ("F6b", f6b(), 1.5), ("F6c", f6c(), 2.5)]
        for (name, raw, cut) in cases {
            let clip = mergeable(raw)
            guard let (l, r) = ClipEditing.split(clip, at: cut) else {
                XCTFail("\(name) cut=\(cut): 分割できなかった")
                continue
            }
            XCTAssertNil(ClipMerge.merged(l, r), "\(name) cut=\(cut): 非線形区間途中の結合 nil は既存挙動(252e279 でも同一)")
        }
    }

    func testSplitPositionReport() {
        let cases = allCases()
        var lines: [String] = []
        var s1CutWorst = 0.0
        var f1Worst = 0.0
        var globalMax = 0.0
        var globalCut = 0.0
        var globalDisc = 0.0
        for (name, clip, s3, s4, s5) in cases {
            for (label, cut) in cuts(for: clip, s3: s3, s4: s4, s5: s5) {
                guard let rep = measure(clip, cut: cut) else {
                    XCTFail("\(name) \(label) cut=\(cut): 分割できなかった")
                    continue
                }
                lines.append(String(format: "SPLITCASE %@ %@ cut=%.4f maxPx=%.4f cutPx=%.4f discPx=%.4f rmsPx=%.4f speedDeltaPx=%.2f argmaxT=%.3f", name, label, cut, rep.maxPx, rep.cutPx, rep.discontinuityPx, rep.rmsPx, rep.maxSpeedDeltaPx, rep.argmaxT))
                globalMax = max(globalMax, rep.maxPx)
                globalCut = max(globalCut, rep.cutPx)
                globalDisc = max(globalDisc, rep.discontinuityPx)
                if label == "S1" { s1CutWorst = max(s1CutWorst, rep.cutPx) }
                if name == "F1" { f1Worst = max(f1Worst, rep.maxPx) }
                let key = String(format: "%@|%@|%.4f", name, label, cut)
                guard let b = Self.bounds[key] else {
                    XCTFail("回帰境界が無いケース: \(key)")
                    continue
                }
                XCTAssertLessThanOrEqual(rep.maxPx, b.maxBound, "\(key) の区間内最大ズレが回帰境界超過")
                XCTAssertLessThanOrEqual(rep.cutPx, b.cutBound, "\(key) の境目ズレが回帰境界超過")
            }
        }
        for l in lines { print(l) }
        print(String(format: "SPLITSUMMARY s1CutWorstPx=%.6f f1WorstPx=%.6f globalMaxPx=%.4f globalCutPx=%.4f globalDiscPx=%.4f", s1CutWorst, f1Worst, globalMax, globalCut, globalDisc))
        // 構造的に 0 のはずのもの(設計書 7 節の原則のうち、実測で裏付けられた分):
        // F1(2点・直線)は完全一致、S1(制御点上)では境目で飛ばない、
        // 左右は境目キーを共有するので境目の不連続は 0。
        XCTAssertLessThanOrEqual(f1Worst, 0.002, "F1(対照)は完全一致するはず")
        XCTAssertLessThanOrEqual(s1CutWorst, 0.002, "S1 では境目で飛ばないはず")
        XCTAssertLessThanOrEqual(globalDisc, 0.002, "左右の境目不連続は 0 のはず")
    }
}
