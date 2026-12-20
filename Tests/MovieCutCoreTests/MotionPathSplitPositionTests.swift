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
/// 数学的性質として残る。ラウンド9で Ease の部分区間化(案 A)が入り、Ease
/// 再スタート分は消えたため、最大は F5 S1 の 75.2px(線形 Ease の接線依存)
/// まで下がった。境目では飛ばない。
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

    /// 回帰境界(2026-12-20 ラウンド9 の実測 × 1.5、最小 0.01 / 0.05)。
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
        "F6a|S2|2.5000": (maxBound: 46.16, cutBound: 0.05),
        "F6a|S2|7.5000": (maxBound: 46.16, cutBound: 0.05),
        "F6a|S5|2.5000": (maxBound: 46.16, cutBound: 0.05),
        "F6b|S1|3.0000": (maxBound: 16.91, cutBound: 0.05),
        "F6b|S1|7.0000": (maxBound: 11.09, cutBound: 0.05),
        "F6b|S2|1.5000": (maxBound: 11.25, cutBound: 0.05),
        "F6b|S2|8.5000": (maxBound: 2.59, cutBound: 0.05),
        "F6b|S3|0.7500": (maxBound: 5.59, cutBound: 0.05),
        "F6b|S3|2.2500": (maxBound: 74.95, cutBound: 0.05),
        "F6b|S5|5.0000": (maxBound: 90.38, cutBound: 0.05),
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

    /// 案 A の単位性質 (ラウンド9): 部分 Ease は元の Ease の部分区間と厳密に
    /// 一致する。左片は E(w·u)/E(u)、右片は (E(u + w·(1−u)) − E(u)) / (1 − E(u))。
    /// 数値誤差はベジェ評価の求解精度 (1e-9 級) の範囲に収まるはず。
    func testEaseSubdivisionIdentities() {
        let eases: [Ease] = [
            .easeIn, .easeOut, .easeInOut,
            .bezier(0.7, 0, 0.2, 1), .bezier(0.1, 0.9, 0.3, 1),
            .bezier(0.3, 0.3, 0.7, 0.7),
            .bezier(0.25, 0.1, 0.25, 1),
        ]
        for e in eases {
            for u in [0.1, 0.25, 0.5, 0.75, 0.9] {
                guard let sub = e.subdivided(at: u) else {
                    XCTFail("\(e.token) u=\(u): 部分区間化が nil")
                    continue
                }
                let eu = e.apply(u)
                for w in [0.0, 0.2, 0.37, 0.5, 0.83, 1.0] {
                    XCTAssertEqual(sub.left.apply(w), e.apply(w * u) / eu,
                                   accuracy: 1e-6, "\(e.token) u=\(u) w=\(w): 左片が部分区間と一致しない")
                    XCTAssertEqual(sub.right.apply(w), (e.apply(u + w * (1 - u)) - eu) / (1 - eu),
                                   accuracy: 1e-6, "\(e.token) u=\(u) w=\(w): 右片が部分区間と一致しない")
                }
                // 端点は厳密 (apply は端で 0 / 1 を返す)
                XCTAssertEqual(sub.left.apply(0), 0)
                XCTAssertEqual(sub.left.apply(1), 1)
                XCTAssertEqual(sub.right.apply(0), 0)
                XCTAssertEqual(sub.right.apply(1), 1)
                // トークン往復でも値は変わらない (最短往復表記)
                if let lt = Ease(token: sub.left.token), let rt = Ease(token: sub.right.token) {
                    for w in [0.13, 0.5, 0.91] {
                        XCTAssertEqual(lt.apply(w), sub.left.apply(w), accuracy: 1e-9,
                                       "\(e.token) u=\(u): 左片の往復で値が変わる")
                        XCTAssertEqual(rt.apply(w), sub.right.apply(w), accuracy: 1e-9,
                                       "\(e.token) u=\(u): 右片の往復で値が変わる")
                    }
                } else {
                    XCTFail("\(e.token) u=\(u): 部分 Ease のトークンが読み戻せない")
                }
            }
        }
        // x の進みが極端に偏るベジェは、引き直し後の x 制御点が [0,1] を
        // はみ出し、トークンで表し切れないので部分区間化しない (nil)。
        XCTAssertNil(Ease.bezier(0.9, 0.1, 0.1, 0.9).subdivided(at: 0.75))
        XCTAssertNil(Ease.bezier(0.9, 0.1, 0.1, 0.9).subdivided(at: 0.25))
        // 行き過ぎる Ease (y 制御点が [0,1] の外) でも、部分 Ease の
        // トークン往復で値は変わらない (パーサは y をクランプしない)。
        let over = Ease.bezier(0.5, 2.2, 0.5, -0.4)
        for u in [0.3, 0.5, 0.7] {
            if let sub = over.subdivided(at: u) {
                for part in [sub.left, sub.right] {
                    guard let back = Ease(token: part.token) else {
                        XCTFail("overshoot u=\(u): トークンが読み戻せない")
                        continue
                    }
                    for w in [0.13, 0.5, 0.91] {
                        XCTAssertEqual(back.apply(w), part.apply(w), accuracy: 1e-9,
                                       "overshoot u=\(u): y 制御点が往復で変わる")
                    }
                }
            }
        }
        // linear / hold はそのまま
        XCTAssertEqual(Ease.linear.subdivided(at: 0.3)?.left, .linear)
        XCTAssertEqual(Ease.linear.subdivided(at: 0.3)?.right, .linear)
        XCTAssertEqual(Ease.hold.subdivided(at: 0.3)?.left, .hold)
        XCTAssertEqual(Ease.hold.subdivided(at: 0.3)?.right, .hold)
    }

    /// 案 A の軸別厳密性 (ラウンド9): 部分区間化した Ease は、軸別補間の
    /// 世界でも部分区間そのものである。キー列だけの層 (Animation.split) の
    /// 出力に部分 Ease を当てると (左 = 区間開始キーの Ease を左部分へ、
    /// 右 = 境目キーの Ease を右部分へ)、軸別補間は分割前と厳密に一致する。
    /// なお経路モードの分割 (ClipEditing.split) では境目キーの「値」が経路
    /// 評価値になる (ラウンド7) ため、この性質はキー列の層で固定する。
    func testAxisInterpolationExactAfterPathSplit() {
        // 片軸のみ・非線形ベジエ混在 (区間 [3,7] の Ease が供給側になる配置)
        let single: [Keyframe] = [
            Keyframe(t: 0, v: 0.1, ease: .bezier(0.42, 0, 0.58, 1)),
            Keyframe(t: 3, v: 0.7, ease: .bezier(0.7, 0, 0.2, 1)),
            Keyframe(t: 7, v: 0.3, ease: .bezier(0.1, 0.9, 0.3, 1)),
            Keyframe(t: 10, v: 0.9, ease: .linear),
        ]
        // easeInOut の区間 (F6a の x)
        let inOut: [Keyframe] = [
            Keyframe(t: 0, v: 0.2, ease: .easeInOut),
            Keyframe(t: 5, v: 0.5, ease: .easeInOut),
            Keyframe(t: 10, v: 0.8, ease: .easeInOut),
        ]
        for (name, list, cut) in [("single", single, 1.5), ("single", single, 5.0),
                                  ("inOut", inOut, 2.5), ("inOut", inOut, 7.5)] {
            let parts = Animation.split(["x": list], at: cut)
            guard var lk = parts.left["x"], var rk = parts.right["x"] else {
                XCTFail("\(name) cut=\(cut): キー列の分割に失敗")
                continue
            }
            // 区間開始キー (cut より前にある最後のキー) の Ease を部分区間化し、
            // 左の同キーと右の境目キー (t=0) へ当てる。
            let segIdx = list.lastIndex(where: { $0.t < cut - 1e-9 })!
            let segStart = list[segIdx]
            let segEnd = list[segIdx + 1]
            let u = (cut - segStart.t) / (segEnd.t - segStart.t)
            guard let sub = segStart.ease.subdivided(at: u) else {
                XCTFail("\(name) cut=\(cut): 部分区間化が nil")
                continue
            }
            let li = lk.lastIndex(where: { abs($0.t - segStart.t) < 1e-9 })!
            lk[li] = Keyframe(t: lk[li].t, v: lk[li].v, ease: sub.left)
            let ri = rk.firstIndex(where: { abs($0.t) < 1e-9 })!
            rk[ri] = Keyframe(t: rk[ri].t, v: rk[ri].v, ease: sub.right)
            var worst = 0.0
            var t = 0.0
            while t <= 10.0 {
                let before = Animation.interpolate(list, at: t) ?? .nan
                let after = t <= cut
                    ? (Animation.interpolate(lk, at: t) ?? .nan)
                    : (Animation.interpolate(rk, at: t - cut) ?? .nan)
                if before.isFinite, after.isFinite {
                    worst = max(worst, abs(before - after) * 1920)
                }
                t += 0.013
            }
            XCTAssertLessThanOrEqual(worst, 0.01,
                                     "\(name) cut=\(cut): 軸別補間が分割前後で一致しない (worst=\(worst)px)")
        }
    }

    /// ゲート条件 C-1 (ラウンド9): pathBoundarySplit 本体の供給軸分岐。
    /// y が区間開始キーを供給する場合と、右の境目キーが y 側になる場合に、
    /// 部分 Ease が正しいキーへ入ることを本体経由で固定する。
    func testPathSplitSubdivisionSupplierY() {
        // A: 区間 [0,3] の開始キーは y だけが持つ (x の最初のキーは 3)。
        // 左は y の開始キーが左部分、右は x の境目キーが右部分を持つ。
        let a = fixture(
            xKeys: [(3, 0.7, .linear), (10, 0.9, .linear)],
            yKeys: [(0, 0.2, .easeInOut), (3, 0.6, .easeInOut), (10, 0.4, .linear)])
        guard let sub = Ease.easeInOut.subdivided(at: 0.5) else {
            XCTFail("easeInOut の部分区間化が nil")
            return
        }
        guard let (la, ra) = ClipEditing.split(a, at: 1.5) else {
            XCTFail("A: 分割できなかった")
            return
        }
        XCTAssertEqual(la.keyframes["y"]?.first(where: { abs($0.t) < 1e-9 })?.ease, sub.left,
                       "A: 左の y 開始キーが左部分 Ease になっていない")
        XCTAssertEqual(ra.keyframes["x"]?.first(where: { abs($0.t) < 1e-9 })?.ease, sub.right,
                       "A: 右の x 境目キーが右部分 Ease になっていない")
        XCTAssertLessThanOrEqual(
            distPx(Animation.position(in: a, at: 1.5), Animation.position(in: la, at: 1.5)),
            0.002, "A: 境目で飛んでいる")

        // B: y のみキー (x のキー列なし)。右の境目キーも y 側になる。
        var b = Clip()
        b.id = "fx"; b.type = .image; b.start = 0; b.duration = 10
        b.x = 0.5; b.y = 0.5; b.positionPath = "spline"
        b.keyframes = ["y": [
            Keyframe(t: 0, v: 0.2, ease: .easeInOut),
            Keyframe(t: 5, v: 0.6, ease: .easeInOut),
            Keyframe(t: 10, v: 0.3, ease: .linear),
        ]]
        guard let (lb, rb) = ClipEditing.split(b, at: 2.5) else {
            XCTFail("B: 分割できなかった")
            return
        }
        XCTAssertEqual(lb.keyframes["y"]?.first(where: { abs($0.t) < 1e-9 })?.ease, sub.left,
                       "B: 左の y 開始キーが左部分 Ease になっていない")
        XCTAssertEqual(rb.keyframes["y"]?.first(where: { abs($0.t) < 1e-9 })?.ease, sub.right,
                       "B: 右の y 境目キーが右部分 Ease になっていない")
        XCTAssertNil(rb.keyframes["x"], "B: 右に x のキー列は生えないはず")
    }

    /// ゲート条件 C-2 (ラウンド9): 部分区間化しない例外区間では、分割結果の
    /// 全 Ease トークンが読み戻しで不変であり、クリップ全体を保存→再読込
    /// (JSON 往復) しても分割結果が変わらないことを固定する。
    func testPathSplitSubdivisionFallbackRoundTrip() {
        let clip = fixture(
            xKeys: [(0, 0.1, .bezier(0.9, 0.1, 0.1, 0.9)), (3, 0.7, .bezier(0.7, 0, 0.2, 1)),
                    (7, 0.3, .bezier(0.1, 0.9, 0.3, 1)), (10, 0.9, .linear)],
            yKeys: [(0, 0.9, .bezier(0.2, 0.6, 0.4, 1)), (3, 0.4, .bezier(0.9, 0.1, 0.1, 0.9)),
                    (7, 0.8, .bezier(0.3, 0.3, 0.7, 0.7)), (10, 0.2, .linear)])
        guard let (l, r) = ClipEditing.split(clip, at: 2.25) else {
            XCTFail("分割できなかった")
            return
        }
        // 例外区間 [0,3] の開始キーの Ease は元のまま (部分区間化しない)。
        XCTAssertEqual(l.keyframes["x"]?.first(where: { abs($0.t) < 1e-9 })?.ease,
                       .bezier(0.9, 0.1, 0.1, 0.9),
                       "例外区間の開始キー Ease が変わっている")
        // 右の境目キーは現行作法どおり元区間の Ease。
        XCTAssertEqual(r.keyframes["x"]?.first(where: { abs($0.t) < 1e-9 })?.ease,
                       .bezier(0.9, 0.1, 0.1, 0.9),
                       "例外区間の右境目キー Ease が現行作法と違う")
        // 全キーの Ease トークンが読み戻しで不変。
        for piece in [l, r] {
            for (_, list) in piece.keyframes {
                for k in list {
                    XCTAssertEqual(Ease(token: k.ease.token), k.ease,
                                   "トークン往復で Ease が変わる: \(k.ease.token)")
                }
            }
        }
        // クリップ全体の JSON 往復でキー列が変わらない。
        let enc = JSONEncoder(), dec = JSONDecoder()
        for piece in [l, r] {
            guard let data = try? enc.encode(piece),
                  let back = try? dec.decode(Clip.self, from: data) else {
                XCTFail("JSON 往復に失敗")
                continue
            }
            XCTAssertEqual(back.keyframes, piece.keyframes, "JSON 往復でキー列が変わる")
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
