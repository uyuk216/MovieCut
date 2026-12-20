import Foundation
import XCTest
@testable import MovieCutCore

/// 経路の制御点ドラッグの書き込み（第2段 UI・第3歩）の確定事項を固定する:
/// 事前補完（キー 2 個未満の軸は和集合の全時刻へ現在の評価値でキーを足す）、
/// 実効 Ease の引き継ぎ、書き込むのは実際に値が変わった軸だけ、時刻は動かさない。
final class MotionPathEditingTests: XCTestCase {
    private let tol = 1.0 / 60 / 2   // keyTolerance 相当の固定値（判定の入力として渡す）

    private func clip(xs: [(Double, Double, Ease)], ys: [(Double, Double, Ease)],
                      staticX: Double? = nil, staticY: Double? = nil) -> Clip {
        var c = Clip()
        c.id = "path"
        c.type = .image
        c.start = 0
        c.duration = 10
        c.positionPath = "spline"
        var kf: [String: [Keyframe]] = [:]
        if !xs.isEmpty { kf["x"] = xs.map { Keyframe(t: $0.0, v: $0.1, ease: $0.2) } }
        if !ys.isEmpty { kf["y"] = ys.map { Keyframe(t: $0.0, v: $0.1, ease: $0.2) } }
        c.keyframes = kf
        if let staticX { c.x = staticX }
        if let staticY { c.y = staticY }
        return c
    }

    private func move(_ c: Clip, tau: Double, toX: Double, toY: Double,
                      thX: Double = 0.001, thY: Double = 0.001) -> Clip {
        let start = Animation.position(in: c, at: tau)
        return MotionPathEditing.movedControlPoint(in: c, at: tau, start: start,
                                                   toX: toX, toY: toY,
                                                   thresholdX: thX, thresholdY: thY,
                                                   tolerance: tol)
    }

    /// 両軸とも τ にキーがある制御点: 値の更新だけ。キーは増えず Ease も保つ。
    func testUpdatesExistingKeysOnly() {
        let c = clip(xs: [(0, 0, .easeIn), (2, 1, .linear)], ys: [(0, 0, .linear), (2, 1, .easeOut)])
        let r = move(c, tau: 2, toX: 1.5, toY: 0.5)
        XCTAssertEqual(r.keyframes["x"]?.count, 2)
        XCTAssertEqual(r.keyframes["y"]?.count, 2)
        XCTAssertEqual(r.keyframes["x"]?.last?.v, 1.5)
        XCTAssertEqual(r.keyframes["y"]?.last?.v, 0.5)
        XCTAssertEqual(r.keyframes["x"]?.first?.ease, .easeIn)
        XCTAssertEqual(r.keyframes["y"]?.last?.ease, .easeOut)
        XCTAssertEqual(r.positionPath, "spline")
    }

    /// 横にしか動かしていない軸は一切書かない（キー追加も補完もしない）。
    func testUnchangedAxisIsNotWritten() {
        // y は τ=2 にキーが無い（キー 2 個）。横だけ動かすと y は無変更のはず
        let c = clip(xs: [(0, 0, .linear), (2, 1, .linear)], ys: [(0, 0, .linear), (3, 1, .linear)])
        let start = Animation.position(in: c, at: 2)
        let r = move(c, tau: 2, toX: 1.4, toY: start.y)
        XCTAssertEqual(r.keyframes["y"], c.keyframes["y"])
        XCTAssertEqual(r.keyframes["x"]?.last?.v, 1.4)
    }

    /// 閾値未満の差は「変わっていない」: クリップ全体が無変更。
    func testBelowThresholdChangesNothing() {
        let c = clip(xs: [(0, 0, .linear), (2, 1, .linear)], ys: [(0, 0, .linear), (2, 1, .linear)])
        let start = Animation.position(in: c, at: 2)
        let r = move(c, tau: 2, toX: start.x + 0.0005, toY: start.y - 0.0005)
        XCTAssertEqual(r, c)
    }

