import Foundation
import XCTest
@testable import MovieCutCore

/// 分割前後の経路位置比較(モーションパス第2段・ゲート条件 C6 の実施テスト)。
///
/// ★ このテストが緑でも C6 は未達である。判定は C(区間途中の分割で
/// 境目が最大約295px 飛ぶ)。緑は「現状の値を回帰境界として固定した」
/// ことだけを意味する。到達目標は testGoalMidSegmentBoundary が
/// XCTExpectFailure で保持している。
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

    /// 回帰境界(2026-12-20 ラウンド6 の実測 × 1.5、最小 0.01 / 0.05)。
    /// これは「許容」の宣言ではない。C6 の判定は C(境目で飛ぶ)であり、
    /// 経路対応(境目キーを経路評価値から作る)を入れたら本表は全面更新する。
    /// 構造的に 0 になるべきもの(S1 の境目値・左右の不連続・F1)は別途 0.002px で厳しく見る。
    private static let bounds: [String: (maxBound: Double, cutBound: Double)] = [
        "F1|S2|5.0000": (maxBound: 0.01, cutBound: 0.05),
        "F2|S1|5.0000": (maxBound: 100.87, cutBound: 0.05),
        "F2|S2|2.5000": (maxBound: 82.73, cutBound: 81.95),
        "F2|S2|7.5000": (maxBound: 82.73, cutBound: 81.95),
        "F2|S3|1.2500": (maxBound: 42.48, cutBound: 38.95),
        "F2|S3|3.7500": (maxBound: 101.03, cutBound: 100.87),
        "F3|S1|3.0000": (maxBound: 16.91, cutBound: 0.05),
        "F3|S1|7.0000": (maxBound: 10.14, cutBound: 0.05),
        "F3|S2|1.5000": (maxBound: 11.61, cutBound: 6.55),
        "F3|S2|8.5000": (maxBound: 10.34, cutBound: 0.05),
        "F3|S3|0.7500": (maxBound: 8.74, cutBound: 3.09),
        "F3|S3|2.2500": (maxBound: 38.50, cutBound: 8.33),
        "F3|S4|0.1500": (maxBound: 2.45, cutBound: 0.32),
        "F3|S4|9.8500": (maxBound: 2.74, cutBound: 0.05),
        "F4|S1|5.0000": (maxBound: 4.04, cutBound: 0.05),
        "F4|S2|2.5000": (maxBound: 5.35, cutBound: 0.05),
        "F4|S2|7.5000": (maxBound: 29.49, cutBound: 2.15),
        "F5|S1|4.0000": (maxBound: 112.77, cutBound: 0.05),
        "F5|S1|6.0000": (maxBound: 70.77, cutBound: 0.05),
        "F5|S2|2.0000": (maxBound: 58.55, cutBound: 15.11),
        "F5|S2|8.0000": (maxBound: 34.44, cutBound: 21.89),
        "F6a|S1|5.0000": (maxBound: 100.82, cutBound: 0.05),
        "F6a|S2|2.5000": (maxBound: 207.18, cutBound: 81.95),
        "F6a|S2|7.5000": (maxBound: 207.18, cutBound: 81.95),
        "F6a|S5|2.5000": (maxBound: 207.18, cutBound: 81.95),
        "F6b|S1|3.0000": (maxBound: 16.91, cutBound: 0.05),
        "F6b|S1|7.0000": (maxBound: 11.09, cutBound: 0.05),
        "F6b|S2|1.5000": (maxBound: 445.07, cutBound: 289.25),
        "F6b|S2|8.5000": (maxBound: 442.95, cutBound: 442.95),
        "F6b|S3|0.7500": (maxBound: 377.13, cutBound: 369.66),
        "F6b|S3|2.2500": (maxBound: 356.33, cutBound: 78.03),
        "F6b|S5|5.0000": (maxBound: 540.17, cutBound: 94.25),
        "F6c|S1|5.0000": (maxBound: 0.01, cutBound: 0.05),
        "F6c|S2|2.5000": (maxBound: 0.01, cutBound: 0.05),
        "F6c|S2|7.5000": (maxBound: 0.01, cutBound: 0.05),
        "F6c|S5|2.5000": (maxBound: 0.01, cutBound: 0.05),
        "F7|S1|2.0000": (maxBound: 25.50, cutBound: 0.05),
        "F7|S1|4.0000": (maxBound: 25.50, cutBound: 0.05),
        "F7|S2|1.0000": (maxBound: 45.65, cutBound: 13.60),
        "F7|S2|7.0000": (maxBound: 45.65, cutBound: 13.60),
        "F7|S4|0.1000": (maxBound: 3.19, cutBound: 1.36),
        "F7|S4|9.7000": (maxBound: 3.19, cutBound: 1.36),
        "F8|S1|2.0000": (maxBound: 0.01, cutBound: 0.05),
        "F8|S2|1.0000": (maxBound: 4.44, cutBound: 0.05),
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
    /// 現状は未達(最大約295px)なので XCTExpectFailure で包んでいる。
    /// 経路対応の分割(境目キーを経路評価値から作る)が入って目標を
    /// 満たすようになると「想定外の成功」でこのテストが落ちるので、
    /// その時点で回帰境界表を全面更新し、この包みを外すこと。
    func testGoalMidSegmentBoundary() {
        XCTExpectFailure("C6 未達: 区間途中分割の境目ズレは現状最大約295px。経路対応の分割が入るまで失敗が想定内") {
            for (name, clip, s3, s4, s5) in allCases() {
                for (label, cut) in cuts(for: clip, s3: s3, s4: s4, s5: s5) where label != "S1" {
                    guard let rep = measure(clip, cut: cut) else { continue }
                    XCTAssertLessThanOrEqual(rep.cutPx, 0.5, "\(name) \(label) cut=\(cut) の境目ズレが目標 0.5px 超")
                }
            }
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
