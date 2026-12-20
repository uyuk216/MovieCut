import Foundation

// MARK: - 経路の制御点ドラッグの書き込み（モーションパス第2段 UI・第3歩）

/// プレビュー上で経路の制御点を掴んで動かしたときの、x / y キー列への書き込み。
///
/// 意味論（第2段 UI 仕様 3 節の確定事項）:
/// - 動かすのは制御点の時刻 τ における値だけ。キー時刻の集合（＝制御点の時刻列）と
///   区間の Ease は変えない。τ 自体も動かさない（リタイミングしない）。
/// - 書き込むのは、ドラッグ開始時の評価値と比べて実際に値が変わった軸だけ
///   （クランプ後の値で書き込む）。変わらなかった軸は既存キーの更新も、新規キー
///   の追加も、事前補完も行わない。
/// - その軸のキーが 2 個未満なら、掴んでいない制御点まで動いてしまうのを防ぐため、
///   先に和集合の全時刻へ「その時刻における現在の軸別評価値」でキーを足す
///   （事前補完）。補完だけでは見た目は変わらない。
/// - 補完キー・追加キーの Ease は、その時刻で経路レベルに実効していた Ease
///   （サンプラーの制御点 Ease の決め方＝その時刻にキーがある軸を優先・横位置
///   先行で、補完前・追加前に採用されていた Ease）を引き継ぐ。軸だけを見て
///   引き継ぐと、優先軸にキーが生えた途端に他の軸由来の緩急が黙って変わる
///   ため、必ず経路レベルの値を取る。既存キーの値の更新ではそのキーの Ease
///   を保持する。
/// - 経路モード（`positionPath`）には触らない（経路編集そのものなので解除しない）。
public enum MotionPathEditing {
    /// 制御点 `tau` を目標値 (`toX`, `toY`) へ動かしたクリップを返す。
    ///
    /// - `start`: ドラッグ開始時のクリップでの τ における経路評価位置。
    ///   「値が変わった」判定はこの値との比較で行う。
    /// - `thresholdX` / `thresholdY`: 「変わった」とみなす最小の差（位置値の単位。
    ///   呼び出し側が画面の 1pt 相当を換算して渡す）。差が閾値未満の軸は書かない。
    ///   判定はクランプ後の目標値と開始値の差で行う（既に範囲端にある軸をさらに
    ///   外へ引いても、クランプ後は無変更ならキーだけ増える事態を避ける）。
    /// - `tolerance`: キー時刻の一致判定の許容幅（モデルの keyTolerance と同じもの）。
    public static func movedControlPoint(in base: Clip, at tau: Double,
                                         start: (x: Double, y: Double),
                                         toX: Double, toY: Double,
                                         thresholdX: Double, thresholdY: Double,
                                         tolerance: Double) -> Clip {
        var result = base
        if abs(Animation.clamp("x", toX, in: base) - start.x) >= thresholdX {
            moveAxis(&result, base: base, key: "x", tau: tau, newValue: toX, tolerance: tolerance)
        }
        if abs(Animation.clamp("y", toY, in: base) - start.y) >= thresholdY {
            moveAxis(&result, base: base, key: "y", tau: tau, newValue: toY, tolerance: tolerance)
        }
        return result
    }

    /// 1 軸分の書き込み。事前補完（キー 2 個未満）→ τ のキーの更新または追加。
    /// 補完の値と Ease は、ドラッグ開始時のクリップ（base）から引く。
    private static func moveAxis(_ clip: inout Clip, base: Clip, key: String, tau: Double,
                                 newValue: Double, tolerance: Double) {
        let original = Animation.normalized(base.keyframes[key] ?? [])
        var keys = Animation.normalized(clip.keyframes[key] ?? [])
        if keys.count < 2 {
            // 事前補完: 和集合の全時刻に、現在の軸別評価値でキーを足す。
            // 値は補完前の軸で引くので、補完だけでは制御点は動かない。
            let unionTimes = Animation.allKeyTimes(base.keyframes.filter { $0.key == "x" || $0.key == "y" },
                                                   tolerance: tolerance)
            for u in unionTimes where !keys.contains(where: { abs($0.t - u) <= tolerance }) {
                let v = Animation.interpolate(original, at: u) ?? base.staticValue(of: key)
                keys.append(Keyframe(t: u, v: v, ease: pathEffectiveEase(of: base, at: u)))
            }
            keys = Animation.normalized(keys)
        }
        let clamped = Animation.clamp(key, newValue, in: clip)
        if let idx = keys.firstIndex(where: { abs($0.t - tau) <= tolerance }) {
            keys[idx].v = clamped
        } else {
            keys.append(Keyframe(t: tau, v: clamped, ease: pathEffectiveEase(of: base, at: tau)))
            keys = Animation.normalized(keys)
        }
        clip.keyframes[key] = keys
    }

    /// 時刻 `u` で経路レベルに実効していた Ease。サンプラーの制御点 Ease の
    /// 決め方（`Animation.buildMotionPathSampler`）と同じ: その時刻にキーがある
    /// 軸の Ease を優先し、横位置を先に見る。どちらにも無ければ、区間を支配
    /// する軸の Ease（x 先行）。キー列が両軸とも無ければ既定（線形）。
    static func pathEffectiveEase(of clip: Clip, at u: Double) -> Ease {
        let xs = Animation.normalized(clip.keyframes["x"] ?? [])
        let ys = Animation.normalized(clip.keyframes["y"] ?? [])
        if let k = xs.first(where: { abs($0.t - u) < 1e-9 }) { return k.ease }
        if let k = ys.first(where: { abs($0.t - u) < 1e-9 }) { return k.ease }
        func segmentEase(in list: [Keyframe]) -> Ease? {
            guard list.count >= 2 else { return nil }
            var e: Ease? = nil
            for k in list where k.t <= u + 1e-9 { e = k.ease }
            return e
        }
        return segmentEase(in: xs) ?? segmentEase(in: ys) ?? .linear
    }
}