    /// τ にキーが無い軸（キー 2 個以上）: 経路レベルで実効していた Ease を
    /// 引き継いでキーを足す。
    func testAddsKeyWithEffectiveEase() {
        // τ=1.5 は y のキーで決まる時刻で、経路の緩急は y の線形が実効していた。
        // x の区間 Ease（easeIn）ではなく、経路レベルの実効 Ease（線形）を引き継ぐ
        // （x 優先で easeIn に化けると、その区間の緩急が黙って変わるため）。
        let c = clip(xs: [(0, 0, .easeIn), (3, 2, .linear)],
                     ys: [(0, 0, .linear), (1.5, 1, .linear), (3, 1, .linear)])
        let r = move(c, tau: 1.5, toX: 0.8, toY: 1.2)
        let xs = r.keyframes["x"] ?? []
        XCTAssertEqual(xs.count, 3)
        XCTAssertEqual(xs.map { $0.t }, [0, 1.5, 3])
        XCTAssertEqual(xs[1].v, 0.8)
        XCTAssertEqual(xs[1].ease, .linear)
        // y は τ に既存キーがあり、値の更新だけ
        XCTAssertEqual(r.keyframes["y"]?.count, 3)
        XCTAssertEqual(r.keyframes["y"]?[1].v, 1.2)
    }

    /// キーが 1 個の軸: 事前補完で他の制御点が動かないこと。
    /// 補完キーは現在の評価値＋実効 Ease で入り、τ 以外の制御点位置は不変。
    func testPrefillKeepsOtherControlPointsFixed() {
        // x は t=0 の 1 キーだけ（全時刻で 0.2）。y は 3 キー。和集合 = {0, 1, 3}
        let c = clip(xs: [(0, 0.2, .easeIn)],
                     ys: [(0, 0, .linear), (1, 1, .linear), (3, 0.5, .linear)])
        let before = Animation.motionPathControlPoints(in: c)
        let r = move(c, tau: 1, toX: 0.9, toY: 1.3)
        let xs = r.keyframes["x"] ?? []
        XCTAssertEqual(xs.map { $0.t }, [0, 1, 3])          // 補完で和集合の全時刻にキーが入る
        XCTAssertEqual(xs[0].v, 0.2)                        // 補完値は現在の評価値
        XCTAssertEqual(xs[2].v, 0.2)
        XCTAssertEqual(xs[1].v, 0.9)                        // τ だけ目標値
        XCTAssertEqual(xs[0].ease, .easeIn)                 // 既存キーは無変換
        XCTAssertEqual(xs[1].ease, .linear)                 // 補完キーは経路レベルの実効 Ease（t=1 は y のキー由来＝線形）を引き継ぐ
        // 他の制御点（t=0, 3）の位置はドラッグ前と一致する
        let after = Animation.motionPathControlPoints(in: r)
        XCTAssertEqual(after?.count, before?.count)
        for (b, a) in zip(before ?? [], after ?? []) where b.t != 1 {
            XCTAssertEqual(a.x, b.x, accuracy: 1e-9, "t=\(b.t) の x が動いた")
            XCTAssertEqual(a.y, b.y, accuracy: 1e-9, "t=\(b.t) の y が動いた")
        }
        XCTAssertEqual(r.keyframes["y"]?.first(where: { $0.t == 1 })?.v, 1.3)
    }

    /// 補完で優先軸（x）にキーが生えても、他の軸由来だった経路の緩急は変わらない。
    /// x 無キー・y の Ease が区間ごとに異なる経路で、最後の制御点を横にだけ動かし、
    /// 触っていない遠い区間の内側サンプルがドラッグ前と一致することを確かめる。
    func testPrefillPreservesPathEasingFromOtherAxis() {
        let c = clip(xs: [], ys: [(0, 0, .easeOut), (2, 1, .easeIn), (4, 0.5, .easeInOut),
                                  (6, 0.8, .bezier(0.7, 0, 0.2, 1)), (8, 0.2, .linear)],
                     staticX: 0.3)
        let times = stride(from: 0.0, through: 4.0, by: 0.25).map { $0 }
        let before = times.map { Animation.position(in: c, at: $0) }
        let start = Animation.position(in: c, at: 8)
        let r = MotionPathEditing.movedControlPoint(in: c, at: 8, start: start,
                                                    toX: 0.55, toY: start.y,
                                                    thresholdX: 0.001, thresholdY: 0.001,
                                                    tolerance: tol)
        // 補完キーは全て経路の実効 Ease（y 由来）を引き継ぐ
        let xs = r.keyframes["x"] ?? []
        XCTAssertEqual(xs.map { $0.t }, [0, 2, 4, 6, 8])
        XCTAssertEqual(xs.map { $0.ease }, [.easeOut, .easeIn, .easeInOut, .bezier(0.7, 0, 0.2, 1), .linear])
        XCTAssertEqual(xs.map { $0.v }, [0.3, 0.3, 0.3, 0.3, 0.55])
        // 触っていない区間（[0,2] と [2,4]）の内側サンプルは不変
        for (i, t) in times.enumerated() {
            let p = Animation.position(in: r, at: t)
            XCTAssertEqual(p.x, before[i].x, accuracy: 1e-9, "t=\(t) の x が変わった")
            XCTAssertEqual(p.y, before[i].y, accuracy: 1e-9, "t=\(t) の y が変わった")
        }
        // y は一切書かれていない
        XCTAssertEqual(r.keyframes["y"], c.keyframes["y"])
    }

