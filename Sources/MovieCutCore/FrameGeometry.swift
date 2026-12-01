import Foundation
import CoreGraphics

// コマの幾何補正の描画(第7波 配線): レンズ歪み補正・ローリングシャッター補正。
// 手ぶれ補正(`Stabilizer.warp`)と同じ層で、クリップの切り抜き・拡大より前に、コマそのものへかける。
// 画素単位で独立な CPU の写像で、プレビューも書き出しも同じ結果になる(`WarpRenderer` と同じ作法)。
// 補正が効かない(強さ・係数が 0)ときは呼ばない(呼び出し側が isActive で分ける)ので、既定の描画は従来と完全に同じ。
// 文字まわりには触らない。

public enum FrameGeometry {
    /// 出力の画素 (x, y)(画素の中心・左上原点)→ 元画像の位置(画素の中心どうし)。nil は元の画素をそのまま。
    typealias Mapping = (_ x: Double, _ y: Double) -> (x: Double, y: Double)?

    /// レンズ歪み補正: 歪みの無い絵の各画素に対し、歪んだ元画像のどこを読むかを `LensCorrection.distort` で決める。
    /// 座標は画像の高さで割った正方形の空間(円が円のまま歪む)。中心は画像の 0〜1。
    public static func correctLens(_ image: CGImage, lens: LensCorrection) -> CGImage? {
        guard lens.isActive, image.width > 0, image.height > 0 else { return nil }
        let w = Double(image.width), h = Double(image.height)
        let aspect = w / h
        var l = lens
        let c = lens.centerOrDefault
        l.centerX = c.x * aspect
        l.centerY = c.y
        return remap(image) { x, y in
            guard let d = l.distort(PlanePoint(x: x / h, y: y / h)) else { return nil }
            return (d.x * h, d.y * h)
        }
    }

    /// ローリングシャッター補正: 走査線ごとに、コマ内の動き(1コマで中身が動いた量 px)の進み具合だけ読み出し位置をずらす。
    /// 動きが 0 なら nil(何もしない)。
    public static func correctRollingShutter(_ image: CGImage, correction: RollingShutterCorrection, motion: (dx: Double, dy: Double)) -> CGImage? {
        guard correction.isActive, image.height > 0, motion.dx != 0 || motion.dy != 0 else { return nil }
        let h = Double(image.height)
        return remap(image) { x, y in
            let o = correction.offset(atLine: y, height: h, motion: motion)
            return (x + o.dx, y + o.dy)
        }
    }

    /// 双線形の写像(端はクランプ。RGBA premultiplied のまま混ぜる)。
    static func remap(_ image: CGImage, _ map: Mapping) -> CGImage? {
        let w = image.width, h = image.height
        var src = [UInt8](repeating: 0, count: w * h * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let sctx = CGContext(data: &src, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                   space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        sctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var dst = src
        for py in 0..<h {
            for px in 0..<w {
                guard let m = map(Double(px) + 0.5, Double(py) + 0.5), m.x.isFinite, m.y.isFinite else { continue }
                let cx = min(max(m.x - 0.5, 0), Double(w - 1)), cy = min(max(m.y - 0.5, 0), Double(h - 1))
                let x0 = Int(cx.rounded(.down)), y0 = Int(cy.rounded(.down))
                let x1 = min(x0 + 1, w - 1), y1 = min(y0 + 1, h - 1)
                let fx = cx - Double(x0), fy = cy - Double(y0)
                let di = (py * w + px) * 4
                for ch in 0..<4 {
                    let top = Double(src[(y0 * w + x0) * 4 + ch]) * (1 - fx) + Double(src[(y0 * w + x1) * 4 + ch]) * fx
                    let bot = Double(src[(y1 * w + x0) * 4 + ch]) * (1 - fx) + Double(src[(y1 * w + x1) * 4 + ch]) * fx
                    dst[di + ch] = UInt8(min(max((top * (1 - fy) + bot * fy).rounded(), 0), 255))
                }
            }
        }
        guard let dctx = CGContext(data: &dst, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                   space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        return dctx.makeImage()
    }
}

/// ローリングシャッター補正に使う「1コマの動き」の推定(前のコマ→いまのコマ)。結果は小さなキャッシュに置く。
final class FrameMotionCache: @unchecked Sendable {
    static let shared = FrameMotionCache()
    private let lock = NSLock()
    private var values: [String: (dx: Double, dy: Double)] = [:]
    private var order: [String] = []

    func motion(key: String, compute: () -> (dx: Double, dy: Double)?) -> (dx: Double, dy: Double)? {
        lock.lock(); let hit = values[key]; lock.unlock()
        if let hit { return hit }
        guard let m = compute() else { return nil }
        lock.lock()
        values[key] = m; order.append(key)
        if order.count > 512 { values[order.removeFirst()] = nil }
        lock.unlock()
        return m
    }
}

/// ショットマッチの参照の統計の置き場(クリップ・位置・長さ・オフセットで見分ける)。
final class ShotMatchStatsCache: @unchecked Sendable {
    static let shared = ShotMatchStatsCache()
    private let lock = NSLock()
    private var values: [String: ColorTransfer.Stats?] = [:]
    private var order: [String] = []

    func stats(key: String, compute: () -> ColorTransfer.Stats?) -> ColorTransfer.Stats? {
        lock.lock(); let hit = values[key]; lock.unlock()
        if let hit { return hit }
        let s = compute()
        lock.lock()
        values[key] = .some(s); order.append(key)
        if order.count > 256 { values[order.removeFirst()] = nil }
        lock.unlock()
        return s
    }
}
