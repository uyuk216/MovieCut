import Foundation

/// 自動色補正(第5波で追加): フレームの輝度分布から、露出とコントラストの
/// 補正量を決める純粋な計算。フレームの取得とヒストグラム作りは呼び出し側
/// (アプリ側)が行い、ここは数字だけを扱う。
///
/// 考え方(他の編集ソフトの「自動レベル・自動コントラスト」と同じ):
/// - 輝度ヒストグラムの両端から裾(既定で各 0.5%)を切り、実際に使われている
///   明るさの範囲(ブラックポイント〜ホワイトポイント)を求める。
/// - 範囲が画面いっぱいに広がっていない分だけコントラストを上げる。
/// - 平均の明るさが目標(既定 0.45)から外れている分を露出(EV)で寄せる。
public enum AutoColorCorrection {

    public struct Adjustment: Equatable, Sendable {
        /// 露出の補正(EV)。0 は補正なし。
        public var exposureEV: Double
        /// コントラストの倍率。1 は補正なし。
        public var contrast: Double
        /// 実際に使われていた明るさの下限(0〜1)。
        public var blackPoint: Double
        /// 実際に使われていた明るさの上限(0〜1)。
        public var whitePoint: Double

        public init(exposureEV: Double, contrast: Double, blackPoint: Double, whitePoint: Double) {
            self.exposureEV = exposureEV
            self.contrast = contrast
            self.blackPoint = blackPoint
            self.whitePoint = whitePoint
        }

        /// 補正が要らない(ほぼ無補正)か。
        public var isNeutral: Bool { abs(exposureEV) < 0.05 && abs(contrast - 1) < 0.02 }
    }

    /// 輝度ヒストグラム(256 本、0=真っ黒〜255=真っ白)から補正量を求める。
    /// 画素が無い・全部同じ明るさのときは nil。
    public static func analyze(luminanceHistogram histogram: [Int], clipFraction: Double = 0.005, targetMean: Double = 0.45) -> Adjustment? {
        guard histogram.count == 256 else { return nil }
        let total = histogram.reduce(0, +)
        guard total > 0 else { return nil }
        let clip = Double(total) * min(max(clipFraction, 0), 0.1)

        var acc = 0
        var black = 0
        for i in 0..<256 {
            acc += histogram[i]
            if Double(acc) > clip { black = i; break }
        }
        acc = 0
        var white = 255
        for i in stride(from: 255, through: 0, by: -1) {
            acc += histogram[i]
            if Double(acc) > clip { white = i; break }
        }
        guard white > black else { return nil }

        var weighted = 0.0
        for i in 0..<256 { weighted += Double(i) * Double(histogram[i]) }
        let mean = weighted / Double(total) / 255
        guard mean > 0.001 else { return nil }

        let bp = Double(black) / 255
        let wp = Double(white) / 255
        let range = wp - bp
        // 使われている範囲を画面いっぱいに広げる倍率。広げすぎは破綻するので 1.8 まで。
        let contrast = range >= 0.98 ? 1.0 : min(1 / max(range, 0.05), 1.8)
        // 平均の明るさを目標へ寄せる露出。±2EV まで。
        let ev = min(max(log2(targetMean / mean), -2), 2)
        return Adjustment(exposureEV: ev, contrast: contrast, blackPoint: bp, whitePoint: wp)
    }

    /// 輝度の標本(0〜1)から直接求める(ヒストグラムを作る手間を省く小さい入力用)。
    public static func analyze(samples: [Double], clipFraction: Double = 0.005, targetMean: Double = 0.45) -> Adjustment? {
        guard !samples.isEmpty else { return nil }
        var histogram = [Int](repeating: 0, count: 256)
        for s in samples where s.isFinite {
            histogram[min(max(Int(s * 255), 0), 255)] += 1
        }
        return analyze(luminanceHistogram: histogram, clipFraction: clipFraction, targetMean: targetMean)
    }

    /// 補正量を、既存の露出・コントラストのエフェクトとして組み立てる。
    /// 無補正の項目は含めない(両方とも無補正なら空)。
    public static func effects(for adjustment: Adjustment) -> [Effect] {
        var out: [Effect] = []
        if abs(adjustment.exposureEV) >= 0.05 {
            out.append(Effect(kind: EffectKind.exposure.rawValue, params: ["ev": adjustment.exposureEV]))
        }
        if abs(adjustment.contrast - 1) >= 0.02 {
            out.append(Effect(kind: EffectKind.contrast.rawValue, params: ["amount": adjustment.contrast]))
        }
        return out
    }
}