    /// キーが 0 個の軸: 静的な設定値で補完され、τ だけ目標値になる。
    func testPrefillFromStaticValue() {
        let c = clip(xs: [], ys: [(0, 0, .linear), (2, 1, .linear)], staticX: 0.4)
        let r = move(c, tau: 2, toX: 0.7, toY: 1.1)
        let xs = r.keyframes["x"] ?? []
        XCTAssertEqual(xs.map { $0.t }, [0, 2])
        XCTAssertEqual(xs[0].v, 0.4)
        XCTAssertEqual(xs[1].v, 0.7)
    }

    /// 目標値が範囲外ならクランプして書く（x の範囲は -2...3）。
    func testClampsToRange() {
        let c = clip(xs: [(0, 0, .linear), (2, 1, .linear)], ys: [(0, 0, .linear), (2, 1, .linear)])
        let r = move(c, tau: 2, toX: 99, toY: -99)
        XCTAssertEqual(r.keyframes["x"]?.last?.v, 3)
        XCTAssertEqual(r.keyframes["y"]?.last?.v, -2)
    }

    /// 既に範囲端にある軸をさらに外へ引いても、クランプ後は無変更なので
    /// 事前補完もキー追加も走らない（判定はクランプ後の値で行う）。
    func testOutwardDragAtRangeEndChangesNothing() {
        // x は t=0 の 1 キーだけ（値 3 = 範囲端）。外へ引いても x は無変更のはず
        let c = clip(xs: [(0, 3, .linear)], ys: [(0, 0, .linear), (2, 1, .linear)])
        let start = Animation.position(in: c, at: 2)
        let r = move(c, tau: 2, toX: 99, toY: start.y)
        XCTAssertEqual(r, c)
    }

    /// ドラッグでキー時刻の集合（制御点の時刻列）は増えない・減らない。
    func testControlPointTimesAreStable() {
        let c = clip(xs: [(0, 0, .easeIn)], ys: [(0, 0, .linear), (1, 1, .linear), (3, 0.5, .linear)])
        let before = (Animation.motionPathControlPoints(in: c) ?? []).map { $0.t }
        let r = move(c, tau: 3, toX: 0.1, toY: 0.2)
        let after = (Animation.motionPathControlPoints(in: r) ?? []).map { $0.t }
        XCTAssertEqual(before, [0, 1, 3])
        XCTAssertEqual(after, before)
    }
}

