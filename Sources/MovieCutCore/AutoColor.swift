import Foundation
import CoreGraphics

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
        // 負の数(壊れた入力)は 0 とみなす。目標・裾の割合が数でないときは既定に戻す
        let histogram = histogram.map { max($0, 0) }
        let total = histogram.reduce(0, +)
        guard total > 0 else { return nil }
        let fraction = clipFraction.isFinite ? min(max(clipFraction, 0), 0.1) : 0.005
        let target = targetMean.isFinite ? min(max(targetMean, 0.05), 0.95) : 0.45
        let clip = Double(total) * fraction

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
        let ev = min(max(log2(target / mean), -2), 2)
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

    // MARK: フレームから(アプリ側の配線が使う)

    /// 自動補正を計るための、そのクリップだけを透明な背景に小さく描くプロジェクト(画像・動画だけ。それ以外は nil)。
    /// 自動ホワイトバランスの測定用の写し(エフェクト・マスク・不透明度・トランジションを外す)を土台に、
    /// 背景を透明にしてカメラを外す(余白の黒や背景色を数えない)。素の素材で計り、補正はエフェクトの先頭に入れる。
    public static func isolatedProject(for clip: Clip, in project: Project) -> Project? {
        guard var p = AutoWhiteBalance.measurementProject(for: clip, in: project) else { return nil }
        p.camera = nil
        p.bg = Project.transparentBackground
        if !p.tracks.isEmpty, !p.tracks[0].clips.isEmpty { p.tracks[0].clips[0].disabled = nil; p.tracks[0].clips[0].blendMode = nil }
        return p
    }

    /// 描いた画像(RGBA8・アルファ乗算済み、左上から)から輝度ヒストグラムを作る。
    /// ほぼ透明な画素(クリップの外側)は数えない。輝度は Rec.709(VideoScope と同じ係数)。
    public static func luminanceHistogram(rgbaPremultiplied p: [UInt8], width w: Int, height h: Int, minAlpha: UInt8 = 128) -> [Int]? {
        guard w > 0, h > 0, p.count >= w * h * 4 else { return nil }
        var hist = [Int](repeating: 0, count: 256)
        for i in stride(from: 0, to: w * h * 4, by: 4) {
            let a = Int(p[i + 3])
            guard a >= Int(minAlpha), a > 0 else { continue }
            // アルファ乗算を戻す
            let r = min(255, Int(p[i]) * 255 / a), g = min(255, Int(p[i + 1]) * 255 / a), b = min(255, Int(p[i + 2]) * 255 / a)
            let l = min(255, Int((0.2126 * Double(r) + 0.7152 * Double(g) + 0.0722 * Double(b)).rounded()))
            hist[l] += 1
        }
        return hist
    }

    /// 描いた画像から輝度ヒストグラムを作る(sRGB・RGBA8 に描き直して、ほぼ透明な画素は数えない)。
    public static func luminanceHistogram(image: CGImage) -> [Int]? {
        let w = image.width, h = image.height
        guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        return luminanceHistogram(rgbaPremultiplied: buf, width: w, height: h)
    }

    /// クリップの露出・コントラストのエフェクトを、補正の結果で置き換える(押し直しても積み重ならない)。
    /// 補正は先頭に入れる(素の素材で計ったので、他の色いじりより前に効かせる): 露出 → コントラスト → 既存のエフェクト。
    /// エフェクトの番号で持つキーフレームは付け替え、外した露出・コントラストのキーフレームは消す。変化があれば true。
    @discardableResult
    public static func apply(_ adjustment: Adjustment, to c: inout Clip) -> Bool {
        guard EffectEditing.supports(c.type) else { return false }
        let before = c
        let replaced: Set<String> = [EffectKind.exposure.rawValue, EffectKind.contrast.rawValue]
        let removed = c.effects.indices.filter { replaced.contains(c.effects[$0].kind) }
        let removedSet = Set(removed)
        let added = effects(for: adjustment)
        EffectEditing.remapKeyframes(&c) { i in
            removedSet.contains(i) ? nil : i - removed.filter { $0 < i }.count + added.count
        }
        c.effects = added + c.effects.enumerated().filter { !removedSet.contains($0.offset) }.map(\.element)
        return c != before
    }
}