/// ラウンド11: ゲート指摘（ラウンド10）の再確認で固定する隣接制御点の連動。
/// 軸キー 2 個以上で τ にその軸のキーが無い場合、τ へのキー追加でその軸の
/// 区間が τ で分かれるため、同じ区間内にある他の和集合時刻（もう一方の軸の
/// キー時刻である制御点）の、その軸の補間値が変わり、制御点がその軸方向へ
/// 動く。これは仕様 §3 で定義済みの挙動（掴んだ制御点の値を固定する代償）
/// であり、既存キー時刻の制御点と、書かなかった軸は動かない。線形 Ease の
/// 区間では移動量が「新しい区間の線形補間」そのものになる（下記の対照
/// ケースで移動量まで固定する）。
extension MotionPathEditingTests {
    func testAddedKeyMovesNeighborControlPointsOnSameAxis() {
        // x: [0,4] を easeIn で結ぶ 2 キー。y: 0,1,2,4 の 4 キー（線形）。
        // 制御点は {0, 1, 2, 4} で、t=1 と t=2 は y 由来の時刻。
        let c = clip(xs: [(0, 0, .easeIn), (4, 2, .linear)],
                     ys: [(0, 0, .linear), (1, 0.2, .linear), (2, 0.6, .linear), (4, 1, .linear)])
        let before = Animation.motionPathControlPoints(in: c) ?? []
        XCTAssertEqual(before.map { $0.t }, [0, 1, 2, 4])
        let beforeX2 = before.first { $0.t == 2 }?.x ?? .nan
        // t=1 の制御点を横にだけ動かす（x は τ にキーが無い → キー追加になる）
        let start = Animation.position(in: c, at: 1)
        let r = MotionPathEditing.movedControlPoint(in: c, at: 1, start: start,
                                                    toX: 0.9, toY: start.y,
                                                    thresholdX: 0.001, thresholdY: 0.001,
                                                    tolerance: tol)
        // x には τ=1 のキーが増え、Ease は経路レベルの実効 Ease（y 由来の線形）。
        // 隣接点の移動は主にこの Ease の差し替わり（easeIn 区間の右半分が
        // 線形になる）で生じる。差し替わり自体は下の Ease 断言で固定する。
        let xs = r.keyframes["x"] ?? []
        XCTAssertEqual(xs.map { $0.t }, [0, 1, 4])
        XCTAssertEqual(xs[1].v, 0.9)
        XCTAssertEqual(xs[1].ease, .linear)
        // 制御点の時刻列は不変。y は全点で不変。既存キー時刻（0, 4）の x も不変
        let after = Animation.motionPathControlPoints(in: r) ?? []
        XCTAssertEqual(after.map { $0.t }, [0, 1, 2, 4])
        for (b, a) in zip(before, after) {
            XCTAssertEqual(a.y, b.y, "t=\(b.t) の y が動いた")
            if b.t == 0 || b.t == 4 {
                XCTAssertEqual(a.x, b.x, "既存キー時刻 t=\(b.t) の x が動いた")
            }
        }
        XCTAssertEqual(after.first { $0.t == 1 }?.x, 0.9)
        // 隣接制御点 t=2 の x は、区間が τ で分かれたことで実際に動く（連動）
        let afterX2 = after.first { $0.t == 2 }?.x ?? .nan
        XCTAssertGreaterThan(abs(afterX2 - beforeX2), 0.1)
    }

    /// 対照（線形区間）: τ へのキー追加で隣接制御点は、τ の新しい値を
    /// 通る補間へ張り直された分だけ動く（Ease 再正規化の追加影響は無い
    /// ので、移動量は新しい区間の線形補間そのものになる）。
    func testAddedKeyInLinearSegmentMovesNeighborByReanchoredAmount() {
        let c = clip(xs: [(0, 0, .linear), (4, 2, .linear)],
                     ys: [(0, 0, .linear), (1, 0.2, .linear), (2, 0.6, .linear), (4, 1, .linear)])
        let before = Animation.motionPathControlPoints(in: c) ?? []
        XCTAssertEqual(before.first { $0.t == 2 }?.x, 1.0)  // 線形補間の中点
        let start = Animation.position(in: c, at: 1)
        let r = MotionPathEditing.movedControlPoint(in: c, at: 1, start: start,
                                                    toX: 0.9, toY: start.y,
                                                    thresholdX: 0.001, thresholdY: 0.001,
                                                    tolerance: tol)
        let after = Animation.motionPathControlPoints(in: r) ?? []
        XCTAssertEqual(after.map { $0.t }, [0, 1, 2, 4])
        // t=2 の x は [1, 4] 区間の線形補間 0.9 + (2 - 0.9) / 3 へ動く
        XCTAssertEqual(after.first { $0.t == 2 }?.x ?? .nan, 0.9 + 1.1 / 3, accuracy: 1e-9)
        // 既存キー時刻の制御点と、書かなかった y は動かない
        for (b, a) in zip(before, after) {
            XCTAssertEqual(a.y, b.y, "t=\(b.t) の y が動いた")
            if b.t == 0 || b.t == 4 {
                XCTAssertEqual(a.x, b.x, "既存キー時刻 t=\(b.t) の x が動いた")
            }
        }
        XCTAssertEqual(after.first { $0.t == 1 }?.x, 0.9)
    }

    /// 差し替わり無しの再正規化だけでも隣接制御点が動くことを固定する。
    /// τ=1 の y キーの Ease も easeIn（x の区間 Ease と同じ）なので追加
    /// キーは easeIn を継承し、Ease の差し替わりは起きない。それでも
    /// 右半分 [1, 4] は easeIn の再正規化で張り直されるため t=2 の x は
    /// 動き、線形の張り直し値（0.9 + 1.1/3 ≒ 1.2667）にはならない。
    func testAddedKeyRenormalizesEaseWithoutSubstitution() {
        let c = clip(xs: [(0, 0, .easeIn), (4, 2, .linear)],
                     ys: [(0, 0, .linear), (1, 0.2, .easeIn), (2, 0.6, .linear), (4, 1, .linear)])
        let before = Animation.motionPathControlPoints(in: c) ?? []
        let beforeX2 = before.first { $0.t == 2 }?.x ?? .nan
        let start = Animation.position(in: c, at: 1)
        let r = MotionPathEditing.movedControlPoint(in: c, at: 1, start: start,
                                                    toX: 0.9, toY: start.y,
                                                    thresholdX: 0.001, thresholdY: 0.001,
                                                    tolerance: tol)
        let xs = r.keyframes["x"] ?? []
        XCTAssertEqual(xs.map { $0.t }, [0, 1, 4])
        XCTAssertEqual(xs[1].ease, .easeIn)   // 差し替わり無し
        let after = Animation.motionPathControlPoints(in: r) ?? []
        let afterX2 = after.first { $0.t == 2 }?.x ?? .nan
        XCTAssertGreaterThan(afterX2, beforeX2 + 0.1)
        XCTAssertLessThan(afterX2, 1.2)   // 線形の張り直し値 1.2667 未満
    }
}

/// ラウンド12: τ がその軸のキー範囲の外側にある場合の連動（仕様 §3 で
/// 明記済みだったがテスト未固定だった分）。τ へキーが追加されてキー
/// 範囲が τ まで広がり、それまで端点の値で固定されていた領域が区間に
/// なるため、その領域内にある制御点（もう一方の軸のキー時刻）がその軸
/// 方向へ動く。元のキー範囲の内側と、書かなかった軸は動かない。
extension MotionPathEditingTests {
    /// 最後のキーより後ろの τ: 範囲が後方へ広がり、端点固定だった
    /// 領域（最後のキーと τ の間）の制御点が新しい区間の補間で動く。
    func testAddedKeyBeyondLastKeyExtendsRangeAndMovesHeldRegionPoint() {
        // x: [2, 4] の 2 キー（線形）。y: 0, 1, 4.5, 5 の 4 キー。
        // 制御点は {0, 1, 2, 4, 4.5, 5} で、t=4.5 と t=5 は x のキー範囲外。
        let c = clip(xs: [(2, 0, .linear), (4, 2, .linear)],
                     ys: [(0, 0, .linear), (1, 0.2, .linear), (4.5, 0.8, .linear), (5, 1, .easeOut)])
        let before = Animation.motionPathControlPoints(in: c) ?? []
        XCTAssertEqual(before.map { $0.t }, [0, 1, 2, 4, 4.5, 5])
        // ドラッグ前は範囲外の x は端点値 2 で固定されている
        XCTAssertEqual(before.first { $0.t == 4.5 }?.x ?? .nan, 2.0, accuracy: 1e-9)
        XCTAssertEqual(before.first { $0.t == 5 }?.x ?? .nan, 2.0, accuracy: 1e-9)
        // t=5 の制御点を横にだけ動かす（x は τ にキーが無い → 範囲外へのキー追加）
        let start = Animation.position(in: c, at: 5)
        let r = MotionPathEditing.movedControlPoint(in: c, at: 5, start: start,
                                                    toX: 0.9, toY: start.y,
                                                    thresholdX: 0.001, thresholdY: 0.001,
                                                    tolerance: tol)
        // x のキー範囲は [2, 5] へ広がる。追加キーの Ease は経路レベルの
        // 実効 Ease（t=5 の y キー由来＝easeOut）を引き継ぐ
        let xs = r.keyframes["x"] ?? []
        XCTAssertEqual(xs.map { $0.t }, [2, 4, 5])
        XCTAssertEqual(xs[2].v, 0.9)
        XCTAssertEqual(xs[2].ease, .easeOut)
        // 制御点の時刻列は不変。y は全点で不変
        let after = Animation.motionPathControlPoints(in: r) ?? []
        XCTAssertEqual(after.map { $0.t }, [0, 1, 2, 4, 4.5, 5])
        for (b, a) in zip(before, after) {
            XCTAssertEqual(a.y, b.y, "t=\(b.t) の y が動いた")
        }
        // 元のキー範囲の内側と前方固定領域は不変
        XCTAssertEqual(after.first { $0.t == 0 }?.x ?? .nan, 0.0, accuracy: 1e-9)
        XCTAssertEqual(after.first { $0.t == 1 }?.x ?? .nan, 0.0, accuracy: 1e-9)
        XCTAssertEqual(after.first { $0.t == 2 }?.x ?? .nan, 0.0, accuracy: 1e-9)
        XCTAssertEqual(after.first { $0.t == 4 }?.x ?? .nan, 2.0, accuracy: 1e-9)
        // τ の点は目標値。端点固定だった t=4.5 は新しい区間 [4, 5] の
        // 線形補間 2 + (0.9 - 2) * 0.5 = 1.45 へ動く（連動）
        XCTAssertEqual(after.first { $0.t == 5 }?.x ?? .nan, 0.9, accuracy: 1e-9)
        XCTAssertEqual(after.first { $0.t == 4.5 }?.x ?? .nan, 1.45, accuracy: 1e-9)
    }

    /// 最初のキーより前の τ: 範囲が前方へ広がり、端点固定だった領域の
    /// 制御点が新しい区間の補間で動く（後方ケースの鏡像）。τ の y キーの
    /// Ease は easeIn にしてあり、追加キーが継承した Ease が新しい区間の
    /// 補間そのものを変えることも固定する（線形の既定値と区別するため）。
    func testAddedKeyBeforeFirstKeyExtendsRangeAndMovesHeldRegionPoint() {
        // x: [2, 4] の 2 キー（線形）。y: 0, 0.5, 2, 4 の 4 キー。
        // 制御点は {0, 0.5, 2, 4} で、t=0 と t=0.5 は x のキー範囲外（前側）。
        let c = clip(xs: [(2, 0, .linear), (4, 2, .linear)],
                     ys: [(0, 0, .easeIn), (0.5, 0.3, .linear), (2, 0.6, .linear), (4, 1, .linear)])
        let before = Animation.motionPathControlPoints(in: c) ?? []
        XCTAssertEqual(before.map { $0.t }, [0, 0.5, 2, 4])
        // ドラッグ前は範囲外の x は端点値 0 で固定されている
        XCTAssertEqual(before.first { $0.t == 0 }?.x ?? .nan, 0.0, accuracy: 1e-9)
        XCTAssertEqual(before.first { $0.t == 0.5 }?.x ?? .nan, 0.0, accuracy: 1e-9)
        // t=0 の制御点を横にだけ動かす（x は τ にキーが無い → 範囲外へのキー追加）
        let start = Animation.position(in: c, at: 0)
        let r = MotionPathEditing.movedControlPoint(in: c, at: 0, start: start,
                                                    toX: 1.2, toY: start.y,
                                                    thresholdX: 0.001, thresholdY: 0.001,
                                                    tolerance: tol)
        // x のキー範囲は [0, 4] へ広がる。追加キーの Ease は経路レベルの
        // 実効 Ease（t=0 の y キー由来＝easeIn）を引き継ぐ
        let xs = r.keyframes["x"] ?? []
        XCTAssertEqual(xs.map { $0.t }, [0, 2, 4])
        XCTAssertEqual(xs[0].v, 1.2)
        XCTAssertEqual(xs[0].ease, .easeIn)
        // 制御点の時刻列は不変。y は全点で不変。元のキー範囲の内側も不変
        let after = Animation.motionPathControlPoints(in: r) ?? []
        XCTAssertEqual(after.map { $0.t }, [0, 0.5, 2, 4])
        for (b, a) in zip(before, after) {
            XCTAssertEqual(a.y, b.y, "t=\(b.t) の y が動いた")
        }
        XCTAssertEqual(after.first { $0.t == 2 }?.x ?? .nan, 0.0, accuracy: 1e-9)
        XCTAssertEqual(after.first { $0.t == 4 }?.x ?? .nan, 2.0, accuracy: 1e-9)
        // τ の点は目標値。端点固定だった t=0.5 は新しい区間 [0, 2] へ動く
        // （連動）。継承した easeIn が区間の補間を決めるため、線形の張り
        // 直し値 1.2 + (0 - 1.2) * 0.25 = 0.9 にはならず、始点寄りに残る
        XCTAssertEqual(after.first { $0.t == 0 }?.x ?? .nan, 1.2, accuracy: 1e-9)
        let x05 = after.first { $0.t == 0.5 }?.x ?? .nan
        XCTAssertGreaterThan(x05, 0.9)
        XCTAssertLessThan(x05, 1.2)
    }
}
